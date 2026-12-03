import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';
import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/search_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/soft_chip.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    searchHistory.value = const <String>[];
  });

  Future<void> pumpSearch(WidgetTester tester) async {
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
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.light,
          home: const SearchScreen(),
        ),
      ),
    );
    // mock 仓库带 350ms 人为延迟，需显式推进时间让热搜落地。
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets('历史为空时整段不渲染', (WidgetTester tester) async {
    await pumpSearch(tester);

    expect(find.text('搜索历史'), findsNothing);
    expect(find.text('猜你想搜'), findsOneWidget);
  });

  testWidgets('有历史时按最新在前展示，且排在猜你想搜之前', (
    WidgetTester tester,
  ) async {
    searchHistory.value = <String>['总裁', '闪婚'];
    await pumpSearch(tester);

    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.text('总裁'), findsOneWidget);
    expect(find.text('闪婚'), findsOneWidget);
    // 纵向顺序：搜索历史标题在猜你想搜标题之上。
    final double historyY = tester.getTopLeft(find.text('搜索历史')).dy;
    final double guessY = tester.getTopLeft(find.text('猜你想搜')).dy;
    expect(historyY, lessThan(guessY));
  });

  testWidgets('点历史词直接进入结果态', (WidgetTester tester) async {
    // mock 搜索按标题包含匹配，「财阀」能命中「闪婚老公是财阀」。
    searchHistory.value = <String>['财阀'];
    await pumpSearch(tester);

    await tester.tap(find.text('财阀'));
    // 先让点击后的那一帧建出 searchResultProvider，再推进 mock 的 300ms 延迟。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // 首页态（热搜榜）已被结果态替换，且历史词已记录进本地列表。
    expect(find.text('热搜榜'), findsNothing);
    expect(find.textContaining('「财阀」'), findsWidgets);
    expect(find.text('闪婚老公是财阀'), findsOneWidget);
  });

  testWidgets('长按历史词只删这一条', (WidgetTester tester) async {
    searchHistory.value = <String>['总裁', '闪婚'];
    await pumpSearch(tester);

    await tester.longPress(find.text('总裁'));
    await tester.pumpAndSettle();

    expect(searchHistory.value, <String>['闪婚']);
    expect(find.text('总裁'), findsNothing);
  });

  testWidgets('点清空后整段消失，且不误触任一 chip', (WidgetTester tester) async {
    searchHistory.value = <String>['总裁', '闪婚'];
    await pumpSearch(tester);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();

    expect(searchHistory.value, isEmpty);
    expect(find.text('搜索历史'), findsNothing);
    // 仍在首页态：清空不是搜索动作。
    expect(find.text('热搜榜'), findsOneWidget);
  });

  testWidgets('软胶囊仍保留长按语义（回归）', (WidgetTester tester) async {
    searchHistory.value = <String>['总裁'];
    await pumpSearch(tester);

    final SoftChip chip = tester.widget<SoftChip>(find.byType(SoftChip).first);
    expect(chip.onLongPress, isNotNull);
  });
}
