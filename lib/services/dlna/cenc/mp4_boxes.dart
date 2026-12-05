import 'dart:typed_data';

/// MP4 盒子（box）：类型与在 [data] 中的字节区间。
///
/// [body] 是 8 字节头（或 16 字节 largesize 头）之后的位置。
class Mp4Box {
  const Mp4Box(this.type, this.start, this.body, this.end);

  final String type;
  final int start;
  final int body;
  final int end;

  int get size => end - start;
}

/// 结构无法识别：文件不是预期的非分段 CENC MP4。
class Mp4StructureError implements Exception {
  const Mp4StructureError([this.message = '加密视频的文件结构无法识别']);

  final String message;

  @override
  String toString() => message;
}

ByteData _view(Uint8List d) =>
    ByteData.view(d.buffer, d.offsetInBytes, d.lengthInBytes);

int u32(Uint8List data, int offset) => _view(data).getUint32(offset);

int u64(Uint8List data, int offset) => _view(data).getUint64(offset);

int u16(Uint8List data, int offset) => _view(data).getUint16(offset);

String fourcc(Uint8List data, int offset) =>
    String.fromCharCodes(data, offset, offset + 4);

/// 就地把盒子类型改成 `free`：长度不变，电视解析时直接跳过。
void blankType(Uint8List data, int offset) {
  data.setRange(offset, offset + 4, _free);
}

final Uint8List _free = Uint8List.fromList('free'.codeUnits);

/// 解析 [start, end) 内的一串同级盒子。
List<Mp4Box> mp4Boxes(Uint8List data, int start, int end) {
  final List<Mp4Box> boxes = <Mp4Box>[];
  while (start < end) {
    if (end - start < 8) {
      throw const Mp4StructureError();
    }
    int size = u32(data, start);
    int header = 8;
    if (size == 1) {
      if (end - start < 16) {
        throw const Mp4StructureError();
      }
      size = u64(data, start + 8);
      header = 16;
    } else if (size == 0) {
      size = end - start;
    }
    if (size < header || size > end - start) {
      throw const Mp4StructureError();
    }
    boxes.add(Mp4Box(fourcc(data, start + 4), start, start + header, start + size));
    start += size;
  }
  return boxes;
}

Mp4Box? mp4Child(Uint8List data, Mp4Box parent, String type) {
  for (final Mp4Box box in mp4Boxes(data, parent.body, parent.end)) {
    if (box.type == type) {
      return box;
    }
  }
  return null;
}

/// 表类盒子的行数据与条目数（版本 / 标志之后是条目数）。
({Uint8List rows, int count}) mp4Table(Uint8List data, Mp4Box box, int skip, int width) {
  if (box.end - box.body < skip + 4) {
    throw const Mp4StructureError();
  }
  final int count = u32(data, box.body + skip);
  final Uint8List rows = Uint8List.sublistView(data, box.body + skip + 4, box.end);
  if (count < 0 || (width > 0 && count > rows.length ~/ width)) {
    throw const Mp4StructureError();
  }
  return (rows: rows, count: count);
}

/// 取指定的子盒子；没有就是结构不认识（加密声明缺了谁都没法解）。
Mp4Box mp4Require(Uint8List data, Mp4Box parent, String type) =>
    mp4Child(data, parent, type) ?? (throw const Mp4StructureError());
