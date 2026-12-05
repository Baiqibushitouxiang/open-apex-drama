import 'dart:typed_data';

import '../mp4_range.dart';
import 'cenc_layout.dart';
import 'dart:math' show min;

import 'mp4_boxes.dart';

/// 按 Range 读取远端加密 MP4 的 `moov` 并建立解密布局。
///
/// 不下载整个文件：先用一个窗口顺序扫顶层盒子找到 `moov`（水果的剧是
/// faststart，`moov` 在文件头；也兼容 `moov` 在文件尾的非 faststart 文件），
/// 再按需把它完整取回。
Future<CencLayout> loadCencLayout({
  required RangeFetcher fetch,
  required List<int> key,
}) async {
  const int window = 1 << 20;
  const int moovLimit = 64 << 20;
  final ({int bytes, int total}) _ = (bytes: 0, total: 0);
    final RangeChunk first = await fetch(0, window - 1);
  Uint8List data = first.bytes;
  final int total = first.total;
  int position = 0;
  int origin = 0;
  for (int i = 0; i < 64; i++) {
    if (position + 16 > origin + data.length) {
      if (position + 16 > total) {
        break;
      }
      origin = position;
      data = (await fetch(origin, min(origin + window, total) - 1)).bytes;
    }
    if (position + 16 > origin + data.length) {
      break;
    }
    final Uint8List head = Uint8List.sublistView(data, position - origin);
    int size = u32(head, 0);
    if (size == 1) {
      size = u64(head, 8);
    } else if (size == 0) {
      size = total - position;
    }
    if (size < 8 || size > total - position) {
      break;
    }
    if (fourcc(head, 4) != 'moov') {
      position += size;
      continue;
    }
    if (size > moovLimit) {
      break;
    }
    if (position + size > origin + data.length) {
      origin = position;
      data = (await fetch(position, position + size - 1)).bytes;
    }
    if (position + size > origin + data.length) {
      break;
    }
    final Uint8List moov = Uint8List.fromList(
      Uint8List.sublistView(data, position - origin, position - origin + size),
    );
    return CencLayout.parse(moov, position, total, key);
  }
  throw const Mp4StructureError('没有在视频里找到可解析的索引信息');
}

/// 把小写十六进制的内容密钥转成字节；长度不对就是拿错了密钥。
List<int> decodeContentKey(String hex) {
  if (hex.length != 32) {
    throw const Mp4StructureError('视频解密密钥无效');
  }
  return <int>[
    for (int i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
