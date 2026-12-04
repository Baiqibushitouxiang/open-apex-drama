import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 隐私与匿名遥测偏好：默认开启，用户可在「隐私设置」中随时关闭。
final ValueNotifier<bool> telemetryEnabledNotifier = ValueNotifier<bool>(true);

const String _kTelemetryEnabledKey = 'privacy.telemetryEnabled.v1';
const String _kInstallIdKey = 'privacy.installId.v1';

String _cachedInstallId = '';

/// 匿名随机安装 ID（仅用于去重统计活跃度与版本分布，卸载或重置即失效）。
String get anonymousInstallId => _cachedInstallId;

/// 启动时恢复隐私偏好与匿名安装 ID（在 runApp 前调用）。
Future<void> loadPrivacyPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    telemetryEnabledNotifier.value =
        prefs.getBool(_kTelemetryEnabledKey) ?? true;
    String? id = prefs.getString(_kInstallIdKey);
    if (id == null || id.isEmpty) {
      id = _generateInstallId();
      await prefs.setString(_kInstallIdKey, id);
    }
    _cachedInstallId = id;
  } catch (_) {
    telemetryEnabledNotifier.value = true;
    _cachedInstallId = _cachedInstallId.isEmpty
        ? _generateInstallId()
        : _cachedInstallId;
  }
}

/// 更新匿名遥测开关并持久化。
Future<void> saveTelemetryEnabled(bool enabled) async {
  telemetryEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTelemetryEnabledKey, enabled);
  } catch (_) {
    // 落盘失败不影响本次会话状态。
  }
}

/// 重置匿名安装 ID（用户想刷新匿名标识时可调用）。
Future<void> resetAnonymousInstallId() async {
  final String next = _generateInstallId();
  _cachedInstallId = next;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kInstallIdKey, next);
  } catch (_) {
    // 忽略落盘异常。
  }
}

String _generateInstallId() {
  final Random rng = Random.secure();
  final StringBuffer buf = StringBuffer();
  for (int i = 0; i < 16; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}
