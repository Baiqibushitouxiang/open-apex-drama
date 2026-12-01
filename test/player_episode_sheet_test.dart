import 'package:apexduanju/data/mock_data.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/player_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放页选集面板的打开时序：刚进播放页连点选集只能开出一层。
///
/// 面板要的季列表在缓存未命中时要等一次详情请求，播放页刚启动时分集也还没
/// 回来；这两段等待里用户会连点，回归点就是「不能叠出多层弹窗」。
///
/// 这里不注入播放器（测试环境没有 media_kit 原生库，播放页降级为纯 UI），
/// 横屏布局下选集按钮照常可用，正好覆盖「进了播放页分集还没到」的场景。
void main() {
  final Drama drama = mockHero;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  /// 横屏：非 compact 布局，纯 UI 环境下仍有 tooltip 为「选集」的入口按钮。
  Future<void> pumpPlayer(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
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
          darkTheme: AppTheme.dark,
          home: PlayerScreen(drama: drama),
        ),
      ),
    );
    // 只出一帧：首集分集与详情都还在路上，正是报障现场。
    await tester.pump();
  }

  testWidgets('面板打开后重复点入口不会叠出第二层', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);

    // 连点不会把面板叠起来：第二次点击落在遮罩上（关闭），入口也不会被穿透。
    await tester.tap(find.byTooltip('选集'), warnIfMissed: false);
    await tester.pump();
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('点击后面板立即打开，分集到了再补上', (WidgetTester tester) async {
    await pumpPlayer(tester);

    await tester.tap(find.byTooltip('选集'));
    await tester.pump();

    // 不等任何请求：面板已经可见，先给出加载提示。
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('正在加载分集…'), findsOneWidget);

    // 分集回来后同一个面板里补上，不需要关掉重开。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('正在加载分集…'), findsNothing);
    expect(find.byType(GridView), findsOneWidget);
  });
}
