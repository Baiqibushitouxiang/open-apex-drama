// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 读取命令行参数 `--name value`。
String? argValue(List<String> args, String name) {
  final int index = args.indexOf(name);
  return index >= 0 && index + 1 < args.length ? args[index + 1] : null;
}

/// 解析 SSDP / HTTP 头（大小写不敏感）。
String? dlnaHeader(String text, String name) {
  final RegExpMatch? match = RegExp(
    '^${RegExp.escape(name)}:\\s*(.+?)\\s*\$',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(text);
  return match?.group(1);
}

/// 取 SOAP / XML 第一个同名标签的文本内容（兼容命名空间前缀）。
String dlnaTag(String xml, String tag) {
  final RegExpMatch? match = RegExp(
    '<(?:\\w+:)?$tag[^>]*>(.*?)</(?:\\w+:)?$tag>',
    caseSensitive: false,
    dotAll: true,
  ).firstMatch(xml);
  return unescapeXml(match?.group(1)?.trim() ?? '');
}

String escapeXml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String unescapeXml(String value) => value
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

String formatDlnaTime(Duration value) {
  final int total = value.inSeconds.clamp(0, 359999);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(total ~/ 3600)}:${two((total % 3600) ~/ 60)}:'
      '${two(total % 60)}';
}

Duration? parseDlnaTime(String value) {
  final List<String> chunks = value.trim().split(':');
  if (chunks.length < 2 || chunks.length > 3) {
    return null;
  }
  int seconds = 0;
  for (final String chunk in chunks) {
    final int? part = int.tryParse(chunk);
    if (part == null || part < 0) {
      return null;
    }
    seconds = seconds * 60 + part;
  }
  return Duration(seconds: seconds);
}

/// 真的向发送端的转发地址取一段流，模拟电视读文件头。
///
/// 拉前 256KB：验证可达性与 Range，并检查这一段里 `moov` 的加密声明
/// 已被抹掉（`encv` / `enca` / `sinf` / `senc` 都不应出现）——出现就说明
/// 发送端没走解密分支，电视拿到的是解不了的加密 MP4。
Future<void> probeStream(String url) async {
  if (url.isEmpty) {
    return;
  }
  String direct(Uri _) => 'DIRECT';
  final HttpClient client = HttpClient()
    // 局域网地址不走系统 / 环境代理（否则会得到代理的 502）。
    ..findProxy = direct
    ..connectionTimeout = const Duration(seconds: 6);
  try {
    const int probeBytes = 256 * 1024;
    final HttpClientRequest request = await client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${probeBytes - 1}');
    final HttpClientResponse response = await request.close();
    final BytesBuilder buffer = await response.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (BytesBuilder buffer, List<int> chunk) => buffer..add(chunk),
    );
    final Uint8List head = buffer.takeBytes();
    final String range = response.headers.value('content-range') ?? '-';
    print(
      '[拉流验证] ${response.statusCode} '
      '${response.headers.contentType} ${head.length}B range=$range',
    );
    if (response.statusCode != 200 && response.statusCode != 206) {
      print('[拉流验证] 状态异常，请检查发送端转发 / CDN');
      return;
    }
    final String text = latin1.decode(head);
    final List<String> leftovers = <String>[
      for (final String marker in <String>['encv', 'enca', 'sinf', 'senc'])
        if (text.contains(marker)) marker,
    ];
    if (leftovers.isEmpty) {
      print('[拉流验证] 头部已无加密标记：电视侧可按普通 MP4 解析');
    } else {
      print('[拉流验证] 头部仍有加密标记 $leftovers：发送端没有解密这一路流');
    }
  } catch (error) {
    print('[拉流验证] 失败：$error');
  } finally {
    client.close(force: true);
  }
}

/// 选一个电视 / 手机可达的局域网 IPv4，优先无线网卡。
Future<String?> lanAddress() async {
  final List<NetworkInterface> interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
    includeLoopback: false,
    includeLinkLocal: false,
  );
  String? fallback;
  for (final NetworkInterface interface in interfaces) {
    final bool wireless = <String>['wlan', 'wifi', 'wi-fi', 'en0'].any(
      (String item) => interface.name.toLowerCase().contains(item),
    );
    for (final InternetAddress address in interface.addresses) {
      if (!_isPrivate(address.address)) {
        continue;
      }
      if (wireless) {
        return address.address;
      }
      fallback ??= address.address;
    }
  }
  return fallback;
}

bool _isPrivate(String address) {
  final List<int> parts = address
      .split('.')
      .map((String part) => int.tryParse(part) ?? -1)
      .toList();
  if (parts.length != 4 || parts.any((int part) => part < 0)) {
    return false;
  }
  return parts[0] == 10 ||
      (parts[0] == 192 && parts[1] == 168) ||
      (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31);
}
