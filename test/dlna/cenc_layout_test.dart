import 'dart:convert';
import 'dart:typed_data';

import 'package:apexduanju/services/dlna/cenc/cenc_layout.dart';
import 'package:apexduanju/services/dlna/cenc/mp4_boxes.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cenc_test_support.dart';

const Set<String> _containers = <String>{'moov', 'trak', 'mdia', 'minf', 'stbl'};

void main() {
  const List<int> key = <int>[0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66];

  group('CencLayout', () {
    for (final (String name, List<List<int>>? spans) in <(String, List<List<int>>?)>[
      ('整帧加密', null),
      ('分段加密', <List<int>>[
        <int>[5, 35],
        <int>[3, 10, 4, 16],
        <int>[0, 50],
      ]),
    ]) {
      test('$name：任意粒度分段解密后与明文一致，且文件头不再带加密标记', () {
        final int mediaOffset = cencTestFile(key, spans).media;
        final (:Uint8List file, :Uint8List plain, :int media) = cencTestFile(
          key,
          spans,
          chunkOffsets: <int>[mediaOffset, mediaOffset + 73 + 8],
        );
        final List<Mp4Box> top = mp4Boxes(file, 0, file.length);
        final Mp4Box moovBox = top.firstWhere((Mp4Box b) => b.type == 'moov');
        final Uint8List moov = Uint8List.fromList(file.sublist(moovBox.start, moovBox.end));
        final CencLayout layout = CencLayout.parse(moov, moovBox.start, file.length, key);

        for (final int step in <int>[1, 7, 16, 33, file.length]) {
          final Uint8List output = Uint8List.fromList(file);
          for (int offset = 0; offset < output.length; offset += step) {
            final int end = (offset + step).clamp(0, output.length);
            layout.apply(offset, Uint8List.sublistView(output, offset, end));
          }
          expect(output.sublist(media), orderedEquals(plain), reason: 'step=$step');
          expect(output.length, file.length);
          final String header = String.fromCharCodes(output.take(media));
          expect(header, contains('avc1'));
          expect(header, isNot(contains('encv')));
          expect(header, isNot(contains('sinf')));
          expect(header, isNot(contains('senc')));
        }
      });
    }

    test('moov 直接子级的 pssh 也被改成 free', () {
      final int mediaOffset = cencTestFile(key, null).media;
      // 夹具本身会带上 pssh 后再算偏移，所以两次调用的 moovTail 必须一致。
      List<int> tail() => <int>[...box('pssh', <int>[0, 0, 0, 32])];
      final int withTail = cencTestFile(key, null, moovTail: tail()).media;
      final Uint8List file = cencTestFile(
        key,
        null,
        chunkOffsets: <int>[withTail, withTail + 73 + 8],
        moovTail: tail(),
      ).file;
      final Mp4Box moovBox =
          mp4Boxes(file, 0, file.length).firstWhere((Mp4Box b) => b.type == 'moov');
      final CencLayout layout = CencLayout.parse(
        Uint8List.fromList(file.sublist(moovBox.start, moovBox.end)),
        moovBox.start,
        file.length,
        key,
      );
      final Uint8List output = Uint8List.fromList(file);
      layout.apply(0, output);
      final String header = latin1.decode(output.sublist(0, withTail));
      expect(header, isNot(contains('pssh')));
      expect(mediaOffset, lessThan(withTail));
    });

    test('子样本长度之和超过样本本身：拒绝而不是解出坏数据', () {
      // 先按合法的子样本构造（第 0 帧 40 字节 = 5 明文 + 35 密文），再把
      // 索引里那个 35 改成 40：声明的内容比样本本身还长。
      final Uint8List file = cencTestFile(
        key,
        <List<int>>[
          <int>[5, 35],
          <int>[0, 33],
          <int>[0, 50],
        ],
      ).file;
      Mp4Box? find(List<Mp4Box> boxes, String type) {
        for (final Mp4Box box in boxes) {
          if (box.type == type) {
            return box;
          }
          // 只往容器盒里找：叶子盒的内容不是盒子列表。
          if (!_containers.contains(box.type)) {
            continue;
          }
          final Mp4Box? inner = find(mp4Boxes(file, box.body, box.end), type);
          if (inner != null) {
            return inner;
          }
        }
        return null;
      }

      final Mp4Box senc = find(mp4Boxes(file, 0, file.length), 'senc')!;
      // senc：版本/标志 4 + 条目数 4；每条：IV 8 + 子样本个数 2 + (明文 2 + 密文 4)。
      final int protectedLength = senc.body + 4 + 4 + 8 + 2 + 2;
      expect(ByteData.view(file.buffer, file.offsetInBytes).getUint32(protectedLength), 35);
      ByteData.view(file.buffer, file.offsetInBytes).setUint32(protectedLength, 40);

      final Mp4Box moovBox =
          mp4Boxes(file, 0, file.length).firstWhere((Mp4Box b) => b.type == 'moov');
      expect(
        () => CencLayout.parse(
          Uint8List.fromList(file.sublist(moovBox.start, moovBox.end)),
          moovBox.start,
          file.length,
          key,
        ),
        throwsA(isA<Mp4StructureError>()),
      );
    });

    test('密钥长度不对时给出明确错误', () {
      final Uint8List file = cencTestFile(key, null).file;
      final Mp4Box moovBox = mp4Boxes(file, 0, file.length).firstWhere((Mp4Box b) => b.type == 'moov');
      expect(
        () => CencLayout.parse(Uint8List.fromList(file.sublist(moovBox.start, moovBox.end)), moovBox.start, file.length, <int>[1, 2, 3]),
        throwsA(isA<Mp4StructureError>()),
      );
    });
  });
}
