import 'dart:typed_data';

import 'package:apexduanju/services/dlna/cenc/aes_ctr.dart';

/// 测试用：手工构造一份 CENC 加密的 MP4（与 guoapp 的 Go 测试同构）。
///
/// [spans] 为 null 表示整帧加密，否则每个样本给一组子样本区间。
/// 返回（加密文件, 解密后应有的媒体区明文, mdat 负载起始偏移）。
({Uint8List file, Uint8List plain, int media}) cencTestFile(
  List<int> key,
  List<List<int>>? spans, {
  List<int> chunkOffsets = const <int>[0, 0],

  /// 追加在 moov 直接子级的多余盒子（例如 pssh）。
  List<int> moovTail = const <int>[],
}) {
  const List<int> sizes = <int>[40, 33, 50];
  const List<int> gap = <int>[1, 2, 3, 4, 5, 6, 7, 8];
  final List<int> auxiliary = <int>[...words(<int>[spans == null ? 0 : 2, 3])];
  final List<int> encryptedAll = <int>[];
  final List<int> plainAll = <int>[];
  for (int index = 0; index < sizes.length; index++) {
    final int size = sizes[index];
    final Uint8List sample = Uint8List(size);
    for (int i = 0; i < size; i++) {
      sample[i] = (index * 61 + i * 7 + 1) & 0xff;
    }
    final List<int> vector = <int>[index + 1, 2, 3, 4, 5, 6, 7, 0xff];
    auxiliary.addAll(vector);
    List<int> layout = <int>[0, size];
    if (spans != null) {
      layout = spans[index];
      auxiliary.addAll(u16(layout.length ~/ 2));
      for (int i = 0; i < layout.length; i += 2) {
        auxiliary
          ..addAll(u16(layout[i]))
          ..addAll(words(<int>[layout[i + 1]]));
      }
    }
    final Uint8List encrypted = Uint8List.fromList(sample);
    final Uint8List counter = Uint8List(16)..setRange(0, 8, vector);
    final AesCtr ctr = AesCtr(Aes128(key));
    int position = 0, protectedSoFar = 0;
    for (int i = 0; i < layout.length; i += 2) {
      position += layout[i];
      final int length = layout[i + 1];
      ctr.xor(encrypted,
          iv: counter,
          start: position, end: position + length, keystreamOffset: protectedSoFar);
      position += length;
      protectedSoFar += length;
    }
    plainAll.addAll(sample);
    encryptedAll.addAll(encrypted);
  }

  final List<int> sinf = box('sinf', <int>[
    ...box('frma', 'avc1'.codeUnits),
    ...box('schm', <int>[...words(<int>[0]), ...'cenc'.codeUnits, ...words(<int>[0x10000])]),
    ...box('schi', box('tenc', <int>[0, 0, 0, 0, 0, 0, 1, 8, ...List<int>.filled(16, 0)])),
  ]);
  final List<int> stbl = box('stbl', <int>[
    ...box('stsd', <int>[...words(<int>[0, 1]), ...box('encv', <int>[...List<int>.filled(78, 0), ...sinf])]),
    ...box('stsz', <int>[...words(<int>[0, 0, 3]), ...words(sizes)]),
    ...box('stsc', words(<int>[0, 2, 1, 2, 1, 2, 1, 1])),
    ...box('stco', words(<int>[0, chunkOffsets.length, ...chunkOffsets])),
    ...box('senc', auxiliary),
  ]);
  final List<int> head = <int>[
    ...box('ftyp', 'isom'.codeUnits),
    ...box('moov', <int>[...box('trak', box('mdia', box('minf', stbl))), ...moovTail]),
  ];
  final int media = head.length + 8;
  final int first = sizes[0] + sizes[1];
  return (
    file: Uint8List.fromList(<int>[
      ...head,
      ...box('mdat', <int>[...encryptedAll.sublist(0, first), ...gap, ...encryptedAll.sublist(first)]),
    ]),
    plain: Uint8List.fromList(<int>[...plainAll.sublist(0, first), ...gap, ...plainAll.sublist(first)]),
    media: media,
  );
}

List<int> box(String type, List<int> body) => <int>[
      ...u32(8 + body.length),
      ...type.codeUnits,
      ...body,
    ];

List<int> u32(int value) {
  final Uint8List out = Uint8List(4);
  ByteData.view(out.buffer).setUint32(0, value);
  return out;
}

List<int> u16(int value) {
  final Uint8List out = Uint8List(2);
  ByteData.view(out.buffer).setUint16(0, value);
  return out;
}

List<int> words(List<int> values) => <int>[for (final int v in values) ...u32(v)];
