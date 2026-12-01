import 'package:shared_preferences/shared_preferences.dart';

/// 「看剧」页（全屏滑动流）上次停留的那部剧。
///
/// 这条流直接吃首页「推荐」频道第一页，如果每次都从第一条开始，观感就是
/// 「每次进来都是同一批、同样的顺序」。记住位置后，下次从它的下一部接着
/// 往下播，才像一条连续的推荐流。
const String _kLastSeriesKey = 'watchFeed.lastSeriesId.v1';

/// 上次停留的剧 id；空串表示还没有记录。
String feedLastSeriesId = '';

/// 启动时恢复（在 runApp 前调用）；SharedPreferences 不可用时保持空串。
Future<void> loadFeedPrefs() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    feedLastSeriesId = prefs.getString(_kLastSeriesKey) ?? '';
  } catch (_) {
    // 测试环境没有插件，沿用内存值即可。
  }
}

/// 记录停留位置；写到同一部时不重复落盘。
Future<void> saveFeedLastSeriesId(String seriesId) async {
  if (seriesId.isEmpty || seriesId == feedLastSeriesId) {
    return;
  }
  feedLastSeriesId = seriesId;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLastSeriesKey, seriesId);
  } catch (_) {
    // 落盘失败时内存值仍然生效。
  }
}
