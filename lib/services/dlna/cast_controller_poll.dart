part of 'cast_controller.dart';

/// 会话里与设备状态打交道的部分：轮询、起播后的 Seek 时机、播完判定、
/// 控制指令失败的处理。
///
/// 这里的每个方法都在 await 之后校验「会话还是不是我的」：一次轮询 / 起播
/// 可能挂在设备的响应上好几秒，期间用户可能已经结束投屏、换集或退出页面，
/// 晚回来的结果不能再去驱动设备或改状态。
extension on CastController {
  /// 面板上的播放控制：指令失败（设备拒绝 / 超时）统一落到 error 态。
/// 会话内部的小工具：进入连接态、收拾本地资源。
  /// 进入「连接中」：重置这一集的状态并让面板跟着刷新。
  void _beginEpisode(int episode, Duration position, Duration duration, String title) {
    _pollTimer?.cancel();
    _busy = true;
    _played = false;
    _playing = false;
    _episode = episode;
    _position = position;
    _duration = duration;
    _title = title;
    _phase = CastPhase.connecting;
    _errorMessage = '';
    _upstreamErrorTicks = 0;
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

  /// 这一代会话仍然有效，且 [transport] 还是当前在用的控制端。
  bool _current(int generation, CastTransport transport) =>
      !_stale(generation) && identical(_transport, transport);

  bool _stale(int generation) => _disposed || generation != _generation;

  void _startPolling() {
    if (_disposed) {
      return;
    }
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(pollInterval, (_) => unawaited(_poll()));
  }

  void _fail(Object error) {
    _pollTimer?.cancel();
    _busy = false;
    _phase = CastPhase.error;
    _errorMessage = describeCastError(error);
    unawaited(_proxy.stop());
    _notify();
  }

  /// 电视刚起播时处于过渡态，这时发的 Seek 会被部分设备忽略：
  /// 等它报告 PLAYING 再发，最多等 10 秒。
  Future<void> _seekWhenPlaying(
    CastTransport transport,
    Duration target,
    int generation,
  ) async {
    for (int i = 0; i < 20; i++) {
      try {
        if (await transport.transportState() == 'PLAYING') {
          if (_current(generation, transport)) {
            await transport.seek(target);
          }
          return;
        }
      } catch (_) {
        // 查不到状态就继续等下一轮。
      }
      if (_stale(generation)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> _poll() async {
    final CastTransport? transport = _transport;
    if (transport == null || _busy || _polling || _phase != CastPhase.casting) {
      return;
    }
    final int generation = _generation;
    // 查询期间被停止 / 换集：这次的结果整个作废（取消计时器拦不住已经在
    // 等设备回话的那一轮）。
    bool live() =>
        _current(generation, transport) && !_busy && _phase == CastPhase.casting;
    _polling = true;
    final String state;
    try {
      state = await transport.transportState();
      if (!live()) {
        return;
      }
      final Duration? reported = await transport.position();
      if (!live()) {
        return;
      }
      if (reported != null) {
        _position = reported;
      }
    } catch (_) {
      // 偶发失败（设备忙、网络抖动）不算断开；连续失败才提示。
      if (live() && ++_failures == 3) {
        _errorMessage = '与电视失去联系，请确认它还开着且在同一 Wi-Fi';
        _notify();
      }
      return;
    } finally {
      _polling = false;
    }
    _failures = 0;
    // 设备拖动进度时会主动掐断一次连接，回源侧看到的是一次瞬断：
    // 连续两轮都报错才当作「地址已过期」提示出来。
    _upstreamErrorTicks = _proxy.lastError == null ? 0 : _upstreamErrorTicks + 1;
    _errorMessage = _proxy.lastError != null && _upstreamErrorTicks >= 2
        ? _proxy.lastError!
        : '';
    _applyState(state);
    _notify();
  }

  /// 进度越过本集时长也算播完：有的设备播完不报「停止」（会循环播放的
  /// 电视、测试接收器），只靠状态判定会永远连不上下一集。留 1 秒余量，
  /// 防止服务端给的时长比实际略短而掐掉片尾。
  void _applyState(String state) {
    final bool pastEnd = _duration > Duration.zero &&
        _position >= _duration + const Duration(seconds: 1);
    switch (state) {
      case 'PLAYING' when pastEnd:
        _played = true;
        _onEpisodeStopped();
      case 'PLAYING':
      case 'PAUSED_PLAYBACK':
        _played = true;
        _playing = state == 'PLAYING';
        if (++_ticks % 5 == 0) {
          _report(completed: false);
        }
      case 'STOPPED' when _played:
        _onEpisodeStopped();
      default:
        break;
    }
  }

  void _onEpisodeStopped() {
    final CastQueue queue = _queue!;
    _played = false;
    _playing = false;
    final bool ended = _duration > Duration.zero &&
        _position >= _duration - const Duration(seconds: 8);
    _report(completed: ended);
    _completedEpisode = ended;
    if (ended) {
      _position = _duration;
    }
    if (ended && queue.autoAdvance && _episode < queue.episodeCount) {
      unawaited(playEpisode(_episode + 1));
      return;
    }
    // 没播完就停了，而且本机这边回源一直在报错：是地址失效把设备断流了，
    // 不是用户在设备上按了停止。转成出错态——保留当前位置，面板给「重试」
    // （重新取址续播）。
    if (!ended && _upstreamErrorTicks >= 2 && _proxy.lastError != null) {
      _fail(StateError(_proxy.lastError!));
      return;
    }
    _phase = CastPhase.ended;
  }

  void _report({required bool completed}) {
    if (_position < const Duration(seconds: 1) && !completed) {
      return;
    }
    _queue?.onProgress(
      CastProgress(
        episode: _episode,
        position: _position,
        duration: _duration,
        completed: completed,
      ),
    );
  }
}
