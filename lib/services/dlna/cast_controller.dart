import 'dart:async';

import 'package:flutter/foundation.dart';

import 'cast_media.dart';
import 'cast_proxy.dart';
import 'cast_queue.dart';
import 'dlna_control.dart';
import 'dlna_device.dart';

part 'cast_controller_poll.dart';

/// 投屏会话状态。
enum CastPhase {
  /// 未投屏。
  idle,

  /// 正在解析本集、起本地转发并让电视开播。
  connecting,

  /// 电视正在播放 / 暂停。
  casting,

  /// 最后或当前一集播完，且不再自动连播。
  ended,

  /// 启动或控制失败。
  error,
}

/// 一次投屏会话：本地转发 + DLNA 控制 + 设备状态轮询 + 自动连播。
///
/// UI 只监听这个对象；页面销毁时必须调用 [dispose]，它会停止设备上的
/// 播放并关闭本地转发端口。
class CastController extends ChangeNotifier {
  CastController({
    CastProxyServer? proxy,
    CastTransport Function(DlnaDevice device)? transportFactory,
    this.pollInterval = const Duration(seconds: 1),
  })  : _proxy = proxy ?? CastProxyServer(),
        _transportFactory = transportFactory ?? defaultCastTransport;

  final CastProxyServer _proxy;
  final CastTransport Function(DlnaDevice device) _transportFactory;
  final Duration pollInterval;

  DlnaDevice? _device;
  CastQueue? _queue;
  CastTransport? _transport;
  CastPhase _phase = CastPhase.idle;
  String _title = '';
  String _errorMessage = '';
  String _userAgent = '';
  bool _playing = false;
  bool _played = false;
  bool _busy = false;
  int _episode = 1;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Timer? _pollTimer;
  int _ticks = 0;
  int _failures = 0;

  /// 轮询重入保护：设备卡顿时单次轮询可能跑十几秒，不能每秒再叠一个。
  bool _polling = false;

  /// 回源错误连续出现的轮数：只出现一次的瞬断不打扰用户。
  int _upstreamErrorTicks = 0;

  /// 进行中的停止：等设备回话的这几秒里不再接受新的播放会话，
  /// 重复调用 [stop] 复用同一个 Future。
  Future<({int episode, Duration position})>? _stopping;

  /// 当前这集在设备上已经播完（区别于「中途被停」）。
  bool _completedEpisode = false;

  /// 启动序号：换集 / 停止后，旧集的异步结果一律丢弃。
  int _generation = 0;
  bool _disposed = false;

  DlnaDevice? get device => _device;
  CastPhase get phase => _phase;
  String get title => _title;
  String get errorMessage => _errorMessage;
  bool get playing => _playing;
  bool get busy => _busy;
  int get episode => _episode;
  Duration get position => _position;
  Duration get duration => _duration;
  bool get disposed => _disposed;
  bool get isCasting =>
      _phase == CastPhase.connecting || _phase == CastPhase.casting;

  bool get canSeek =>
      _phase == CastPhase.casting && !_busy && _duration > Duration.zero;

  /// 切集入口只在设备上正在播（或已停在本集）时有效：停止之后会话已结束。
  bool get _episodeControlsLive =>
      _queue != null && !_busy && (_phase == CastPhase.casting || _phase == CastPhase.ended);

  bool get canPrevious => _episodeControlsLive && _episode > 1;

  bool get canNext => _episodeControlsLive && _episode < _queue!.episodeCount;

  /// 连接 [device] 并从第 [episode] 集的 [startAt] 处开始播。
  ///
  /// 失败不抛异常，状态落到 [CastPhase.error]，原因见 [errorMessage]。
  Future<void> start({
    required DlnaDevice device,
    required CastQueue queue,
    required int episode,
    required String userAgent,
    Duration startAt = Duration.zero,
    Duration duration = Duration.zero,
  }) async {
    await _reset();
    _device = device;
    _queue = queue;
    _userAgent = userAgent;
    await playEpisode(episode, position: startAt, duration: duration);
  }

  /// 在电视上播第 [episode] 集（换集会换一路本地转发地址并重新设置给电视）。
  ///
  /// 一次起播途中有多个 await，任何一步回来都可能已经被 [stop] / [dispose]
  /// 作废（启动序号变了）。作废后直接返回，不碰任何共享资源：代理要么已被
  /// 停止方关掉，要么还在 `start()` 里由它自己的会话校验负责收尾。
  Future<void> playEpisode(
    int episode, {
    Duration position = Duration.zero,
    Duration? duration,
    bool fresh = false,
  }) async {
    final CastQueue? queue = _queue;
    final DlnaDevice? device = _device;
    if (queue == null || device == null || _busy) {
      return;
    }
    final int generation = ++_generation;
    _beginEpisode(episode, position, duration ?? Duration.zero, queue.title(episode));
    try {
      final CastMedia? media = await queue.load(episode, fresh: fresh);
      if (_stale(generation)) {
        return;
      }
      if (media == null) {
        throw StateError('这一集没有可以投屏的视频流');
      }
      if (_duration == Duration.zero) {
        _duration = media.duration;
      }
      final String url = await _proxy.start(
        media: media,
        userAgent: _userAgent,
        towardHost: device.avTransportUrl.host,
      );
      if (_stale(generation)) {
        return;
      }
      // 换集 / 重试都换一个控制端：旧的那份要关掉，否则每个都占着一条到
      // 设备的连接池，连播多少集就漏多少个。
      _transport?.close();
      final CastTransport transport = _transportFactory(device);
      _transport = transport;
      await _launchOnDevice(transport, url, media.mime, position, generation);
      if (_stale(generation)) {
        return;
      }
      _busy = false;
      _phase = CastPhase.casting;
      _startPolling();
      _notify();
    } catch (error) {
      if (_stale(generation)) {
        return;
      }
      _fail(error);
    }
  }

