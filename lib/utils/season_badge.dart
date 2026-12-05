/// 从剧名里解析「第几季」，用于搜索结果封面的左上角角标。
///
/// 刻意只认明确的季标记，宁可漏报也不误报：
/// - 「第2季 / 第二季 / 第 3 季」（含全角数字）
/// - 「Season 2 / SEASON2」（大小写不敏感）
/// - 「2nd Season / 3rd season」
/// - 「S2」（要求 S 前不是字母，排除 KBS2 这类台标；S 后不能紧跟数字，
///   避免把「S24」当成两季——S24 整体视为 24 季标记本身也可疑，
///   所以额外限制解析出的季号不超过 99）
/// - 纯数字结尾（如「爱情公寓5」）不是季标记，不匹配。
library;

final RegExp _cnSeason = RegExp(
  r'第\s*([0-9０-９一二两三四五六七八九十]+)\s*季',
);
final RegExp _enSeason = RegExp(
  r'Season\s*([0-9]+)',
  caseSensitive: false,
);
final RegExp _ordinalSeason = RegExp(
  r'([0-9]+)\s*(?:st|nd|rd|th)\s*Season',
  caseSensitive: false,
);

/// S 前不能是字母（排除 KBS2 / HS2 这类代号），S 后不能紧跟字母或数字
///（排除 SC2、S2X 之类）。用 String 扫描而非单个正则，方便定位匹配起点。
final RegExp _sSeason = RegExp(r'(?<![A-Za-z])S(\d{1,2})(?![0-9A-Za-z])');

/// 末尾「三季 / 四季 / 一季 / 3季」（无「第」字）：只认剧名结尾，
/// 且季数字前不能是年/月/日/天/周（排除「一年四季」这类成语）、
/// 全/共（排除「全3季」总季数）、也不能是数字或中文数字
///（排除从「十二季」中间截出「二季」这种误匹配）；
/// 整个剧名就只有「三季」两个字的不认，避免撞上同名短剧。
final RegExp _tailSeason = RegExp(
  r'''(?<![年月日天周全共0-9０-９一二两三四五六七八九十])([0-9０-９]{1,2}|[一二两三四五六七八九十]{1,3})季\s*$''',
);

/// 解析剧名中的季号，识别不到返回 null。
int? seasonNumberFromTitle(String title) {
  final RegExpMatch? cn = _cnSeason.firstMatch(title);
  if (cn != null) {
    final int? number = _parseCnNumber(cn.group(1)!);
    if (number != null && number >= 1) {
      return number;
    }
  }
  final RegExpMatch? en = _enSeason.firstMatch(title);
  if (en != null) {
    return _clampSeason(int.tryParse(en.group(1)!));
  }
  final RegExpMatch? ordinal = _ordinalSeason.firstMatch(title);
  if (ordinal != null) {
    return _clampSeason(int.tryParse(ordinal.group(1)!));
  }
  final RegExpMatch? s = _sSeason.firstMatch(title);
  if (s != null) {
    return _clampSeason(int.tryParse(s.group(1)!));
  }
  final RegExpMatch? tail = _tailSeason.firstMatch(title);
  if (tail != null && tail.start > 0) {
    final int? number = _parseCnNumber(tail.group(1)!);
    return number == null ? null : _clampSeason(number);
  }
  return null;
}

/// 角标文案：识别到季号给「第N季」，否则 null（卡片不显示该角标）。
String? seasonBadgeFromTitle(String title) {
  final int? number = seasonNumberFromTitle(title);
  return number == null ? null : '第$number季';
}

int? _clampSeason(int? value) {
  if (value == null || value < 1 || value > 99) {
    return null;
  }
  return value;
}

/// 中文数字（一两~九十九）转阿拉伯数字；认不出返回 null。
int? _parseCnNumber(String raw) {
  // 全角/半角数字直接转。
  final String normalized = raw
      .replaceAll('０', '0')
      .replaceAll('１', '1')
      .replaceAll('２', '2')
      .replaceAll('３', '3')
      .replaceAll('４', '4')
      .replaceAll('５', '5')
      .replaceAll('６', '6')
      .replaceAll('７', '7')
      .replaceAll('８', '8')
      .replaceAll('９', '9');
  if (normalized.isNotEmpty && int.tryParse(normalized) != null) {
    return int.parse(normalized);
  }

  const Map<String, int> digits = <String, int>{
    '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
    '六': 6, '七': 7, '八': 8, '九': 9,
  };
  // 只支持一~九十九，超出（百/千）不认为是季号。
  if (raw.contains('百') || raw.contains('千') || raw.contains('零')) {
    return null;
  }
  final int tenIndex = raw.indexOf('十');
  if (tenIndex < 0) {
    return digits[raw];
  }
  if (raw.length == 1) {
    return 10; // 「第十季」
  }
  final int? tens = tenIndex == 0 ? 1 : digits[raw.substring(0, tenIndex)];
  final String rest = raw.substring(tenIndex + 1);
  final int? ones = rest.isEmpty ? 0 : digits[rest];
  if (tens == null || (rest.isNotEmpty && ones == null)) {
    return null;
  }
  return tens * 10 + (ones ?? 0);
}
