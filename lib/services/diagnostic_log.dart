import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

enum AppDiagnosticError { framework, unhandled }

/// Recent, structured events for user-initiated export. Never store raw logs.
class DiagnosticLog {
  DiagnosticLog({
    Future<Directory> Function()? directory,
    DateTime Function()? now,
  }) : _directory = directory ?? getApplicationCacheDirectory,
       _now = now ?? DateTime.now;

  static final DiagnosticLog instance = DiagnosticLog();
  static const int _maxEntries = 300;
  static const Duration _retention = Duration(hours: 48);
  static final RegExp _name = RegExp(r'^[a-z][a-zA-Z0-9_]{0,39}$');
  static const String _sourceLocation =
      r'[a-z0-9_/]{1,120}\.dart:\d{1,6}:\d{1,6}';
  static final RegExp _sourceFrame = RegExp(
    '\\(package:apexduanju/($_sourceLocation)\\)(?:\\n|\$)',
  );
  static final RegExp _sourceValue = RegExp('^$_sourceLocation\$');

  final Future<Directory> Function() _directory;
  final DateTime Function() _now;
  final List<Map<String, Object>> _entries = [];
  File? _file;
  Future<void>? _load;
  Future<void> _writes = Future<void>.value();
  Timer? _saveTimer;
  bool _dirty = false;

  Future<void> initialize() => _load ??= _loadEntries();

  /// Only pass fixed names, enums, booleans and numeric diagnostics.
  void record(String event, [Map<String, Object> fields = const {}]) {
    if (!_name.hasMatch(event)) return;
    _record(event, {
      for (final field in fields.entries)
        if (_name.hasMatch(field.key) &&
            field.key != 'event' &&
            field.key != 'time' &&
            field.key != 'source' &&
            (field.value is bool ||
                field.value is num && (field.value as num).isFinite ||
                field.value is Enum &&
                    _name.hasMatch((field.value as Enum).name)))
          field.key: switch (field.value) {
            final Enum value => value.name,
            final Object value => value,
          },
    });
  }

  void recordAppError(AppDiagnosticError kind, StackTrace? stack) {
    final String? source = stack == null
        ? null
        : _sourceFrame.firstMatch(stack.toString())?.group(1);
    _record('app_error', {'kind': kind.name, 'source': ?source});
  }

  void _record(String event, Map<String, Object> fields) {
    _entries.add({
      'time': _now().millisecondsSinceEpoch,
      'event': event,
      ...fields,
    });
    _trim();
    _dirty = true;
    _saveTimer ??= Timer(
      const Duration(milliseconds: 400),
      () => unawaited(flush()),
    );
  }

  void _trim() {
    final int cutoff = _now().subtract(_retention).millisecondsSinceEpoch;
    final int previousLength = _entries.length;
    _entries.removeWhere((entry) => (entry['time'] as int) < cutoff);
    if (_entries.length > _maxEntries) {
      _entries.removeRange(0, _entries.length - _maxEntries);
    }
    _dirty = _dirty || _entries.length != previousLength;
  }

  Future<void> _loadEntries() async {
    try {
      final Directory directory = await _directory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}apex-diagnostics.json',
      );
      _file = file;
      if (!await file.exists()) return;
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is List) {
        final int cutoff = _now().subtract(_retention).millisecondsSinceEpoch;
        for (final value in decoded.reversed) {
          if (_entries.length >= _maxEntries) break;
          if (value case {'time': final int time, 'event': final String event}
              when time >= cutoff &&
                  time <= _now().millisecondsSinceEpoch &&
                  _name.hasMatch(event)) {
            final entry = value as Map<String, dynamic>;
            _entries.insert(0, {
              'time': time,
              'event': event,
              for (final field in entry.entries)
                if (field.key != 'time' &&
                    field.key != 'event' &&
                    _name.hasMatch(field.key))
                  if (field.value is bool ||
                      field.value is num ||
                      field.value is String &&
                          (field.key == 'source'
                              ? event == 'app_error' &&
                                    _sourceValue.hasMatch(field.value as String)
                              : _name.hasMatch(field.value as String)))
                    field.key: field.value as Object,
            });
          }
        }
        _dirty = _dirty || _entries.length < decoded.length;
      }
    } on Exception {
      // The system can clear the cache; loss of diagnostics must not affect playback.
    }
  }

  Future<void> flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    return _writes = _writes.then((_) async {
      await initialize();
      _trim();
      final File? file = _file;
      if (!_dirty || file == null) return;
      _dirty = false;
      try {
        final File pending = await File('${file.path}.tmp')
            .writeAsString(jsonEncode(_entries));
        await pending.rename(file.path);
      } on FileSystemException {
        // Keep the in-memory events available when writing the cache fails.
      }
    });
  }

  Future<String> buildReport({
    required String appVersion,
    required String platform,
    required String osVersion,
  }) async {
    await flush();
    final output = StringBuffer('ApexDrama 诊断日志\n')
      ..writeln('format=1')
      ..writeln('app_version=$appVersion')
      ..writeln('platform=$platform')
      ..writeln('os_version=$osVersion')
      ..writeln('exported_at=${_now().toUtc().toIso8601String()}')
      ..writeln()
      ..writeln('仅含用于排查的应用和播放事件。不含原始错误文本、播放链接、账号或凭据。')
      ..writeln('播放进度与视频尺寸不是实际出帧的证明。')
      ..writeln();
    if (_entries.isEmpty) output.writeln('暂无近期诊断事件。');
    for (final entry in _entries) {
      final String time = DateTime.fromMillisecondsSinceEpoch(
        entry['time'] as int,
        isUtc: true,
      ).toIso8601String();
      output.write('$time ${entry['event']}');
      for (final field in entry.entries) {
        if (field.key == 'time' || field.key == 'event') continue;
        output.write(' ${field.key}=${field.value}');
      }
      output.writeln();
    }
    return output.toString();
  }
}
