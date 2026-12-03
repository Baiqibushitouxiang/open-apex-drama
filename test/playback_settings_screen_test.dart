import 'package:apexduanju/app_state/danmaku_prefs.dart';
import 'package:apexduanju/app_state/playback_prefs.dart';
import 'package:apexduanju/screens/playback_settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    playbackRateNotifier.value = kDefaultPlaybackRate;
    preferredDefinitionNotifier.value = '';
    autoPlayNotifier.value = true;
    danmakuEnabledNotifier.value = true;
    danmakuSettingsNotifier.value = const DanmakuSettings();
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light, home: const PlaybackSettingsScreen()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('默认倍速点选后写入全局偏好并落盘', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.text('默认倍速'), findsOneWidget);
    expect(find.text('1x'), findsOneWidget);

    await tester.tap(find.text('默认倍速'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();

    expect(playbackRateNotifier.value, 1.5);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('playback.rate.v1'), 1.5);
  });

  testWidgets('新增的 2.5x / 3x 档位可选中并落盘', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.tap(find.text('默认倍速'));
    await tester.pumpAndSettle();

    expect(find.text('2.5x'), findsOneWidget);
    expect(find.text('3x'), findsOneWidget);

    await tester.tap(find.text('3x'));
    await tester.pumpAndSettle();

    expect(playbackRateNotifier.value, 3.0);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('playback.rate.v1'), 3.0);
  });

  testWidgets('默认清晰度可改为指定档位并记住', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.text('自动'), findsOneWidget);
    await tester.tap(find.text('默认清晰度'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1080p'));
    await tester.pumpAndSettle();

    expect(preferredDefinitionNotifier.value, '1080p');
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('playback.definition.v1'), '1080p');
  });

  testWidgets('自动连播开关写入全局偏好', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(autoPlayNotifier.value, isFalse);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('playback.autoPlay.v1'), isFalse);
  });

  testWidgets('弹幕字号档位与播放页面板共用同一份设置', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.tap(find.text('大'));
    await tester.pumpAndSettle();

    expect(danmakuSettingsNotifier.value.fontSize, 19);
  });

  test('新偏好启动加载时恢复，脏值回落默认', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'playback.autoPlay.v1': false,
      'playback.definition.v1': '720p',
    });
    await loadPlaybackPrefs();
    expect(autoPlayNotifier.value, isFalse);
    expect(preferredDefinitionNotifier.value, '720p');

    SharedPreferences.setMockInitialValues(<String, Object>{});
    await loadPlaybackPrefs();
    expect(autoPlayNotifier.value, isTrue);
    expect(preferredDefinitionNotifier.value, '');
    expect(playbackRateNotifier.value, kDefaultPlaybackRate);
  });
}
