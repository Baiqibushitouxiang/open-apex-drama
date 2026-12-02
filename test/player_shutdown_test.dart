import 'dart:async';

import 'package:apexduanju/player/player_shutdown.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final PlayerShutdown shutdown = PlayerShutdown.instance;

  test('退出收尾按登记顺序跑落盘任务', () async {
    final List<String> calls = <String>[];
    Future<void> first() async => calls.add('first');
    Future<void> second() async => calls.add('second');
    shutdown.registerSaver(first);
    shutdown.registerSaver(second);
    addTearDown(() {
      shutdown.unregisterSaver(first);
      shutdown.unregisterSaver(second);
    });

    await shutdown.beforeExit();

    expect(calls, <String>['first', 'second']);
  });

  test('落盘失败不阻断其它任务，也不阻断退出', () async {
    final List<String> calls = <String>[];
    Future<void> failing() async {
      calls.add('failing');
      throw StateError('disk full');
    }

    Future<void> after() async => calls.add('after');
    shutdown.registerSaver(failing);
    shutdown.registerSaver(after);
    addTearDown(() {
      shutdown.unregisterSaver(failing);
      shutdown.unregisterSaver(after);
    });

    await shutdown.beforeExit();

    expect(calls, <String>['failing', 'after']);
  });

  test('页面销毁后注销的任务不再执行', () async {
    bool called = false;
    Future<void> save() async => called = true;
    shutdown.registerSaver(save);
    shutdown.unregisterSaver(save);

    await shutdown.beforeExit();

    expect(called, isFalse);
  });

  test('落盘卡住时按超时放行退出', () async {
    final Completer<void> stuck = Completer<void>();
    Future<void> stuckSave() => stuck.future;
    shutdown.registerSaver(stuckSave);
    addTearDown(() => shutdown.unregisterSaver(stuckSave));

    final Stopwatch watch = Stopwatch()..start();
    final int released = await shutdown.beforeExit();

    expect(released, 0);
    expect(
      watch.elapsed,
      greaterThanOrEqualTo(PlayerShutdown.saveTimeout - const Duration(milliseconds: 50)),
    );
    // 收尾用的是 timeout 包装，原 Future 卡住不影响退出。
    expect(stuck.isCompleted, isFalse);
  });
}
