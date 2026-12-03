import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kSearchHistoryKey = 'search.history.v1';

/// 最多保留多少条搜索词。够覆盖近期检索，又不至于清一次要滑半天。
const int kSearchHistoryLimit = 10;

/// 搜索历史（最新在前）；空列表表示还没搜过。
///
/// 只存关键词原文，不存时间戳或剧集信息——历史回答的是「我搜过什么词」，
/// 不是「我看过什么剧」，后者归 `watch_store`。
final ValueNotifier<List<String>> searchHistory = ValueNotifier<List<String>>(
  const <String>[],
);

/// 启动时恢复（在 runApp 前调用）；SharedPreferences 不可用时保持空列表。
Future<void> loadSearchHistory() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    searchHistory.value = List<String>.unmodifiable(
      prefs.getStringList(_kSearchHistoryKey) ?? const <String>[],
    );
  } catch (_) {
    // 测试环境没有插件，沿用内存值即可。
  }
}

/// 记录一次搜索：置顶、去重（大小写不敏感）、截断到上限。
///
/// 与队首完全相同时不重复落盘，避免反复点同一个词也写盘。
Future<void> recordSearchKeyword(String keyword) async {
  final String text = keyword.trim();
  if (text.isEmpty) {
    return;
  }
  final List<String> current = searchHistory.value;
  if (current.isNotEmpty && current.first == text) {
    return;
  }
  final String folded = text.toLowerCase();
  final List<String> next = <String>[
    text,
    ...current.where((String item) => item.toLowerCase() != folded),
  ];
  if (next.length > kSearchHistoryLimit) {
    next.removeRange(kSearchHistoryLimit, next.length);
  }
  searchHistory.value = List<String>.unmodifiable(next);
  await _persist();
}

/// 删除单条（长按历史项）。不存在的词直接忽略。
Future<void> removeSearchKeyword(String keyword) async {
  final List<String> current = searchHistory.value;
  final String folded = keyword.trim().toLowerCase();
  final List<String> next = current
      .where((String item) => item.toLowerCase() != folded)
      .toList(growable: false);
  if (next.length == current.length) {
    return;
  }
  searchHistory.value = List<String>.unmodifiable(next);
  await _persist();
}

/// 清空全部历史。
Future<void> clearSearchHistory() async {
  if (searchHistory.value.isEmpty) {
    return;
  }
  searchHistory.value = const <String>[];
  await _persist();
}

/// 落盘当前列表；失败时内存值仍然生效。
Future<void> _persist() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kSearchHistoryKey, searchHistory.value);
  } catch (_) {
    // 落盘失败不影响本次会话内的展示。
  }
}
