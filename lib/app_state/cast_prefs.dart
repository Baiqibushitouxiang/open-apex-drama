import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/dlna/dlna_device.dart';

/// iOS 的「实验性：投屏到电视」开关。
///
/// iOS 14+ 发 SSDP 组播需要 Apple 审批的组播授权，自签包带不了，所以
/// iOS 上不能自动搜索设备，只能手动填电视地址。默认关闭，用户知情后打开。
final ValueNotifier<bool> iosCastEnabledNotifier = ValueNotifier<bool>(false);

/// 用户手动添加过的电视（描述文档地址 + 展示名）。
final ValueNotifier<List<SavedCastDevice>> savedCastDevicesNotifier =
    ValueNotifier<List<SavedCastDevice>>(const <SavedCastDevice>[]);

const String _kIosCastEnabledKey = 'cast.iosEnabled.v1';
const String _kSavedDevicesKey = 'cast.savedDevices.v1';

/// 当前平台是否展示投屏入口。Android / 桌面端始终可用；iOS 取决于开关。
bool castEntryAvailable() {
  if (kIsWeb) {
    return false;
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return iosCastEnabledNotifier.value;
  }
  return true;
}

/// 启动时恢复投屏偏好（在 runApp 前调用）。
Future<void> loadCastPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    iosCastEnabledNotifier.value = prefs.getBool(_kIosCastEnabledKey) ?? false;
    final String? raw = prefs.getString(_kSavedDevicesKey);
    savedCastDevicesNotifier.value = raw == null
        ? const <SavedCastDevice>[]
        : decodeSavedDevices(raw);
  } catch (_) {
    // 偏好读不出来不影响使用：按默认值处理。
  }
}

Future<void> saveIosCastEnabled(bool enabled) async {
  iosCastEnabledNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kIosCastEnabledKey, enabled);
  } catch (_) {
    // 落盘失败不影响本次会话状态。
  }
}

Future<void> addSavedCastDevice(DlnaDevice device) async {
  final List<SavedCastDevice> next = <SavedCastDevice>[
    for (final SavedCastDevice saved in savedCastDevicesNotifier.value)
      if (saved.location != device.location) saved,
    SavedCastDevice(name: device.name, location: device.location),
  ];
  savedCastDevicesNotifier.value = next;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedDevicesKey, encodeSavedDevices(next));
  } catch (_) {
    // 记不住只影响下次启动。
  }
}

Future<void> removeSavedCastDevice(Uri location) async {
  final List<SavedCastDevice> next = <SavedCastDevice>[
    for (final SavedCastDevice saved in savedCastDevicesNotifier.value)
      if (saved.location != location) saved,
  ];
  savedCastDevicesNotifier.value = next;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSavedDevicesKey, encodeSavedDevices(next));
  } catch (_) {
    // 同上。
  }
}

String encodeSavedDevices(List<SavedCastDevice> devices) => jsonEncode(
      <Map<String, String>>[
        for (final SavedCastDevice device in devices)
          <String, String>{'name': device.name, 'location': device.location.toString()},
      ],
    );

List<SavedCastDevice> decodeSavedDevices(String raw) {
  try {
    final Object? decoded = jsonDecode(raw);
    if (decoded is! List) {
      return const <SavedCastDevice>[];
    }
    return <SavedCastDevice>[
      for (final Object? item in decoded)
        if (item is Map && item['location'] is String)
          if (Uri.tryParse(item['location'] as String) case final Uri location)
            if (location.hasScheme && location.host.isNotEmpty)
              SavedCastDevice(
                name: item['name'] is String ? item['name'] as String : location.host,
                location: location,
              ),
    ];
  } catch (_) {
    return const <SavedCastDevice>[];
  }
}

/// 手动添加过的电视。
@immutable
class SavedCastDevice {
  const SavedCastDevice({required this.name, required this.location});

  final String name;
  final Uri location;

  @override
  bool operator ==(Object other) =>
      other is SavedCastDevice && other.location == location;

  @override
  int get hashCode => location.hashCode;
}
