import 'dart:typed_data';

import 'package:apexduanju/services/dlna/cenc/aes_ctr.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Aes128', () {
    test('FIPS-197 附录 C.1 分组向量', () {
      final Uint8List out = Uint8List(16);
      Aes128(<int>[
        0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, //
        0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
      ]).encryptBlock(<int>[
        0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, //
        0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff,
      ], 0, out);
      expect(
        out,
        orderedEquals(<int>[
          0x69, 0xc4, 0xe0, 0xd8, 0x6a, 0x7b, 0x04, 0x30, //
          0xd8, 0xcd, 0xb7, 0x80, 0x70, 0xb4, 0xc5, 0x5a,
        ]),
      );
    });
  });

  group('AesCtr', () {
    final List<int> key = <int>[
      0x2b, 0x7e, 0x15, 0x16, 0x28, 0xae, 0xd2, 0xa6, //
      0xab, 0xf7, 0x15, 0x88, 0x09, 0xcf, 0x4f, 0x3c,
    ];
    final List<int> iv = <int>[
      0xf0, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, //
      0xf8, 0xf9, 0xfa, 0xfb, 0xfc, 0xfd, 0xfe, 0xff,
    ];
    // 明文全零时输出即密钥流：等于标准向量里「密文 XOR 明文」。
    final List<int> expected = <int>[
      0xec, 0x8c, 0xdf, 0x73, 0x98, 0x60, 0x7c, 0xb0, //
      0xf2, 0xd2, 0x16, 0x75, 0xea, 0x9e, 0xa1, 0xe4, //
      0x36, 0x2b, 0x7c, 0x3c, 0x67, 0x73, 0x51, 0x63, //
      0x18, 0xa0, 0x77, 0xd7, 0xfc, 0x50, 0x73, 0xae, //
      0x6a, 0x2c, 0xc3, 0x78, 0x78, 0x89, 0x37, 0x4f, //
      0xbe, 0xb4, 0xc8, 0x1b, 0x17, 0xba, 0x6c, 0x44, //
      0xe8, 0x9c, 0x39, 0x9f, 0xf0, 0xf1, 0x98, 0xc6, //
      0xd4, 0x0a, 0x31, 0xdb, 0x15, 0x6c, 0xab, 0xfe, //
    ];

    test('NIST SP 800-38A F.5.1 CTR-AES128 密钥流', () {
      final Uint8List data = Uint8List(64);
      AesCtr(Aes128(key)).xor(data, iv: Uint8List.fromList(iv));
      expect(data, orderedEquals(expected));
    });

    test('任意起点、任意粒度分段与整段结果一致', () {
      final Uint8List counter = Uint8List.fromList(iv);
      final Uint8List whole = Uint8List(300);
      AesCtr(Aes128(key)).xor(whole, iv: counter);
      for (final int step in <int>[1, 7, 16, 33, 64, 300]) {
        final Uint8List pieces = Uint8List(300);
        for (int offset = 0; offset < 300; offset += step) {
          final int end = (offset + step).clamp(0, 300);
          AesCtr(Aes128(key))
              .xor(pieces, iv: counter, start: offset, end: end, keystreamOffset: offset);
        }
        expect(pieces, orderedEquals(whole), reason: 'step=$step');
      }
    });

    test('计数器低 64 位回绕进位到高 64 位', () {
      // 初始计数器低 64 位全 1：跨过第一块之后必须进位到高半部分。
      final Uint8List wrapping = Uint8List.fromList(<int>[...iv.take(8), ...List<int>.filled(8, 0xff)]);
      final Uint8List wrapped = Uint8List(16);
      AesCtr(Aes128(key)).xor(wrapped, iv: wrapping, keystreamOffset: 16);
      final Uint8List carried = Uint8List(16);
      AesCtr(Aes128(key)).xor(carried, iv: Uint8List.fromList(<int>[...iv.take(7), iv[7] + 1, ...List<int>.filled(8, 0)]));
      final Uint8List sameBlock = Uint8List(16);
      AesCtr(Aes128(key)).xor(sameBlock, iv: wrapping);
      expect(wrapped, orderedEquals(carried));
      expect(wrapped, isNot(orderedEquals(sameBlock)));
    });
  });
}
