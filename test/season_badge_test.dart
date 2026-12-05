import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/utils/season_badge.dart';

void main() {
  group('seasonBadgeFromTitle', () {
    test('识别中文数字季号', () {
      expect(seasonBadgeFromTitle('天官赐福 第二季'), '第2季');
      expect(seasonBadgeFromTitle('凡人修仙传第十二季'), '第12季');
      expect(seasonBadgeFromTitle('仙逆 第十季'), '第10季');
      expect(seasonBadgeFromTitle('剧名 第 3 季'), '第3季');
      expect(seasonBadgeFromTitle('某剧【第4季】'), '第4季');
      expect(seasonBadgeFromTitle('全角数字 第２季'), '第2季');
    });

    test('识别阿拉伯数字季号', () {
      expect(seasonBadgeFromTitle('某某 第2季'), '第2季');
      expect(seasonBadgeFromTitle('某某 第21季'), '第21季');
    });

    test('识别英文季号', () {
      expect(seasonBadgeFromTitle('Show Season 2'), '第2季');
      expect(seasonBadgeFromTitle('show SEASON3'), '第3季');
      expect(seasonBadgeFromTitle('Show 2nd Season'), '第2季');
    });

    test('识别 S+数字（前面不能是字母）', () {
      expect(seasonBadgeFromTitle('漫剧S2'), '第2季');
      expect(seasonBadgeFromTitle('漫剧 S12'), '第12季');
    });

    test('识别末尾无「第」字的季号', () {
      expect(seasonBadgeFromTitle('全球高考三季'), '第3季');
      expect(seasonBadgeFromTitle('某剧四季'), '第4季');
      expect(seasonBadgeFromTitle('某剧一季'), '第1季');
      expect(seasonBadgeFromTitle('某剧 12季'), '第12季');
      expect(seasonBadgeFromTitle('某剧十一季'), '第11季');
    });

    test('避免误报', () {
      expect(seasonBadgeFromTitle('KBS2 出品'), isNull); // 台标不是季
      expect(seasonBadgeFromTitle('爱情公寓5'), isNull); // 纯数字结尾不是季
      expect(seasonBadgeFromTitle('这部剧全3季'), isNull); // 总季数不是季号
      expect(seasonBadgeFromTitle('这部剧共十二季'), isNull); // 总季数不是季号
      expect(seasonBadgeFromTitle('一年四季'), isNull); // 成语不是季号
      expect(seasonBadgeFromTitle('四季'), isNull); // 全名只是「四季」不猜
      expect(seasonBadgeFromTitle('第2集精彩剧情'), isNull); // 集不是季
      expect(seasonBadgeFromTitle('三生三世十里桃花'), isNull); // 剧名里的数字词
      expect(seasonBadgeFromTitle('第两百季'), isNull); // 超出支持范围不乱猜
      expect(seasonBadgeFromTitle('普通剧名'), isNull);
    });

    test('季号越界（0 或超 99）不显示', () {
      expect(seasonBadgeFromTitle('第0季'), isNull);
    });
  });
}