  /// 把地址交给设备并起播；每一步回来都确认没有被作废——被停止之后设备
  /// 对应的代理已经关了，不能再让它开始播或跳转。
  Future<void> _launchOnDevice(
    CastTransport transport,
    String url,
    String mime,
    Duration position,
    int generation,
  ) async {
    await transport.setAvTransportUri(uri: url, title: _title, mime: mime);
    if (_stale(generation)) {
      return;
    }
    await transport.play();
    if (_stale(generation) || position <= Duration.zero) {
      return;
    }
    await _seekWhenPlaying(transport, position, generation);
  }

  Future<void> next() => canNext ? playEpisode(_episode + 1) : Future<void>.value();

  Future<void> previous() =>
      canPrevious ? playEpisode(_episode - 1) : Future<void>.value();

  /// 失败后原地重试：强制重新解析，否则拿到的还是那个已过期的地址。
  Future<void> retry() => _phase == CastPhase.error
      ? playEpisode(_episode, position: _position, fresh: true)
      : Future<void>.value();

  /// 播放中回源持续失败（典型是地址过期）：保留进度重新取址并续播。
  bool get canReload =>
      _phase == CastPhase.casting && _errorMessage.isNotEmpty && !_busy;

  Future<void> reload() => canReload
      ? playEpisode(_episode, position: _position, fresh: true)
      : Future<void>.value();

  Future<void> pause() => _send((CastTransport t) => t.pause());

  /// 播完后再点播放：这集已经到头就从头再来；中途被停（比如在电视遥控器
  /// 上按了停止、或回源断流）就从停下的位置重新取址续播。
  Future<void> resume() async {
    if (_phase == CastPhase.ended && !_busy) {
      await playEpisode(
        _episode,
        position: _completedEpisode ? Duration.zero : _position,
        fresh: true,
      );
      return;
    }
    await _send((CastTransport t) => t.play());
  }

  Future<void> seek(Duration target) async {
    if (!canSeek) {
      return;
    }
    _position = target;
    _notify();
    await _send((CastTransport t) => t.seek(target));
  }

  /// 发一条控制指令。失败只在「这条指令还属于当前会话」时才算数：换集后
  /// 上一集那条挂起的暂停 / 拖动才失败，是意料之中的，不能把新一集打成出错。
  Future<void> _send(Future<void> Function(CastTransport transport) command) async {
    if (_phase != CastPhase.casting || _busy) {
      return;
    }
    final CastTransport? transport = _transport;
    if (transport == null) {
      return;
    }
    final int generation = _generation;
    try {
      await command(transport);
    } catch (error) {
      if (_current(generation, transport)) {
        _fail(error);
      }
    }
  }

  /// 停止投屏，返回设备上最后停在第几集的什么位置（宿主据此接回本地播放）。
  ///
  /// 一进来就作废在途的起播、轮询与控制指令，并冻结会话（切集 / 重试 /
  /// 重新加载都不再响应）：等设备回话的这几秒里如果又起了新的一集，最后
  /// 的清理会把新会话的代理和控制端一并关掉。设备只要被下发过地址就要发
  /// Stop——包括还在连接的那几秒，否则代理关掉后设备仍停在播放态，对着
  /// 一个已断流的地址。重复调用复用同一次停止。
  Future<({int episode, Duration position})> stop() {
    return _stopping ??= _stop().whenComplete(() => _stopping = null);
  }

  Future<({int episode, Duration position})> _stop() async {
    ++_generation;
    _pollTimer?.cancel();
    final CastTransport? transport = _transport;
    final bool wasPlaying =
        _phase == CastPhase.casting || _phase == CastPhase.ended;
    _busy = true;
    _phase = CastPhase.idle;
    _notify();
    if (transport != null) {
      if (wasPlaying) {
        try {
          _position = await transport.position() ?? _position;
        } catch (_) {
          // 设备已离线：沿用最后一次轮询到的位置。
        }
      }
      try {
        await transport.stop();
      } catch (_) {
        // 停止失败不影响本地清理。
      }
    }
    await _reset();
    _notify();
    return (episode: _episode, position: _position);
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _pollTimer?.cancel();
    final CastTransport? transport = _transport;
    _transport = null;
    if (transport != null) {
      // 关闭页面即停止设备上的播放（出错时设备往往也还在播，同样要停）。必须等停止请求发完再关客户端，否则命令会被中断。
      unawaited(
        transport.stop().catchError((Object _) {}).whenComplete(transport.close),
      );
    } else {
      transport?.close();
    }
    unawaited(_proxy.stop());
    super.dispose();
  }
}
