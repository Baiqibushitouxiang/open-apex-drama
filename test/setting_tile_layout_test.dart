import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/theme/app_theme.dart';
import 'package:apexduanju/widgets/setting_tile.dart';

/// 回归：带值行的「值 + 箭头」必须贴住卡片右边缘。
/// 曾因标题 Expanded 与值 Flexible 各 flex:1 平分剩余宽度，
/// 值和箭头被挤到卡片中间（Windows 宽窗下表现为中段独立一列）。
void main() {
  /// pump 一个指定宽度的卡片，返回 (卡片矩形, 箭头矩形)。
  Future<(Rect, Rect)> pumpTile(
    WidgetTester tester, {
    required double cardWidth,
    required String title,
    String? value,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: cardWidth,
              child: Material(
                key: const ValueKey<String>('card'),
                child: SettingTile(
                  icon: Icons.hd_outlined,
                  title: title,
                  value: value,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return (
      tester.getRect(find.byKey(const ValueKey<String>('card'))),
      tester.getRect(find.byIcon(Icons.chevron_right_rounded)),
    );
  }

  testWidgets('桌面宽窗：值行的箭头贴右，不落在卡片中段', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (Rect card, Rect chevron) = await pumpTile(
      tester,
      cardWidth: 960,
      title: '清晰度选择',
      value: '1080P',
    );

    expect(card.width, 960);
    expect(card.right - chevron.right, 16, reason: '箭头应贴住卡片内边距');
    expect(chevron.right, greaterThan(card.center.dx), reason: '不得落在中段');
  });

  testWidgets('窄屏：长值被截断而不是溢出或挤掉标题', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (Rect card, Rect chevron) = await pumpTile(
      tester,
      cardWidth: 288,
      title: '应用官网',
      value: 'apexdrama.sxapex.com',
    );

    expect(tester.takeException(), isNull);
    expect(card.right - chevron.right, 16);
    expect(find.text('应用官网'), findsOneWidget);
  });

  testWidgets('无值行与有值行箭头同一右边缘', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final (_, Rect withValue) = await pumpTile(
      tester,
      cardWidth: 960,
      title: '检查更新',
      value: 'v1.6.1',
    );
    final (_, Rect withoutValue) = await pumpTile(
      tester,
      cardWidth: 960,
      title: '隐私设置',
    );

    expect(withValue.right, withoutValue.right);
  });
}
