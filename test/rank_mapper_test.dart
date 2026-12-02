import 'package:flutter_test/flutter_test.dart';
import 'package:openhongguo/openhongguo.dart';

import 'package:apexduanju/data/rank_mapper.dart';

const _contents = <RankContent>[
  RankContent(
    id: 'all',
    name: '全部',
    boards: <RankBoard>[
      RankBoard(id: 'all_rec', name: '推荐榜', selected: true),
      RankBoard(id: 'all_hot', name: '热播榜'),
    ],
  ),
  RankContent(
    id: 'human',
    name: '真人剧',
    selected: true,
    boards: <RankBoard>[
      RankBoard(id: 'human_rec', name: '推荐榜'),
      RankBoard(id: 'human_hot', name: '热播榜', selected: true),
    ],
  ),
];

void main() {
  test('映射保留一级分类及同名榜单的不同ID', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        contents: _contents,
        content: 'human',
        board: 'human_hot',
      ),
    );
    expect(page.contentId, 'human');
    expect(page.boardId, 'human_hot');
    expect(page.tabs.map((tab) => tab.contentLabel), [
      '全部',
      '全部',
      '真人剧',
      '真人剧',
    ]);
    expect(page.tabs.where((tab) => tab.selected).map((tab) => tab.boardId), [
      'human_hot',
    ]);
    expect(
      page.tabs
          .where((tab) => tab.contentSelected)
          .map((tab) => tab.contentId)
          .toSet(),
      {'human'},
    );
  });

  test('响应实际ID优先于过时的selected标记', () {
    final page = rankPageFromRanking(
      const ShortRanking(contents: _contents, content: 'all', board: 'all_hot'),
    );
    expect(page.tabs.where((tab) => tab.selected).map((tab) => tab.boardId), [
      'all_hot',
    ]);
    expect(
      page.tabs
          .where((tab) => tab.contentSelected)
          .map((tab) => tab.contentId)
          .toSet(),
      {'all'},
    );
  });

  test('没有响应ID时从两级selected推导且不能选中同分类所有榜单', () {
    final page = rankPageFromRanking(const ShortRanking(contents: _contents));
    expect(page.tabs.where((tab) => tab.selected).map((tab) => tab.boardId), [
      'human_hot',
    ]);
  });

  test('演员条目保留头像人气作品信息而不伪造Drama', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        items: <RankItem>[
          RankItem(
            actorId: 'actor-1',
            actor: '演员甲',
            position: 1,
            avatarUrl: 'https://example.invalid/avatar.jpg',
            score: '123万人气',
            intro: '作品：《短剧》',
            details: <String>['67部作品'],
          ),
        ],
      ),
    );
    final entry = page.entries.single;
    expect(entry.isActor, isTrue);
    expect(entry.drama, isNull);
    expect(entry.actorId, 'actor-1');
    expect(entry.actor, '演员甲');
    expect(entry.avatarUrl, 'https://example.invalid/avatar.jpg');
    expect(entry.score, '123万人气');
    expect(entry.intro, '作品：《短剧》');
    expect(entry.details, ['67部作品']);
  });

  test('缺actorId的演员行仍不能当成短剧', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        items: <RankItem>[RankItem(actor: '演员乙', position: 1)],
      ),
    );
    expect(page.entries.single.isActor, isTrue);
    expect(page.entries.single.drama, isNull);
  });

  test('没有二级榜单的演员分类仍保留可达入口', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        content: 'actor',
        contents: <RankContent>[RankContent(id: 'actor', name: '演员')],
      ),
    );
    expect(page.tabs.single.contentLabel, '演员');
    expect(page.tabs.single.contentId, 'actor');
    expect(page.tabs.single.boardId, isEmpty);
    expect(page.tabs.single.contentSelected, isTrue);
  });

  test('正常短剧使用页面名次并保留Drama映射', () {
    final page = rankPageFromRanking(
      const ShortRanking(
        items: <RankItem>[
          RankItem(
            seriesId: 'drama-1',
            title: '短剧甲',
            rank: 99,
            position: 1,
            actor: '演员甲',
          ),
          RankItem(seriesId: 'drama-2', title: '短剧乙', rank: 2),
          RankItem(seriesId: 'drama-3', title: '短剧丙'),
        ],
      ),
    );
    expect(page.entries.map((entry) => entry.rank), [1, 2, 3]);
    expect(page.entries.first.isActor, isFalse);
    expect(page.entries.first.drama?.id, 'drama-1');
    expect(page.entries.first.drama?.title, '短剧甲');
  });
}
