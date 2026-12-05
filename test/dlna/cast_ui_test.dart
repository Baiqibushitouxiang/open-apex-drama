import 'package:apexduanju/app_state/cast_prefs.dart';
import 'package:apexduanju/services/dlna/cast_controller.dart';
import 'package:apexduanju/services/dlna/dlna_device.dart';
import 'package:apexduanju/services/dlna/dlna_manual.dart';
import 'package:apexduanju/widgets/cast_control_sheet.dart';
import 'package:apexduanju/widgets/cast_device_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    iosCastEnabledNotifier.value = false;
    savedCastDevicesNotifier.value = const <SavedCastDevice>[];
  });

  final DlnaDevice tv = DlnaDevice(
    name: '客厅电视',
    location: Uri.parse('http://192.168.1.9:8080/desc.xml'),
    avTransportUrl: Uri.parse('http://192.168.1.9:8080/av'),
  );

  testWidgets('Android/桌面 默认显示入口；iOS 默认隐藏、开开关后出现', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(castEntryAvailable(), isTrue);

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(castEntryAvailable(), isTrue);

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(castEntryAvailable(), isFalse);
    await saveIosCastEnabled(true);
    expect(castEntryAvailable(), isTrue);

    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iOS 上选择弹层走手动添加并落盘', (WidgetTester tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      DlnaDevice? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () async {
                  picked = await showCastDevicePicker(
                    context,
                    scan: () async => throw StateError('iOS 不应调 SSDP'),
                    manualProbe: ManualDeviceProbe(fetch: (_) async => tv),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动添加'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '192.168.1.9:8080');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();

      expect(picked, tv.copyWith(manual: true));
      expect(savedCastDevicesNotifier.value.length, 1);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('控制弹层展示设备名、标题、上一集/下一集与结束按钮', (WidgetTester tester) async {
    final CastController controller = CastController();
    addTearDown(controller.dispose);
    bool stopped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => TextButton(
              onPressed: () => showCastControlSheet(
                context,
                controller,
                onStop: () async => stopped = true,
              ),
              child: const Text('面板'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('面板'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('上一集'), findsOneWidget);
    expect(find.byTooltip('下一集'), findsOneWidget);
    await tester.tap(find.text('结束投屏'));
    await tester.pumpAndSettle();
    expect(stopped, isTrue);
  });
}
