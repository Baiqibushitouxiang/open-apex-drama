import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/screens/settings_screen.dart';
import 'package:apexduanju/theme/app_theme.dart';

/// 分享通道的返回值 / 行为由各用例注入。
const String _shareChannel = 'dev.fluttercommunity.plus/share';
const String _pathProviderChannel = 'plugins.flutter.io/path_provider';

/// 报告文本：分享的文件内容应与它逐字节一致。
const String _report = 'ApexDrama 诊断日志\nformat=1\napp_version=1.6.1+161\n';

Future<String> _fixedReport({
  required String appVersion,
  required String platform,
  required String osVersion,
}) async => _report;

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

void main() {
  final List<Object?> clipboardWrites = <Object?>[];
  final List<MethodCall> shareCalls = <MethodCall>[];
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 固定版本，报告头与「关于我们」右侧的版本号都可断言。
    PackageInfo.setMockInitialValues(
      appName: 'ApexDrama',
      packageName: 'com.apexdrama.app',
      version: '1.6.1',
      buildNumber: '161',
      buildSignature: '',
    );
    clipboardWrites.clear();
    shareCalls.clear();
    tempDir = await Directory.systemTemp.createTemp('apex_export_test');
    _messenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method == 'Clipboard.setData') {
        clipboardWrites.add(call.arguments);
      }
      return null;
    });
    // 分享插件会把 XFile.fromData 落到临时目录，这里给一个可检查的目录。
    _messenger.setMockMethodCallHandler(
      const MethodChannel(_pathProviderChannel),
      (MethodCall call) async => tempDir.path,
    );
  });

  tearDown(() async {
    _messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    _messenger.setMockMethodCallHandler(
      const MethodChannel(_pathProviderChannel),
      null,
    );
    _messenger.setMockMethodCallHandler(
      const MethodChannel(_shareChannel),
      null,
    );
    await tempDir.delete(recursive: true);
  });

  /// 注入固定报告，避免界面测试触碰真实缓存目录。
  Future<List<Map<String, String>>> pumpSettings(
    WidgetTester tester, {
    DiagnosticReportBuilder? builder,
  }) async {
    final List<Map<String, String>> arguments = <Map<String, String>>[];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: SettingsScreen(
            buildDiagnosticReport:
                builder ??
                ({
                  required String appVersion,
                  required String platform,
                  required String osVersion,
                }) async {
                  arguments.add(<String, String>{
                    'appVersion': appVersion,
                    'platform': platform,
                    'osVersion': osVersion,
                  });
                  return _report;
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return arguments;
  }

  Future<void> openExportDialog(WidgetTester tester) async {
    final Finder tile = find.text('导出诊断日志');
    await tester.scrollUntilVisible(
      tile,
      120,
      scrollable: find.byType(Scrollable),
    );
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pumpAndSettle();
  }

  /// 分享插件会真的写临时文件，dart:io 的 future 只在真实事件循环上完成；
  /// 假时钟里要交替让出真实时间与 pump，等分享通道调用落地。
  Future<void> tapShareAndSettle(WidgetTester tester) async {
    await tester.tap(find.text('分享文件'));
    for (int i = 0; i < 30 && shareCalls.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('export entry sits right before 关于我们 and explains scope', (
    WidgetTester tester,
  ) async {
    await pumpSettings(tester);

    final Finder exportTile = find.text('导出诊断日志');
    final Finder aboutTile = find.text('关于我们');
    expect(exportTile, findsOneWidget);
    expect(
      tester.getTopLeft(exportTile).dy,
      lessThan(tester.getTopLeft(aboutTile).dy),
    );

    await openExportDialog(tester);
    expect(find.text('导出诊断日志'), findsNWidgets(2)); // 行 + 对话框标题
    expect(find.textContaining('只记录在本机'), findsOneWidget);
    expect(find.textContaining('不会自动上传'), findsOneWidget);
    expect(find.textContaining('分享与否由你决定'), findsOneWidget);
    expect(find.text('复制文本'), findsOneWidget);
    expect(find.text('分享文件'), findsOneWidget);
  });

  testWidgets('dialog survives a narrow screen with large text', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: SettingsScreen(buildDiagnosticReport: _fixedReport),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await openExportDialog(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('复制文本'), findsOneWidget);
    expect(find.text('分享文件'), findsOneWidget);
  });

  testWidgets('copy puts the report on the clipboard', (
    WidgetTester tester,
  ) async {
    final List<Map<String, String>> arguments = await pumpSettings(tester);
    await openExportDialog(tester);

    await tester.tap(find.text('复制文本'));
    await tester.pumpAndSettle();

    expect(clipboardWrites, <Object?>[
      <String, Object?>{'text': _report},
    ]);
    expect(find.text('诊断日志已复制，可直接粘贴发送'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);

    // 版本取构建信息：版本号 + 构建号，和 release 产物对得上。
    expect(arguments.single['appVersion'], '1.6.1+161');
    expect(arguments.single['platform'], isNotEmpty);
    expect(arguments.single['osVersion'], isNotEmpty);
  });

  testWidgets('share sends a UTF-8 .txt file anchored to the entry', (
    WidgetTester tester,
  ) async {
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      return 'dev.fluttercommunity.plus/share/success';
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    final MethodCall share = shareCalls.single;
    expect(share.method, 'share');
    final Map<Object?, Object?> args = share.arguments as Map<Object?, Object?>;
    final List<Object?> paths = args['paths']! as List<Object?>;
    expect(paths, hasLength(1));
    final String path = paths.single! as String;
    expect(path, endsWith('.txt'));
    expect(File(path).readAsStringSync(), _report);
    expect(
      File(path).readAsBytesSync(),
      utf8.encode(_report),
      reason: '文件必须是 UTF-8 编码',
    );
    expect(args['mimeTypes'], <Object?>['text/plain']);
    // iPad / macOS 的弹层锚点：宽高与位置都要给出。
    for (final String key in <String>[
      'originX',
      'originY',
      'originWidth',
      'originHeight',
    ]) {
      expect(args[key], isNotNull, reason: key);
    }
    expect(find.text('已交给系统分享'), findsOneWidget);
  });

  testWidgets('cancelled share is not an error', (WidgetTester tester) async {
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      return ''; // dismissed
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    expect(shareCalls.single.method, 'share');
    expect(tester.takeException(), isNull);
    expect(find.text('已交给系统分享'), findsNothing);
    expect(find.textContaining('无法调起'), findsNothing);
    expect(find.textContaining('失败'), findsNothing);
  });

  testWidgets('failed share tells the user to copy instead', (
    WidgetTester tester,
  ) async {
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      throw PlatformException(code: 'unavailable');
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('无法调起系统分享，可以复制文本后手动发送'), findsOneWidget);
    expect(clipboardWrites, isEmpty, reason: '失败时不能偷偷写剪贴板');
  });

  testWidgets('unavailable share result is neither success nor error', (
    WidgetTester tester,
  ) async {
    // Windows 等平台的插件不报告结果，通道返回 unavailable；插件把 null
    // 返回值也映射成同一个结果。此时不能声称已分享，也不能报失败。
    _messenger.setMockMethodCallHandler(const MethodChannel(_shareChannel), (
      MethodCall call,
    ) async {
      shareCalls.add(call);
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
    await pumpSettings(tester);
    await openExportDialog(tester);

    await tapShareAndSettle(tester);

    expect(shareCalls.single.method, 'share');
    expect(tester.takeException(), isNull);
    expect(find.text('已交给系统分享'), findsNothing);
    expect(find.textContaining('无法调起'), findsNothing);
    expect(find.textContaining('失败'), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(clipboardWrites, isEmpty, reason: '结果不可知时不能偷偷写剪贴板');
  });

  testWidgets('report failure suggests retrying', (WidgetTester tester) async {
    await pumpSettings(
      tester,
      builder:
          ({
            required String appVersion,
            required String platform,
            required String osVersion,
          }) async {
            throw StateError('cache unavailable');
          },
    );
    await openExportDialog(tester);

    await tester.tap(find.text('复制文本'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('导出失败，可以稍后重试'), findsOneWidget);
    expect(clipboardWrites, isEmpty);
  });
}
