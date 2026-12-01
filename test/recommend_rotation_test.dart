import 'package:flutter_test/flutter_test.dart';

import 'package:apexduanju/data/recommend_rotation.dart';

void main() {
  group('推荐轮转', () {
    test('同一 seed 反复调用得到同一顺序', () {
      final List<String> pool = <String>['a', 'b', 'c', 'd', 'e'];

      expect(rotateFrom(pool, 's1'), rotateFrom(pool, 's1'));
    });

    test('轮转不丢条目也不重复，只是换了起点', () {
      final List<String> pool = <String>['a', 'b', 'c', 'd', 'e'];

      final List<String> rotated = rotateFrom(pool, 's1');

      expect(rotated, hasLength(pool.length));
      expect(rotated.toSet(), pool.toSet());
      expect(rotated, isNot(equals(pool)));
    });

    test('不同 seed 的起点通常不同', () {
      final List<String> pool = <String>[
        for (int i = 0; i < 30; i++) 'item-$i',
      ];

      expect(rotateFrom(pool, 's1'), isNot(equals(rotateFrom(pool, 's2'))));
    });

    test('空池返回空列表，不抛错', () {
      expect(rotateFrom(<String>[], 's1'), isEmpty);
    });

    test('稳定哈希跨调用一致，且非负', () {
      expect(stableHash('s1'), stableHash('s1'));
      expect(stableHash('s1'), isNonNegative);
      expect(stableHash(''), isNonNegative);
      expect(stableHash('短剧-123'), isNonNegative);
    });
  });

  group('看剧流续播', () {
    const List<String> pool = <String>['a', 'b', 'c', 'd'];

    test('有记忆点时从它的下一部开始', () {
      expect(
        resumeFrom(pool, lastIndex: 1, fallbackSeed: 'x'),
        <String>['c', 'd', 'a', 'b'],
      );
    });

    test('记忆点在最后一条时整页从头开始（循环）', () {
      expect(
        resumeFrom(pool, lastIndex: 3, fallbackSeed: 'x'),
        <String>['a', 'b', 'c', 'd'],
      );
    });

    test('没有记忆点时按种子轮转，而不是保持原顺序', () {
      final List<String> ordered = resumeFrom(
        <String>['a', 'b', 'c', 'd', 'e', 'f'],
        lastIndex: -1,
        fallbackSeed: 'feed-2026-12-1',
      );

      expect(ordered.toSet(), <String>{'a', 'b', 'c', 'd', 'e', 'f'});
      expect(ordered, isNot(equals(<String>['a', 'b', 'c', 'd', 'e', 'f'])));
    });

    test('记忆点越界时退回按种子轮转', () {
      expect(
        resumeFrom(pool, lastIndex: 9, fallbackSeed: 'x'),
        rotateFrom(pool, 'x'),
      );
    });

    test('不足两条时原样返回', () {
      expect(
        resumeFrom(<String>['a'], lastIndex: 0, fallbackSeed: 'x'),
        <String>['a'],
      );
      expect(resumeFrom(<String>[], lastIndex: 0, fallbackSeed: 'x'), isEmpty);
    });
  });
}
