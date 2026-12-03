import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/player/player_environment.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/watch_feed_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_clock.dart';
import 'support/fake_platform_player.dart';

/// 桌面端「看剧」流：滚一格滚轮、按一次方向键都应整页切下一部，
/// 而不是先滚出一截、再由 PageScrollPhysics 吸附。
void main() {
  late FakeClock clock;

  setUp(() {
    clock = FakeClock();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 桌面平台覆盖要在用例体内收回：测试框架在用例结束时检查
  /// foundation 的调试变量是否被改动，晚于 tearDown。
  void desktopTest(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (WidgetTester tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  PlayerEnvironment environment() {
    return PlayerEnvironment(
      now: clock.now,
      platformPlayerFactory: () => FakePlatformPlayer(),
    );
  }

  Future<void> pumpFeed(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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
          home: WatchFeedScreen(environment: environment()),
        ),
      ),
    );
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  /// 切页会触发下一部的解析（mock 仓库带 400ms 延迟），收尾前把定时器跑完，
  /// 否则框架会报「用例结束时仍有待处理 timer」。
  Future<void> drain(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  PageController controllerOf(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView)).controller!;

  Future<void> scrollWheel(WidgetTester tester, double dy) async {
    final TestPointer pointer = TestPointer(1, PointerDeviceKind.mouse);
    final Offset center = tester.getCenter(find.byType(PageView));
    await tester.sendEventToBinding(pointer.hover(center));
    await tester.sendEventToBinding(pointer.scroll(Offset(0, dy)));
    await tester.pumpAndSettle();
  }

  desktopTest('滚一格滚轮整页切到下一部', (WidgetTester tester) async {
    await pumpFeed(tester);
    expect(controllerOf(tester).page, moreOrLessEquals(0));

    await scrollWheel(tester, 100);

    expect(controllerOf(tester).page, moreOrLessEquals(1));
    await drain(tester);
    expect(tester.takeException(), isNull);
  });

  desktopTest('反向滚轮整页切回上一部', (WidgetTester tester) async {
    await pumpFeed(tester);
    await scrollWheel(tester, 100);
    expect(controllerOf(tester).page, moreOrLessEquals(1));

    await scrollWheel(tester, -100);

    expect(controllerOf(tester).page, moreOrLessEquals(0));
    await drain(tester);
    expect(tester.takeException(), isNull);
  });

  desktopTest('方向键 ↓ / ↑ 整页切换', (WidgetTester tester) async {
    await pumpFeed(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(controllerOf(tester).page, moreOrLessEquals(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(controllerOf(tester).page, moreOrLessEquals(0));
    await drain(tester);
    expect(tester.takeException(), isNull);
  });
}
