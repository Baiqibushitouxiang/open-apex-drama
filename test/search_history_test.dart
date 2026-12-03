import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/search_history.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 全局通知器在用例之间会残留，先清掉模拟一次冷启动。
    searchHistory.value = const <String>[];
  });

  test('没有记录时读回空列表', () async {
    await loadSearchHistory();

    expect(searchHistory.value, isEmpty);
  });

  test('记录后重启能读回，且最新的在最前', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('闪婚');

    expect(searchHistory.value, <String>['闪婚', '总裁']);

    // 模拟冷启动：内存清零后重新加载。
    searchHistory.value = const <String>[];
    await loadSearchHistory();

    expect(searchHistory.value, <String>['闪婚', '总裁']);
  });

  test('重复搜索去重并提到最前，不产生第二条', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('闪婚');
    await recordSearchKeyword('总裁');

    expect(searchHistory.value, <String>['总裁', '闪婚']);
  });

  test('大小写只算同一个词，保留最新词形', () async {
    await recordSearchKeyword('HOLD 住');
    await recordSearchKeyword('别的');
    await recordSearchKeyword('hold 住');

    expect(searchHistory.value, <String>['hold 住', '别的']);
  });

  test('超过上限淘汰最旧的', () async {
    for (int i = 1; i <= kSearchHistoryLimit + 2; i++) {
      await recordSearchKeyword('词$i');
    }

    expect(searchHistory.value, hasLength(kSearchHistoryLimit));
    expect(searchHistory.value.first, '词${kSearchHistoryLimit + 2}');
    expect(searchHistory.value.contains('词1'), isFalse);
    expect(searchHistory.value.contains('词2'), isFalse);
  });

  test('空词与纯空白不记录', () async {
    await recordSearchKeyword('');
    await recordSearchKeyword('   ');

    expect(searchHistory.value, isEmpty);
  });

  test('队首已相同不重复写盘，长度不变', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('总裁');

    expect(searchHistory.value, <String>['总裁']);
  });

  test('删除单条与清空都能落盘', () async {
    await recordSearchKeyword('总裁');
    await recordSearchKeyword('闪婚');

    await removeSearchKeyword('总裁');
    expect(searchHistory.value, <String>['闪婚']);

    await clearSearchHistory();
    expect(searchHistory.value, isEmpty);

    searchHistory.value = <String>['脏数据'];
    await loadSearchHistory();
    expect(searchHistory.value, isEmpty);
  });
}
