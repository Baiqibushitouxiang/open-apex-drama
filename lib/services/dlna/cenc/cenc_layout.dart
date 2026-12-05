import 'dart:typed_data';

import 'aes_ctr.dart';
import 'cenc_sample_reader.dart';
import 'mp4_boxes.dart';

/// 一个加密样本（一帧）在文件中的位置与解密参数。
class CencSample {
  CencSample(this.offset, this.size, this.iv) : spans = <int>[0, size];

  final int offset;
  final int size;

  /// 16 字节初始计数器：8 字节 IV 的方案后 8 字节补零。
  final Uint8List iv;

  /// 子样本区间（明文字节数、密文字节数）交替；整帧加密时只有一组。
  List<int> spans;
}

/// 一份 CENC（cenc-aes-ctr）MP4 的解密布局。
///
/// 由 `moov` 解析而来，[moov] 是改写后的副本：加密声明被就地换成等长的
/// `free` / 原始编码标签，文件总长度与所有偏移都不变，电视按普通 MP4 读。
class CencLayout {
  CencLayout._(this._ctr, this.start, this.moov, this.total, this.samples);

  /// 解析 [moov]（含 8 字节盒子头）；[start] 是它在文件中的偏移，
  /// [total] 是文件总长度，[key] 是 16 字节内容密钥。
  factory CencLayout.parse(Uint8List moov, int start, int total, List<int> key) {
    if (key.length != 16) {
      throw const Mp4StructureError('视频解密密钥无效');
    }
    final List<Mp4Box> top = mp4Boxes(moov, 0, moov.length);
    if (top.length != 1 || top.first.type != 'moov') {
      throw const Mp4StructureError();
    }
    final List<CencSample> samples = <CencSample>[];
    for (final Mp4Box track in mp4Boxes(moov, top.first.body, top.first.end)) {
      if (track.type == 'trak') {
        samples.addAll(_trackSamples(moov, track));
      }
    }
    samples.sort((CencSample a, CencSample b) => a.offset.compareTo(b.offset));
    return CencLayout._(
      AesCtr(Aes128(key)),
      start,
      moov,
      total,
      samples,
    );
  }

  final AesCtr _ctr;

  /// `moov` 在文件中的起始偏移与改写后的内容。
  final int start;
  final Uint8List moov;
  final int total;
  final List<CencSample> samples;

  /// 就地解密落在文件偏移 [offset] 处的 [data]：与 `moov` 重叠的部分换成
  /// 改写后的内容，与样本重叠的部分按 CTR 解密。长度不变。
  void apply(int offset, Uint8List data) {
    final int end = offset + data.length;
    final int moovEnd = start + moov.length;
    final int low = offset < start ? start : offset;
    final int high = end < moovEnd ? end : moovEnd;
    if (low < high) {
      data.setRange(low - offset, high - offset, moov, low - start);
    }
    for (int i = _firstSample(offset); i < samples.length && samples[i].offset < end; i++) {
      _applySample(samples[i], offset, end, data);
    }
  }

