import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全局播放偏好：倍速、自动连播、默认清晰度、桌面预加载。
///
/// 这些都是「用户习惯」而不是「单集状态」：在任意一部剧里调过之后，
/// 换剧、切集、重启应用都沿用同一个值。模式与 appearance.dart /
/// profile.dart 一致——全局 ValueNotifier + 启动加载 + 写入即通知。
final ValueNotifier<double> playbackRateNotifier = ValueNotifier<double>(1.0);

/// 自动连播：一集播完是否自动切下一集。
final ValueNotifier<bool> autoPlayNotifier = ValueNotifier<bool>(true);

/// 默认清晰度标签（如 `1080p`）；空串表示「自动」（按可用最高档选）。
final ValueNotifier<String> preferredDefinitionNotifier =
    ValueNotifier<String>('');

const String _kRateKey = 'playback.rate.v1';
const String _kAutoPlayKey = 'playback.autoPlay.v1';
const String _kDefinitionKey = 'playback.definition.v1';
const String _windowsPreloadKey = 'playback.windowsPreload.v1';
bool windowsPreloadEnabled = true;

/// 桌面端下一集预加载：只用 desktop 播放链路，设置页按平台展示。
/// 非 Windows（macOS）不读该值，保持播放页原有行为。
Future<void> saveWindowsPreload(bool enabled) async {
  windowsPreloadEnabled = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_windowsPreloadKey, enabled);
  } catch (_) {
    // 落盘失败时仍沿用本次选择。
  }
}

/// 本地默认倍速；1.0 表示原速。
const double kDefaultPlaybackRate = 1.0;

/// 可选倍速档位：播放页倍速面板与设置页「默认倍速」共用，避免两处漂移。
/// 上限 3.0 由 libmpv 的 `speed` 属性直接支持，无需额外处理音调。
const List<double> kPlaybackRateOptions = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  2.0,
  2.5,
  3.0,
];

/// 可选的默认清晰度档位；空串代表「自动」。
const List<String> kPlaybackDefinitionOptions = <String>[
  '',
  '1080p',
  '720p',
  '540p',
];

/// 档位在设置页上的显示文案。
String playbackDefinitionLabel(String definition) {
  return definition.isEmpty ? '自动' : definition;
}

/// 启动时恢复上次的播放偏好（在 runApp 前调用）。
///
/// SharedPreferences 不可用（widget 测试 / 插件未注册）时降级为默认值，
/// 接口行为一致。
Future<void> loadPlaybackPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final double? rate = prefs.getDouble(_kRateKey);
    windowsPreloadEnabled = prefs.getBool(_windowsPreloadKey) ?? true;
    autoPlayNotifier.value = prefs.getBool(_kAutoPlayKey) ?? true;
    preferredDefinitionNotifier.value =
        prefs.getString(_kDefinitionKey) ?? '';
    if (rate != null && rate > 0) {
      playbackRateNotifier.value = rate;
    }
  } catch (_) {
    playbackRateNotifier.value = kDefaultPlaybackRate;
    autoPlayNotifier.value = true;
    preferredDefinitionNotifier.value = '';
  }
}

/// 记住用户新选的倍速：更新全局状态并落盘，失败只影响下次启动的恢复。
Future<void> savePlaybackRate(double rate) async {
  if (rate <= 0) {
    return;
  }
  playbackRateNotifier.value = rate;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kRateKey, rate);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住自动连播开关。
Future<void> saveAutoPlay(bool enabled) async {
  autoPlayNotifier.value = enabled;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoPlayKey, enabled);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}

/// 记住默认清晰度；空串表示自动。
Future<void> savePreferredDefinition(String definition) async {
  preferredDefinitionNotifier.value = definition;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDefinitionKey, definition);
  } catch (_) {
    // 落盘失败不影响本次播放。
  }
}
