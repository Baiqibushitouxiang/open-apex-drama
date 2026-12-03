import 'package:openhongguo/openhongguo.dart';

import '../models/catalog.dart';
import '../models/drama.dart';
import 'mappers.dart';

/// SDK 榜单 → App 榜单页。
///
/// 服务端的 `contents` 是「内容 → 榜单」两级目录，旧实现把它压平成一层
/// Tab，于是「全部 / 真人剧」下的同名榜单（推荐榜、热播榜）在顶部各出现
/// 一次；「演员」这类没有二级榜单的内容更是一个 Tab 都不生成，整块榜单
/// 不可达。这里保留两级信息：
///
/// - 每个 (内容, 榜单) 展开成一个 [RankTab]，带上 [RankTab.contentLabel]；
/// - 没有二级榜单的内容仍补一个 Tab（[RankTab.boardId] 为空）；
/// - [RankTab.selected] 要求内容与榜单**同时**命中，一级 Tab 用
///   [RankTab.contentSelected]。
RankPage rankPageFromRanking(ShortRanking ranking) {
  // 服务端回显的 content/board 比 selector 上的 is_selected 更可信。
  final bool echoContent = ranking.content.isNotEmpty;
  final List<RankTab> tabs = <RankTab>[];
  for (final RankContent content in ranking.contents) {
    final bool contentSelected =
        echoContent ? content.id == ranking.content : content.selected;
    final String contentLabel = _labelOf(content.name, fallback: '全部');
    if (content.boards.isEmpty) {
      tabs.add(
        RankTab(
          label: contentLabel,
          contentLabel: contentLabel,
          contentId: content.id,
          contentSelected: contentSelected,
          selected: contentSelected,
        ),
      );
      continue;
    }
    for (final RankBoard board in content.boards) {
      // 显式请求某个榜单时，同一内容下其它榜单的 is_selected 不一定归零，
      // 所以有回显就以回显为准。
      final bool boardSelected = ranking.board.isNotEmpty
          ? board.id == ranking.board
          : board.selected;
      tabs.add(
        RankTab(
          label: _labelOf(board.name, fallback: contentLabel),
          contentLabel: contentLabel,
          contentId: content.id,
          boardId: board.id,
          contentSelected: contentSelected,
          selected: contentSelected && boardSelected,
        ),
      );
    }
  }
  return RankPage(
    tabs: tabs,
    entries: <RankEntry>[
      for (final (int index, RankItem item) in ranking.items.indexed)
        _entryFromItem(item, index),
    ],
    contentId: ranking.content,
    boardId: ranking.board,
  );
}

/// 榜单行 → [RankEntry]。
///
/// 名次用 position（页面名次，从 1 开始）而非 rank（服务端编号）：推广行
/// 前后重复、推荐榜个性化、预约榜可能全 0——v1.1.0 显示 1,1,2,3… 与全 0
/// 的根因。position 异常时回退 rank，再回退行序。
RankEntry _entryFromItem(RankItem item, int index) {
  final int rank = item.position > 0
      ? item.position
      : (item.rank > 0 ? item.rank : index + 1);
  // 演员行的 actorId 可能缺失（老数据只给名字），此时按「无剧集 + 有演员名」
  // 判定；演员行一律不拼假剧，drama 保持 null。
  final bool actorRow =
      item.actorId.isNotEmpty || (item.seriesId.isEmpty && item.actor.isNotEmpty);
  return RankEntry(
    rank: rank,
    drama: actorRow || item.seriesId.isEmpty ? null : _dramaOf(item),
    score: item.score,
    actor: item.actor,
    actorId: item.actorId,
    avatarUrl: item.avatarUrl,
    intro: item.intro,
    details: item.details,
  );
}

Drama? _dramaOf(RankItem item) {
  return dramaFromSummary(
    SeriesSummary(
      id: item.seriesId,
      title: item.title,
      coverUrl: item.coverUrl,
    ),
  );
}

String _labelOf(String value, {required String fallback}) {
  final String trimmed = value.trim();
  return trimmed.isEmpty ? fallback : trimmed;
}
