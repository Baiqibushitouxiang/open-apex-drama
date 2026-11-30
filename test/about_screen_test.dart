import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/project_info.dart';
import 'package:apexduanju/screens/about_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  for (final Size size in <Size>[const Size(320, 640), const Size(390, 844)]) {
    for (final bool dark in <bool>[false, true]) {
      testWidgets('about screen at $size dark=$dark', (
        WidgetTester tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.light,
              darkTheme: AppTheme.dark,
              themeMode: dark ? ThemeMode.dark : ThemeMode.light,
              home: const AboutScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('应用官网'), findsOneWidget);
        expect(find.text(projectWebsiteShort), findsOneWidget);

        final Image logo = tester.widget<Image>(
          find.byWidgetPredicate(
            (Widget w) =>
                w is Image &&
                w.image is AssetImage &&
                (w.image as AssetImage)
                    .assetName
                    .contains('logo-transparent'),
          ),
        );
        expect(logo.width, 104);
      });
    }
  }
}
