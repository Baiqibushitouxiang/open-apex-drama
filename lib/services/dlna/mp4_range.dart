import 'dart:typed_data';

/// 一次按 Range 取回的数据：[bytes] 与文件总长度 [total]。
class RangeChunk {
  const RangeChunk(this.bytes, this.total);

  final Uint8List bytes;
  final int total;
}

/// 从 [uri] 取回 `[start, end]` 闭区间，并报告文件总长度。
typedef RangeFetcher = Future<RangeChunk> Function(int start, int end);

/// 解析 `Range` 请求头；[total] 为 null 表示长度未知。
///
/// 返回 (起, 止, 是否合法)。没有 Range 头时是整个文件。
({int start, int end, bool valid}) parseRangeHeader(String? header, int total) {
  if (header == null || header.isEmpty) {
    return (start: 0, end: total - 1, valid: true);
  }
  if (!header.startsWith('bytes=') || header.contains(',')) {
    return (start: 0, end: 0, valid: false);
  }
  final List<String> parts = header.substring(6).split('-');
  if (parts.length != 2) {
    return (start: 0, end: 0, valid: false);
  }
  final String first = parts[0].trim();
  final String last = parts[1].trim();
  if (first.isEmpty) {
    final int? suffix = int.tryParse(last);
    if (suffix == null || suffix <= 0) {
      return (start: 0, end: 0, valid: false);
    }
    final int start = total - suffix > 0 ? total - suffix : 0;
    return (start: start, end: total - 1, valid: true);
  }
  final int? start = int.tryParse(first);
  if (start == null || start < 0 || start >= total) {
    return (start: 0, end: 0, valid: false);
  }
  int end = total - 1;
  if (last.isNotEmpty) {
    final int? requested = int.tryParse(last);
    if (requested == null || requested < start) {
      return (start: 0, end: 0, valid: false);
    }
    if (requested < end) {
      end = requested;
    }
  }
  return (start: start, end: end, valid: true);
}
