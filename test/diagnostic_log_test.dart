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
  late File cache;
  late DateTime now;
  late DiagnosticLog log;

  DiagnosticLog openLog() =>
      DiagnosticLog(directory: () async => directory, now: () => now);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('apex_diagnostics_test');
    cache = File(
      '${directory.path}${Platform.pathSeparator}apex-diagnostics.json',
    );
    now = DateTime.utc(2026, 12, 1, 12);
    log = openLog();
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
    final DiagnosticLog restarted = openLog();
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
    final DiagnosticLog restarted = openLog();
    final String report = await _report(restarted);
    expect(report, contains('暂无近期诊断事件'));
    expect(report, isNot(contains('old_event')));
    expect(await cache.readAsString(), '[]');
  });

  test('concurrent and interleaved writers merge without duplicates', () async {
    final DiagnosticLog other = openLog();
    await _report(other);
    log.record('first_writer');
    other.record('second_writer');
    await Future.wait([log.flush(), other.flush()]);

    // The first writer's local view was captured before the second wrote.
    log.record('first_writer_again');
    await log.flush();
    final String report = await _report(openLog());
    expect(RegExp(r' first_writer\n').allMatches(report), hasLength(1));
    expect(RegExp(r' second_writer\n').allMatches(report), hasLength(1));
    expect(report, contains(' first_writer_again\n'));
  });

  test(
    'a recovered cache retries writes without waiting for new events',
    () async {
      log.record('before_failure');
      await log.flush();
      final blocker = await Directory('${cache.path}.tmp').create();
      log.record('pending_event');
      expect(await _report(log), contains(' pending_event'));
      expect(await cache.readAsString(), isNot(contains('pending_event')));

      await blocker.delete();
      await log.flush();
      final String report = await _report(openLog());
      expect(report, contains(' before_failure'));
      expect(RegExp(r' pending_event\n').allMatches(report), hasLength(1));
    },
  );

  test(
    'overflowing cached numbers do not block this or later exports',
    () async {
      await cache.writeAsString(
        '[{"time":${now.millisecondsSinceEpoch},"event":"sample",'
        '"valid":42,"overflow":1e400}]',
      );
      log.record('first_event');
      final String first = await _report(log);
      expect(first, contains(' sample valid=42\n'));
      expect(first, contains(' first_event\n'));
      expect(first, isNot(contains('overflow')));
      expect(await cache.readAsString(), isNot(contains('overflow')));

      log.record('second_event');
      expect(await _report(log), contains(' second_event\n'));
    },
  );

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
      final String disk = await cache.readAsString();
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
      for (final String text in [report, disk]) {
        expect(text, isNot(contains('private-')));
        expect(text, isNot(contains('main.dart:8:5')));
        expect(text, isNot(contains('not_finite')));
      }
    },
  );

  test(
    'ignores malformed cache entries and unsafe cached field values',
    () async {
      await cache.writeAsString(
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
