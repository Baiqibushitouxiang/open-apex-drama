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

  bool get canSeek => _phase == CastPhase.casting && _duration > Duration.zero;

  bool get canPrevious => _queue != null && _episode > 1 && !_busy;

  bool get canNext => _queue != null && _episode < _queue!.episodeCount && !_busy;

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
  Future<void> playEpisode(
    int episode, {
    Duration position = Duration.zero,
    Duration? duration,
  }) async {
    final CastQueue? queue = _queue;
    final DlnaDevice? device = _device;
    if (queue == null || device == null || _busy && episode == _episode) {
      return;
    }
    final int generation = ++_generation;
    _pollTimer?.cancel();
    _busy = true;
    _played = false;
    _playing = false;
    _episode = episode;
    _position = position;
    _duration = duration ?? Duration.zero;
    _title = queue.title(episode);
    _phase = CastPhase.connecting;
    _errorMessage = '';
    _notify();
    try {
      final CastMedia? media = await queue.load(episode);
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
        await _proxy.stop();
        return;
      }
      final CastTransport transport = _transportFactory(device);
      _transport = transport;
      await transport.setAvTransportUri(
        uri: url,
        title: _title,
        mime: media.mime,
      );
      await transport.play();
      if (position > Duration.zero) {
        await _seekWhenPlaying(transport, position, generation);
      }
      if (_stale(generation)) {
        return;
      }
      _busy = false;
      _phase = CastPhase.casting;
      _startPolling();
      _notify();
    } catch (error) {
      if (_stale(generation)) {
        await _proxy.stop();
        return;
      }
      _fail(error);
    }
  }

  Future<void> next() => canNext ? playEpisode(_episode + 1) : Future<void>.value();

  Future<void> previous() =>
      canPrevious ? playEpisode(_episode - 1) : Future<void>.value();

  /// 失败后原地重试（地址过期、结构一时取不到等）。
  Future<void> retry() => _phase == CastPhase.error
      ? playEpisode(_episode, position: _position)
      : Future<void>.value();

  Future<void> pause() async {
    if (_phase != CastPhase.casting) {
      return;
    }
    await _control(() => _transport!.pause());
  }

  Future<void> resume() async {
    if (_phase != CastPhase.casting && _phase != CastPhase.ended) {
      return;
    }
    if (_phase == CastPhase.ended) {
      await playEpisode(_episode);
      return;
    }
    await _control(() => _transport!.play());
  }

  Future<void> seek(Duration target) async {
    if (!canSeek) {
      return;
    }
    _position = target;
    _notify();
    await _control(() => _transport!.seek(target));
  }

  /// 停止投屏，返回设备上最后停在第几集的什么位置（宿主据此接回本地播放）。
  Future<({int episode, Duration position})> stop() async {
    final CastTransport? transport = _transport;
    if (transport != null && (_phase == CastPhase.casting || _phase == CastPhase.ended)) {
      try {
        _position = await transport.position() ?? _position;
      } catch (_) {
        // 设备已离线：沿用最后一次轮询到的位置。
      }
      try {
        await transport.stop();
      } catch (_) {
        // 停止失败不影响本地清理。
      }
    }
    await _reset();
    _phase = CastPhase.idle;
    _notify();
    return (episode: _episode, position: _position);
  }

  Future<void> _control(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      _fail(error);
    }
  }

  void _startPolling() {
    if (_disposed) {
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) => unawaited(_poll()));
  }

  bool _stale(int generation) => _disposed || generation != _generation;

  void _fail(Object error) {
    _pollTimer?.cancel();
    _busy = false;
    _phase = CastPhase.error;
    _errorMessage = describeCastError(error);
    unawaited(_proxy.stop());
    _notify();
  }

  Future<void> _reset() async {
    ++_generation;
    _pollTimer?.cancel();
    _pollTimer = null;
    final CastTransport? transport = _transport;
    _transport = null;
    transport?.close();
    _busy = false;
    _playing = false;
    await _proxy.stop();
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
    if (transport != null && _phase != CastPhase.error) {
      // 关闭页面即停止设备上的播放。必须等停止请求发完再关客户端，否则命令会被中断。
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
