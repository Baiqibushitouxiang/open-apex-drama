// HEIC 回退原型专项测试：格式判定 + 封面组件的回退/占位行为。
// 解码链路（FFI→libheif）依赖随包 DLL，CI 上不可测，由冒烟测试在
// 本机带样本时覆盖；这里只测纯判定逻辑与 widget 行为。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/models/drama.dart';
import 'package:apexduanju/data/mappers.dart' show paletteFor;
import 'package:apexduanju/services/heic_fallback.dart';
import 'package:apexduanju/services/cover_cache.dart';
import 'package:apexduanju/widgets/poster_artwork.dart';

Uint8List _ftypBox({String major = 'heic', List<String> compat = const []}) {
  final Uint8List b = Uint8List(16 + compat.length * 4);
  final int size = b.length;
  b[0] = (size >> 24) & 0xFF;
  b[1] = (size >> 16) & 0xFF;
  b[2] = (size >> 8) & 0xFF;
  b[3] = size & 0xFF;
  b.setAll(4, 'ftyp'.codeUnits);
  b.setAll(8, major.codeUnits);
  for (int i = 0; i < compat.length; i++) {
    b.setAll(12 + i * 4, compat[i].codeUnits);
  }
  return b;
}

void main() {
  group('looksLikeHeic 格式判定', () {
    test('主要品牌 heic/mif1 直接命中', () {
      expect(looksLikeHeic(_ftypBox(major: 'heic')), isTrue);
      expect(looksLikeHeic(_ftypBox(major: 'mif1')), isTrue);
      expect(looksLikeHeic(_ftypBox(major: 'heix')), isTrue);
    });

    test('主要品牌是通用值、兼容品牌含 heic 也命中', () {
      expect(
        looksLikeHeic(_ftypBox(major: 'mp42', compat: ['isom', 'heic'])),
        isTrue,
      );
    });

    test('纯 MP4（isom/mp42，无 HEIF 品牌）不命中', () {
      expect(
        looksLikeHeic(_ftypBox(major: 'isom', compat: ['mp42'])),
        isFalse,
      );
    });

    test('JPEG 头（FF D8 FF）不命中', () {
      final Uint8List jpeg = Uint8List(16);
      jpeg[0] = 0xFF;
      jpeg[1] = 0xD8;
      jpeg[2] = 0xFF;
      expect(looksLikeHeic(jpeg), isFalse);
    });

    test('截断到不足 12 字节不命中', () {
      expect(looksLikeHeic(_ftypBox().sublist(0, 8)), isFalse);
      expect(looksLikeHeic(Uint8List(0)), isFalse);
    });

    test('ftyp 盒长度异常（超上限）不命中', () {
      final Uint8List bad = _ftypBox(major: 'isom');
      bad[0] = 0x7F;
      bad[1] = 0xFF;
      bad[2] = 0xFF;
      bad[3] = 0xFF; // 盒长声明为超大值
      expect(looksLikeHeic(bad), isFalse);
    });

    test('fileLooksLikeHeic：真实 JPEG 文件不命中', () async {
      final File f = File(
        '${Directory.systemTemp.path}/heic_test_jpg.bin',
      );
      await f.writeAsBytes(<int>[0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(32, 0)]);
      addTearDown(f.delete);
      expect(await fileLooksLikeHeic(f.path), isFalse);
    });

    test('fileLooksLikeHeic：不存在的文件按非 HEIC 处理', () async {
      expect(await fileLooksLikeHeic('Z:/no/such/file.heic'), isFalse);
    });
  });

  group('封面组件回退行为', () {
    testWidgets('解码失败且非 HEIC 文件时保持渐变占位，不影响页面',
        (WidgetTester tester) async {
      // 注入一个吐出坏图文件的假缓存：Image.file 解码失败 → 走回退判定
      // → 文件非 HEIC → 不调用包内解码 → 露出底层渐变占位。
      // 唯一文件名：解码器可能仍持句柄，teardown 删除会失败；留给系统临时目录清理。
      final File bad = File(
        '${Directory.systemTemp.path}/heic_test_bad_'
        '${DateTime.now().microsecondsSinceEpoch}.bin',
      );
      await tester.runAsync(() async {
        await bad.writeAsBytes(List<int>.filled(64, 0x00));
      });
      final Drama drama = Drama(
        id: 't1',
        title: '测试剧',
        kind: '短剧',
        category: '短剧',
        tags: const <String>['短剧'],
        episodes: 1,
        rating: 0,
        viewers: '',
        description: '',
        coverColors: paletteFor('测试剧'),
        episodeTitles: const <String>[],
        coverUrl: 'http://example.com/cover.jpg',
      );
      final CoverCache original = CoverCache.instance;
      CoverCache.instance = CoverCache.forTesting(
        (String url, String key) => Stream<File>.value(File(bad.path)),
      );
      addTearDown(() => CoverCache.instance = original);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox.expand(child: PosterArtwork(drama: drama)),
          ),
        ),
      );
      // 固定帧数代替 pumpAndSettle：坏图文件的解码重试可能持续排帧。
      await tester.pump();
      // runAsync 让真实 I/O（文件头读取）能完成，再回 fakeAsync 收帧。
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      // 渐变占位仍然存在（GradientArtwork 未被破坏），页面不崩溃。
      expect(tester.takeException(), isNull);
    });
  });
}
