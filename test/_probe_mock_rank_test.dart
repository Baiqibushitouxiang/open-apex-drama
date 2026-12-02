// 集成回归：验证 MockRankRepository 的两级目录与演员样本。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/repository/mock_repositories.dart';
import 'package:apexduanju/models/catalog.dart';
import 'package:apexduanju/providers/data_providers.dart';
import 'package:apexduanju/screens/rank_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        rankRepositoryProvider.overrideWithValue(MockRankRepository()),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const RankScreen()),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('默认内容只有一组同名榜，且能切到演员内容', (tester) async {
    await _pump(tester);
    // 默认内容「全部」的三个榜，同名榜不重复出现。
    expect(find.text('热播榜'), findsOneWidget);
    expect(find.text('新剧榜'), findsOneWidget);
    expect(find.text('完结榜'), findsOneWidget);
    // 一级内容分类存在。
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('真人剧'), findsOneWidget);
    expect(find.text('演员'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    // 切到演员：演员行按名字展示，且不伪造剧集。
    await tester.tap(find.text('演员'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('林晚星'), findsOneWidget);
    expect(find.text('宋知遥'), findsOneWidget);
    expect(find.text('700万人气'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 切回真人剧：只有它自己的两个榜。
    await tester.tap(find.text('真人剧'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('热播榜'), findsOneWidget);
    expect(find.text('新剧榜'), findsOneWidget);
    expect(find.text('完结榜'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('Mock 仓库按 content/board 返回不同条目', () async {
    final MockRankRepository repo = MockRankRepository();
    final RankPage hot = await repo.rankPage(
      contentId: 'all',
      boardId: 'all_hot',
    );
    final RankPage done = await repo.rankPage(
      contentId: 'all',
      boardId: 'all_done',
    );
    final RankPage actor = await repo.rankPage(contentId: 'actor');
    expect(hot.contentId, 'all');
    expect(hot.boardId, 'all_hot');
    expect(hot.entries.map((RankEntry e) => e.rank), isNotEmpty);
    expect(hot.entries.every((RankEntry e) => e.drama != null), isTrue);
    expect(done.entries.first.drama!.id, isNot(hot.entries.first.drama!.id));
    expect(actor.entries.length, 3);
    expect(actor.entries.every((RankEntry e) => e.isActor), isTrue);
    expect(actor.entries.every((RankEntry e) => e.drama == null), isTrue);
    expect(
      actor.tabs
          .where((RankTab t) => t.selected)
          .map((RankTab t) => t.contentId),
      <String>['actor'],
    );
    // 同名榜在目录里仍各自独立（全部 / 真人剧 各有热播榜）。
    expect(actor.tabs.where((RankTab t) => t.label == '热播榜').length, 2);
  });
}
