import 'dart:convert';
import 'dart:io';

import 'package:apexduanju/services/diagnostic_log.dart';
import 'package:flutter_test/flutter_test.dart';

enum _Output { mediaCodec }

Future<String> _report(DiagnosticLog log) => log.buildReport(
  appVersion: '1.6.1+161',
  platform: 'android',
  osVersion: 'Android 16',
);

void main() {
  late Directory directory;
  late DateTime now;
  late DiagnosticLog log;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('apex_diagnostics_test');
    now = DateTime.utc(2026, 12, 1, 12);
    log = DiagnosticLog(directory: () async => directory, now: () => now);
    addTearDown(() async {
      await log.flush();
      await directory.delete(recursive: true);
    });
  });

  test('retains the latest 300 entries across launches', () async {
    for (int index = 0; index <= 300; index++) {
      log.record('sample', {'index': index});
    }
    await log.flush();
    final restarted = DiagnosticLog(
      directory: () async => directory,
      now: () => now,
    );
    restarted.record('app_start');
    final String report = await _report(restarted);
    expect(RegExp(r' sample index=').allMatches(report), hasLength(299));
    expect(report, isNot(contains('sample index=1\n')));
    expect(report, contains('sample index=2\n'));
    expect(report, contains('sample index=300\n'));
    expect(report, endsWith(' app_start\n'));
  });

  test('removes expired entries from the report and persisted cache', () async {
    log.record('old_event');
    await log.flush();
    now = now.add(const Duration(hours: 49));
    final restarted = DiagnosticLog(
      directory: () async => directory,
      now: () => now,
    );
    final String report = await _report(restarted);
    expect(report, contains('暂无近期诊断事件'));
    expect(report, isNot(contains('old_event')));
    expect(
      directory.listSync().whereType<File>().single.readAsStringSync(),
      '[]',
    );
  });

  test('keeps recent events exportable when cache writes fail', () async {
    final blocked = File('${directory.path}${Platform.pathSeparator}blocked');
    await blocked.writeAsString('not a directory');
    log = DiagnosticLog(
      directory: () async => Directory(blocked.path),
      now: () => now,
    );
    log.record('app_start');
    expect(await _report(log), contains(' app_start'));
  });

  test(
    'never persists raw messages, URLs, credentials or external frames',
    () async {
      log.record('player_ready', {
        'output': _Output.mediaCodec,
        'buffering': false,
        'position_ms': 1000,
        'not_finite': double.nan,
        'raw': 'https://cdn.example/video?sign=private-token',
        'details': 'Authorization: Basic private-credential',
        'nested': ['private-list'],
        'time': 1,
      });
      log.recordAppError(
        AppDiagnosticError.framework,
        StackTrace.fromString(
          '#0  fn (file:///Users/private-user/test.dart:1:2)\n'
          '#1  fn (package:apexduanju/screens/player_screen.dart:20:10)\n'
          '#2  fn (package:apexduanju/main.dart:8:5)\n',
        ),
      );
      final String report = await _report(log);
      final String cache = directory
          .listSync()
          .whereType<File>()
          .single
          .readAsStringSync();
      expect(report, contains('app_version=1.6.1+161'));
      expect(report, contains('platform=android'));
      expect(report, contains('os_version=Android 16'));
      expect(report, contains('2026-12-01T12:00:00.000Z player_ready'));
      expect(
        report,
        contains('output=mediaCodec buffering=false position_ms=1000'),
      );
      expect(
        report,
        contains(
          'app_error kind=framework source=screens/player_screen.dart:20:10',
        ),
      );
      for (final String text in [report, cache]) {
        expect(text, isNot(contains('private-')));
        expect(text, isNot(contains('main.dart:8:5')));
        expect(text, isNot(contains('not_finite')));
      }
    },
  );

  test(
    'ignores malformed cache entries and unsafe cached field values',
    () async {
      await File(
        '${directory.path}${Platform.pathSeparator}apex-diagnostics.json',
      ).writeAsString(
        jsonEncode([
          {'time': null, 'event': 'broken'},
          {
            'time': now.millisecondsSinceEpoch,
            'event': 'sample',
            'raw': 'https://cdn.example/secret',
            'source': 'fake.dart:1:2',
          },
        ]),
      );
      final String report = await _report(log);
      expect(report, contains(' sample\n'));
      expect(report, isNot(contains('broken')));
      expect(report, isNot(contains('secret')));
      expect(report, isNot(contains('fake.dart')));
    },
  );
}
