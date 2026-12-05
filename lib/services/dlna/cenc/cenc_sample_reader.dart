import 'dart:typed_data';

import 'cenc_layout.dart';
import 'mp4_boxes.dart';

/// 样本表遍历器：把 stsz / stsc / stco(co64) / senc 展开成逐样本记录。
class CencSampleReader {
  CencSampleReader(this.moov, Mp4Box stbl, this.ivSize)
      : sizes = mp4Require(moov, stbl, 'stsz'),
        runs = mp4Table(moov, mp4Require(moov, stbl, 'stsc'), 4, 12),
        senc = mp4Require(moov, stbl, 'senc'),
        offsetsBox = mp4Child(moov, stbl, 'co64') ??
            mp4Child(moov, stbl, 'stco') ??
            (throw const Mp4StructureError()) {
    offsets = mp4Table(moov, offsetsBox, 4, offsetsBox.type == 'co64' ? 8 : 4);
  }

  final Uint8List moov;
  final int ivSize;
  final Mp4Box sizes;
  final ({Uint8List rows, int count}) runs;
  final Mp4Box senc;
  final Mp4Box offsetsBox;
  late final ({Uint8List rows, int count}) offsets;

  /// `senc` 行数据与读取游标。
  late Uint8List _aux;
  int _cursor = 0;
  late bool _subsamples;
  late int _uniform;
  late ({Uint8List rows, int count}) _sizeTable;

  List<CencSample> read() {
    if (sizes.end - sizes.body < 12 || senc.end - senc.body < 8) {
      throw const Mp4StructureError();
    }
    _subsamples = moov[senc.body + 3] & 2 != 0;
    _uniform = u32(moov, sizes.body + 4);
    _sizeTable = mp4Table(moov, sizes, 8, 0);
    final int count = _sizeTable.count;
    if (_uniform == 0 && count > _sizeTable.rows.length ~/ 4) {
      throw const Mp4StructureError();
    }
    final ({Uint8List rows, int count}) auxiliary = mp4Table(moov, senc, 4, 0);
    if (auxiliary.count != count) {
      throw const Mp4StructureError();
    }
    _aux = auxiliary.rows;
    final List<CencSample> samples = <CencSample>[];
    int run = 0;
    for (int chunk = 0; chunk < offsets.count && samples.length < count; chunk++) {
      if (runs.count == 0) {
        throw const Mp4StructureError();
      }
      while (run + 1 < runs.count && u32(runs.rows, (run + 1) * 12) <= chunk + 1) {
        run++;
      }
      int offset = _offset(chunk);
      final int perChunk = u32(runs.rows, run * 12 + 4);
      for (int i = 0; i < perChunk && samples.length < count; i++) {
        final CencSample sample = _next(samples.length, offset);
        samples.add(sample);
        offset += sample.size;
      }
    }
    if (samples.length != count) {
      throw const Mp4StructureError();
    }
    return samples;
  }

  int _offset(int chunk) => offsetsBox.type == 'co64'
      ? u64(offsets.rows, chunk * 8)
      : u32(offsets.rows, chunk * 4);

  CencSample _next(int index, int offset) {
    final int size = _uniform != 0 ? _uniform : u32(_sizeTable.rows, index * 4);
    final Uint8List iv = _take(ivSize);
    final Uint8List counter = Uint8List(16);
    counter.setRange(0, ivSize, iv);
    final CencSample sample = CencSample(offset, size, counter);
    sample.spans = _subsamples ? _spans() : <int>[0, size];
    // 子样本长度之和不能超过样本本身：对不上的索引说明文件结构已经变了，
    // 照着解会把下一段明文 / 别的样本也一起异或，宁可明确拒绝。
    if (sample.spans.fold<int>(0, (int sum, int span) => sum + span) > size) {
      throw const Mp4StructureError('视频加密索引不一致');
    }
    return sample;
  }

  List<int> _spans() {
    final Uint8List count = _take(2);
    final int n = u16(count, 0);
    final Uint8List rows = _take(n * 6);
    final List<int> spans = <int>[];
    for (int i = 0; i < n; i++) {
      spans
        ..add(u16(rows, i * 6))
        ..add(u32(rows, i * 6 + 2));
    }
    return spans;
  }

  Uint8List _take(int bytes) {
    if (_cursor + bytes > _aux.length) {
      throw const Mp4StructureError();
    }
    final Uint8List view = Uint8List.sublistView(_aux, _cursor, _cursor + bytes);
    _cursor += bytes;
    return view;
  }
}
