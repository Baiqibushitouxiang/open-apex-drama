import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 移动端横屏上下滑切集（issue #32）：
///
/// - 上滑 / 下滑跟竖屏同一套阈值与松手判定，过阈值才切集，否则回弹；
/// - 锁定态不切集；
/// - 切集前控制层已收起时，切集途中的暂停不把控制层弹出来；
///   切集前控制层可见（或用户自己暂停）时行为不变。
void main() {
  late List<FakePlatformPlayer> created;

  setUp(() {
    created = <FakePlatformPlayer>[];
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// mock 仓库带人为延迟，开流前还要等一帧再等 350ms：推进足够的时间。
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpPlayer(WidgetTester tester, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(MockCatalogRepository()),
          playbackRepositoryProvider.overrideWithValue(
            MockPlaybackRepository(),
          ),
          rankRepositoryProvider.overrideWithValue(MockRankRepository()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: PlayerScreen(
            drama: mockHero,
            environment: PlayerEnvironment(
              now: FakeClock().now,
              platformPlayerFactory: () {
                final FakePlatformPlayer player = FakePlatformPlayer();
                created.add(player);
                return player;
              },
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  /// 分步上滑 / 下滑 [delta]（单次大跳会被识别器当作越界抖动）。
  Future<void> swipe(WidgetTester tester, Offset delta) async {
    final TestGesture gesture = await tester.startGesture(
      const Offset(400, 200),
    );
    final int steps = 10;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(delta / steps.toDouble());
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    // 松手后的提交 / 回弹动画（240ms）；此刻切集已启动、新流尚未打开。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
  }

  int openCount() => created.single.calls
      .where((String call) => call.startsWith('open:'))
      .length;

  double controlsOpacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find.byKey(const Key('player-controls')))
      .opacity;

  /// 让移动端控制层播放 2 秒后自动收起。
  Future<void> hideControls(WidgetTester tester) async {
    await created.single.play();
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(controlsOpacity(tester), 0);
  }

  testWidgets('横屏上滑过阈值切到下一集，下滑切回上一集', (WidgetTester tester) async {
    await pumpPlayer(tester);
    expect(openCount(), 1);

    await swipe(tester, const Offset(0, -300));
    await settle(tester);
    expect(openCount(), 2, reason: '上滑应切到下一集');

    await swipe(tester, const Offset(0, 300));
    await settle(tester);
    expect(openCount(), 3, reason: '下滑应切回上一集');
  });

  testWidgets('横屏小幅滑动回弹，不切集', (WidgetTester tester) async {
    await pumpPlayer(tester);

    // 400 高的 28% 是 112：位移不足且速度不够快，应回弹。
    await swipe(tester, const Offset(0, -60));
    await settle(tester);
    expect(openCount(), 1);
  });

  testWidgets('锁定后横屏上滑不切集', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('锁定控制层'));
    await tester.pump(const Duration(milliseconds: 400));
    await swipe(tester, const Offset(0, -300));
    await settle(tester);
    expect(openCount(), 1, reason: '锁定态禁用滑动切集');
  });

  testWidgets('控制层已收起时，切集途中不弹控制层', (WidgetTester tester) async {
    await pumpPlayer(tester);
    await hideControls(tester);

    await swipe(tester, const Offset(0, -300));
    // 切集开流时播放器先发一次 playing(false)：不能当成用户暂停。
    await created.single.pause();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(controlsOpacity(tester), 0, reason: '切集前已隐藏，应保持隐藏');

    await settle(tester);
    expect(openCount(), 2);

    // 新集起播后回到普通规则：用户自己暂停仍然常显。
    await created.single.play();
    await tester.pump();
    await created.single.pause();
    await tester.pump();
    expect(controlsOpacity(tester), 1);
  });

  testWidgets('控制层可见时切集，途中暂停仍保持可见', (WidgetTester tester) async {
    await pumpPlayer(tester);
    expect(controlsOpacity(tester), 1);

    await swipe(tester, const Offset(0, -300));
    await created.single.pause();
    await tester.pump();
    expect(controlsOpacity(tester), 1, reason: '切集前可见，不应被藏起来');
    await settle(tester);
    expect(openCount(), 2);
  });
}
