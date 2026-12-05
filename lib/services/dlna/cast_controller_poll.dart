part of 'cast_controller.dart';

/// 会话里与设备状态打交道的部分：轮询、起播后的 Seek 时机、播完判定。
extension on CastController {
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
          await transport.seek(target);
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
    _polling = true;
    final String state;
    try {
      state = await transport.transportState();
      final Duration? reported = await transport.position();
      if (reported != null) {
        _position = reported;
      }
    } catch (_) {
      // 偶发失败（设备忙、网络抖动）不算断开；连续失败才提示。
      if (++_failures == 3) {
        _errorMessage = '与电视失去联系，请确认它还开着且在同一 Wi-Fi';
        _notify();
      }
      return;
    } finally {
      _polling = false;
    }
    if (_busy || _phase != CastPhase.casting) {
      return;
    }
    _failures = 0;
    // 设备拖动进度时会主动掐断一次连接，回源侧看到的是一次瞬断：
    // 连续两轮都报错才当作「地址已过期」提示出来。
    _upstreamErrorTicks = _proxy.lastError == null ? 0 : _upstreamErrorTicks + 1;
    _errorMessage =
        _proxy.lastError != null && _upstreamErrorTicks >= 2 ? _proxy.lastError! : '';
    // 进度越过本集时长也算播完：有的设备播完不报「停止」（会循环播放的
    // 电视、测试接收器），只靠状态判定会永远连不上下一集。留 1 秒余量，
    // 防止服务端给的时长比实际略短而掐掉片尾。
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
    _notify();
  }

  void _onEpisodeStopped() {
    final CastQueue queue = _queue!;
    _played = false;
    _playing = false;
    final bool ended =
        _duration > Duration.zero &&
        _position >= _duration - const Duration(seconds: 8);
    _report(completed: ended);
    if (ended) {
      _position = _duration;
    }
    if (ended && queue.autoAdvance && _episode < queue.episodeCount) {
      unawaited(playEpisode(_episode + 1));
    } else {
      _phase = CastPhase.ended;
    }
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