  int _firstSample(int offset) {
    int low = 0, high = samples.length;
    while (low < high) {
      final int mid = (low + high) >> 1;
      if (samples[mid].offset + samples[mid].size > offset) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low;
  }

  void _applySample(CencSample sample, int offset, int end, Uint8List data) {
    int position = sample.offset;
    int protectedBytes = 0;
    final List<int> spans = sample.spans;
    for (int i = 0; i + 1 < spans.length; i += 2) {
      position += spans[i];
      final int length = spans[i + 1];
      final int low = position > offset ? position : offset;
      final int high = position + length < end ? position + length : end;
      if (low < high) {
        _ctr.xor(
          data,
          iv: sample.iv,
          start: low - offset,
          end: high - offset,
          keystreamOffset: protectedBytes + low - position,
        );
      }
      position += length;
      protectedBytes += length;
    }
  }

  /// 解析一条轨道的样本表；未加密的轨道返回空列表。
  static List<CencSample> _trackSamples(Uint8List moov, Mp4Box track) {
    Mp4Box? cursor = track;
    for (final String type in <String>['mdia', 'minf', 'stbl']) {
      cursor = mp4Child(moov, cursor!, type);
      if (cursor == null) {
        throw const Mp4StructureError();
      }
    }
    final Mp4Box table = cursor!;
    final Mp4Box? stsd = mp4Child(moov, table, 'stsd');
    if (stsd == null || stsd.end - stsd.body < 8) {
      throw const Mp4StructureError();
    }
    final List<Mp4Box> entries = mp4Boxes(moov, stsd.body + 8, stsd.end);
    if (entries.isEmpty) {
      throw const Mp4StructureError();
    }
    final Mp4Box entry = entries.first;
    final int? fixed = switch (entry.type) {
      'encv' => 78,
      'enca' => 28,
      _ => null,
    };
    if (fixed == null) {
      return const <CencSample>[];
    }
    if (entries.length != 1 || entry.end - entry.body < fixed) {
      throw const Mp4StructureError();
    }
    final (Uint8List original, int ivSize) = _protection(moov, entry, entry.body + fixed);
    final List<CencSample> samples = CencSampleReader(moov, table, ivSize).read();
    _stripEncryption(moov, entry, entry.body + fixed, table, original);
    return samples;
  }

  /// 读取 `sinf`：校验方案是 cenc，返回 `frma` 的原始编码与 `tenc` 的 IV 长度。
  static (Uint8List, int) _protection(Uint8List moov, Mp4Box entry, int from) {
    final Mp4Box scope = Mp4Box('', from - 8, from, entry.end);
    final Mp4Box? sinf = mp4Child(moov, scope, 'sinf');
    if (sinf == null) {
      throw const Mp4StructureError();
    }
    final Mp4Box? frma = mp4Child(moov, sinf, 'frma');
    final Mp4Box? schm = mp4Child(moov, sinf, 'schm');
    final Mp4Box? schi = mp4Child(moov, sinf, 'schi');
    if (frma == null || schm == null || schi == null ||
        frma.end - frma.body < 4 || schm.end - schm.body < 8) {
      throw const Mp4StructureError();
    }
    final String scheme = fourcc(moov, schm.body + 4);
    if (scheme != 'cenc') {
      throw Mp4StructureError('视频用了暂不支持的加密方式 $scheme');
    }
    final Mp4Box? tenc = mp4Child(moov, schi, 'tenc');
    if (tenc == null || tenc.end - tenc.body < 24) {
      throw const Mp4StructureError();
    }
    final int ivSize = moov[tenc.body + 7];
    if (ivSize != 8 && ivSize != 16) {
      throw const Mp4StructureError();
    }
    return (Uint8List.sublistView(moov, frma.body, frma.body + 4), ivSize);
  }

  /// 脱敏：原始编码标签写回，加密声明全部改成等长的 free。
  static void _stripEncryption(
    Uint8List moov,
    Mp4Box entry,
    int from,
    Mp4Box table,
    Uint8List original,
  ) {
    moov.setRange(entry.start + 4, entry.start + 8, original);
    for (final Mp4Box box in mp4Boxes(moov, table.body, table.end)) {
      if (box.type == 'senc' || box.type == 'saiz' || box.type == 'saio') {
        blankType(moov, box.start + 4);
      }
    }
    // pssh（系统 DRM 的头信息）按规范是 moov 的直接子盒，不在样本条目里。
    // 盒体起点取解析结果而不是写死的 8：largesize 盒头是 16 字节。
    final Mp4Box top = mp4Boxes(moov, 0, moov.length).first;
    for (final Mp4Box box in mp4Boxes(moov, top.body, top.end)) {
      if (box.type == 'pssh') {
        blankType(moov, box.start + 4);
      }
    }
    for (final Mp4Box box in mp4Boxes(moov, from, entry.end)) {
      if (box.type == 'sinf') {
        blankType(moov, box.start + 4);
      }
    }
  }
}
