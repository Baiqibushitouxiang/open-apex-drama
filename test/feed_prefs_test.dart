import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:apexduanju/app_state/feed_prefs.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 全局值在用例之间会残留，先清掉模拟一次冷启动。
    feedLastSeriesId = '';
  });

  test('没有记录时读回空串', () async {
    await loadFeedPrefs();

    expect(feedLastSeriesId, isEmpty);
  });

  test('保存后重启能读回同一部剧', () async {
    await saveFeedLastSeriesId('s1');
    expect(feedLastSeriesId, 's1');

    // 模拟冷启动：内存清零后重新加载。
    feedLastSeriesId = '';
    await loadFeedPrefs();

    expect(feedLastSeriesId, 's1');
  });

  test('空 id 不覆盖已有记录', () async {
    await saveFeedLastSeriesId('s1');
    await saveFeedLastSeriesId('');

    expect(feedLastSeriesId, 's1');
  });
}
