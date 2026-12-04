import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpClient, HttpClientRequest, HttpClientResponse, Platform;

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/privacy_prefs.dart';

/// 自建轻量遥测后端接收地址。
///
/// 可通过 `--dart-define=TELEMETRY_ENDPOINT=https://...` 在构建期覆盖；
/// 缺省指向官网子路径。若为空字符串则静默跳过上报。
const String kTelemetryEndpoint = String.fromEnvironment(
  'TELEMETRY_ENDPOINT',
  defaultValue: 'https://apexdrama.sxapex.com/api/telemetry',
);

/// 极简匿名遥测服务：
/// - 严格遵守 [telemetryEnabledNotifier]，关闭后不发任何请求。
/// - 只上报匿名安装 ID、应用版本、平台与事件名，绝不携带个人或观影数据。
/// - 全程异步、短超时、静默吞错，绝不影响主流程体验。
class TelemetryService {
  TelemetryService._();

  static final TelemetryService instance = TelemetryService._();

  static const Duration _timeout = Duration(seconds: 3);

  String? _appVersion;

  /// 上报冷启动事件（在 runApp 之后异步调用，不阻塞首帧）。
  void trackAppLaunch() {
    unawaited(track('app_launch'));
  }

  /// 上报单个匿名事件。
  Future<void> track(
    String event, {
    Map<String, Object?> extra = const <String, Object?>{},
  }) async {
    if (!telemetryEnabledNotifier.value) {
      return;
    }
    if (kTelemetryEndpoint.isEmpty) {
      return;
    }
    final Uri? uri = Uri.tryParse(kTelemetryEndpoint);
    if (uri == null || !uri.hasScheme) {
      return;
    }
    final String version = await _resolveVersion();
    final Map<String, Object?> payload = <String, Object?>{
      'event': event,
      'install_id': anonymousInstallId,
      'app_version': version,
      'platform': _platformName(),
      'ts': DateTime.now().toUtc().toIso8601String(),
      if (extra.isNotEmpty) 'extra': extra,
    };
    await _postJson(uri, payload);
  }

  Future<String> _resolveVersion() async {
    if (_appVersion != null) {
      return _appVersion!;
    }
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      _appVersion = '${info.version}+${info.buildNumber}';
    } catch (_) {
      _appVersion = 'unknown';
    }
    return _appVersion!;
  }

  String _platformName() {
    if (kIsWeb) {
      return 'web';
    }
    return Platform.operatingSystem;
  }

  Future<void> _postJson(Uri uri, Map<String, Object?> payload) async {
    final HttpClient client = HttpClient()..connectionTimeout = _timeout;
    try {
      final HttpClientRequest request = await client
          .postUrl(uri)
          .timeout(_timeout);
      request.headers.set('content-type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final HttpClientResponse response = await request.close().timeout(
        _timeout,
      );
      await response.drain<void>().timeout(_timeout);
    } catch (_) {
      // 遥测失败静默忽略，不打扰用户。
    } finally {
      client.close(force: true);
    }
  }
}
