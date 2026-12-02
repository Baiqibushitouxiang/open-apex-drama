import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// 关窗退出的收尾协调：先把进度落盘，再统一释放还活着的播放器。
///
/// 为什么必须有这一步：关窗时引擎直接销毁 FlutterView，不会 unmount 组件树，
/// 播放页 / 看剧页的 `dispose` 根本不会执行。而 media_kit_video 的
/// `VideoOutput` 析构会回头调用引擎的纹理注册表（`UnregisterTexture`），
/// 引擎已经在 teardown 时这一步就是 use-after-free——表现是窗口关掉后
/// 1~3 秒弹出「该内存不能为 read」（故障模块 flutter_windows.dll，
/// 0xc0000005）。退出前主动停播并释放播放器，纹理才能在引擎还活着时注销。
class PlayerShutdown {
  PlayerShutdown._();

  static final PlayerShutdown instance = PlayerShutdown._();

  /// 落盘任务的等待上限：卡住或失败都不能把关窗拖成无响应。
  static const Duration saveTimeout = Duration(milliseconds: 1500);

  /// 播放器释放的等待上限：正常几百毫秒，超时也放行退出。
  static const Duration releaseTimeout = Duration(milliseconds: 1500);

  /// 释放完成后的冷却：Dart 侧 `dispose` 只等到「向原生发出 Dispose」，
  /// media_kit_video 的 `VideoOutput` 析构（注销纹理）跑在它自己的 std::thread
  /// 上，不等我们。留一小段时间让那个线程收尾，避免它和引擎销毁撞在一起。
  static const Duration releaseGrace = Duration(milliseconds: 300);

  /// 退出前要先跑完的落盘任务，由页面登记 / 注销。
  final Set<Future<void> Function()> _savers = <Future<void> Function()>{};

  /// 进程内创建过、可能还活着的播放器；[PlayerEnvironment.createPlayer] 登记。
  final Set<Player> _players = <Player>{};

  void registerSaver(Future<void> Function() save) => _savers.add(save);

  void unregisterSaver(Future<void> Function() save) => _savers.remove(save);

  void track(Player player) => _players.add(player);

  void untrack(Player player) => _players.remove(player);

  /// 关窗请求的处理体：落盘 → 停播并释放播放器。
  ///
  /// 返回释放的播放器个数，供调用方记诊断；任何一步失败都放行退出。
  Future<int> beforeExit() async {
    for (final Future<void> Function() save in _savers.toList(growable: false)) {
      try {
        await save().timeout(saveTimeout);
      } catch (error) {
        debugPrint('[exit] 退出前落盘失败: $error');
      }
    }
    final List<Player> players = _players.toList(growable: false);
    _players.clear();
    final List<Future<void>> releases = <Future<void>>[
      for (final Player player in players) _release(player),
    ];
    try {
      await Future.wait(releases).timeout(releaseTimeout);
    } catch (error) {
      debugPrint('[exit] 退出前释放播放器超时: $error');
    }
    if (players.isNotEmpty) {
      await Future<void>.delayed(releaseGrace);
    }
    return players.length;
  }

  /// 已释放过的播放器再 dispose 会抛（media_kit 的断言），这里一律吞掉：
  /// 退出路径上重复释放只说明这一路早被页面自己关掉了。
  Future<void> _release(Player player) async {
    try {
      await player.stop();
    } catch (_) {}
    try {
      await player.dispose();
    } catch (_) {}
  }
}
