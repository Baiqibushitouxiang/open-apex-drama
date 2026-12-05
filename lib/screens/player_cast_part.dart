part of 'player_screen.dart';

/// 播放页的投屏会话接入：选设备、按集解析、连播、进度写历史、退出接回本地。
extension _PlayerScreenCast on _PlayerScreenState {
  /// 投屏按钮点击：投屏中唤出控制面板，否则先选设备。
  Future<void> _openCast() async {
    final CastController? active = _cast;
    if (active != null && active.phase != CastPhase.idle) {
      await _showCastControls(active);
      return;
    }
    await _pickAndStartCast();
  }

  Future<void> _pickAndStartCast() async {
    final DlnaDevice? device = await showCastDevicePicker(context);
    if (device == null || !mounted) {
      return;
    }
    await _startCast(device);
  }

  Future<void> _startCast(DlnaDevice device) async {
    final CastController? previous = _cast;
    if (previous != null) {
      previous.dispose();
      _cast = null;
    }
    final Player? player = _player;
    final Duration startAt = player?.state.position ?? Duration.zero;
    final Duration duration = player?.state.duration ?? Duration.zero;
    _castLocalWasPlaying = player?.state.playing ?? false;
    // 先暂停本地播放，避免手机 / 电脑和电视同时出声。
    try {
      await player?.pause();
    } catch (_) {}
    final CastController controller = CastController();
    if (!mounted) {
      controller.dispose();
      return;
    }
    _cast = controller;
    _rebuildForCast();
    final CastQueue queue = CastQueue(
      episodeCount: _episodeCount > 0 ? _episodeCount : _episode,
      autoAdvance: _autoPlay,
      load: _loadCastEpisode,
      title: (int number) => '${_activeDrama.title} ${_titleForEpisode(number)}',
      onProgress: _recordCastProgress,
    );
    unawaited(
      controller.start(
        device: device,
        queue: queue,
        episode: _episode,
        userAgent: kCdnUserAgent,
        startAt: startAt,
        duration: duration,
      ),
    );
    await _showCastControls(controller);
  }

  Future<void> _showCastControls(CastController controller) async {
    await showCastControlSheet(
      context,
      controller,
      onStop: () => _stopCast(resumeLocal: true),
      onSwitchDevice: () => unawaited(_pickAndStartCast()),
    );
    if (mounted) {
      _rebuildForCast();
    }
  }

  /// 为投屏解析第 [number] 集的媒体：当前集且已有缓存时直接复用，省一次解析额度。
  Future<CastMedia?> _loadCastEpisode(int number) async {
    final PlaybackBundle? current = _bundle;
    if (number == _episode && current != null) {
      return castMediaFor(current, preferred: _preferredDefinition);
    }
    final PlaybackRepository repo = ref.read(playbackRepositoryProvider);
    List<EpisodeInfo> episodes = _episodes;
    if (episodes.isEmpty) {
      episodes = await repo.episodes(_seriesId);
      _episodes = episodes;
      if (episodes.isNotEmpty) {
        _episodeCount = episodes.length;
      }
    }
    final EpisodeInfo? episode =
        episodes.where((EpisodeInfo item) => item.number == number).firstOrNull;
    if (episode == null) {
      return null;
    }
    final PlaybackBundle bundle = await repo.resolveForPlayback(episode.id);
    return castMediaFor(bundle, preferred: _preferredDefinition);
  }

  void _recordCastProgress(CastProgress progress) {
    final Duration total = progress.duration;
    unawaited(
      _history
          .upsertWatchProgress(
            snapshotFromDrama(
              _activeDrama,
              episodeNumber: progress.episode,
              episodeTitle: _titleForEpisode(progress.episode),
              progressSeconds: progress.position.inSeconds,
              durationSeconds: total.inSeconds,
            ),
          )
          .catchError((Object error) {
            debugPrint('[cast] 进度落盘失败: $error');
          }),
    );
  }

  /// 停止投屏；[resumeLocal] 为 true 时把电视最后停的集号与进度接回本地。
  Future<void> _stopCast({required bool resumeLocal}) async {
    final CastController? controller = _cast;
    _cast = null;
    if (controller == null) {
      return;
    }
    final ({int episode, Duration position}) last = await controller.stop();
    controller.dispose();
    if (!mounted) {
      return;
    }
    _rebuildForCast();
    if (!resumeLocal) {
      return;
    }
    if (last.episode != _episode) {
      _episode = last.episode;
      await _boot(
        resumeFrom: last.position,
        playWhenReady: _castLocalWasPlaying,
      );
      return;
    }
    final Player? player = _player;
    if (player == null) {
      return;
    }
    if (last.position > Duration.zero) {
      await player.seek(last.position);
    }
    if (_castLocalWasPlaying) {
      await player.play();
    }
  }
}
