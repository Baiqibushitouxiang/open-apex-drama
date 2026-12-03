import 'package:flutter/material.dart';

import 'drama.dart';

/// 发现页（首页频道）的一页：条目 + 下一页游标。
///
/// [cursor] 为空表示没有下一页；调用方把它原样回传给仓库即可继续翻页。
@immutable
class DramaPage {
  const DramaPage({
    required this.items,
    this.cursor = '',
    this.hasMore = false,
  });

  final List<Drama> items;
  final String cursor;
  final bool hasMore;
}

/// 榜单页数据：顶部内容/榜单 Tab + 条目列表。
///
/// 服务端的目录是两级的：内容（全部 / 真人剧 / 演员…）下面挂榜单
/// （推荐榜 / 热播榜…），不同内容下会出现同名榜单。这里仍保留平铺的
/// [tabs]，但每项带上 [contentLabel] / [contentSelected]，由 UI 先按内容
/// 过滤再展示榜单，避免顶部出现重复的同名 Tab。
@immutable
class RankTab {
  const RankTab({
    required this.label,
    this.contentLabel = '全部',
    this.contentId = '',
    this.boardId = '',
    this.selected = false,
    this.contentSelected = false,
  });

  /// 榜单名，如「热播榜」。
  final String label;

  /// 所属内容的显示名，如「全部」「真人剧」「演员」。
  final String contentLabel;
  final String contentId;
  final String boardId;

  /// 当前内容与当前榜单**同时**被选中才算当前 Tab；
  /// 不能用「内容选中 or 榜单选中」，否则同一内容下的所有榜单都会被点亮。
  final bool selected;

  /// 所属内容本身是否被选中（一级 Tab 用）。
  final bool contentSelected;
}

@immutable
class RankEntry {
  const RankEntry({
    required this.rank,
    this.drama,
    this.score = '',
    this.actor = '',
    this.actorId = '',
    this.avatarUrl = '',
    this.intro = '',
    this.details = const <String>[],
  });

  final int rank;

  /// 剧集条目；演员行没有对应短剧，保持 null，不要为它拼一部假剧。
  final Drama? drama;

  /// 显示热度，如 "2550万热度"；演员行是人气，如 "700万人气"。
  final String score;
  final String actor;

  /// 演员行的演员标识与头像；演员行的 [actor] 是演员名。
  /// （SDK 另有账号 ID userId，与这里的演员标识不是一回事。）
  final String actorId;
  final String avatarUrl;

  /// 演员行代表作（"《某剧》"）与附注行（"10部作品"）。
  final String intro;
  final List<String> details;

  /// 是不是演员榜行：带演员 ID，或没有剧集但有演员名。
  bool get isActor => actorId.isNotEmpty || (drama == null && actor.isNotEmpty);
}

@immutable
class RankPage {
  const RankPage({
    required this.tabs,
    required this.entries,
    this.contentId = '',
    this.boardId = '',
  });

  final List<RankTab> tabs;
  final List<RankEntry> entries;

  /// 本页对应的内容 / 榜单 ID（服务端回显）；默认榜单为空串。
  final String contentId;
  final String boardId;
}

/// 搜索候选：联想词或热词条目。
@immutable
class SearchCandidate {
  const SearchCandidate({
    required this.text,
    this.seriesId = '',
    this.coverUrl = '',
    this.episodeCount = 0,
    this.score = '',
  });

  final String text;

  /// 热词条目携带剧集信息；纯联想词为空。
  final String seriesId;
  final String coverUrl;
  final int episodeCount;
  final String score;
}

/// 搜索首页（未输入时）：猜你想搜 + 热搜榜。
@immutable
class SearchHome {
  const SearchHome({required this.guesses, required this.hotBoard});

  final List<SearchCandidate> guesses;

  /// 主热搜榜（HotSearch.boards 第一个）。
  final List<SearchCandidate> hotBoard;
}

/// 分类筛选面板：多个筛选项（题材/状态/排序…），每项一组可选值。
@immutable
class FilterGroupData {
  const FilterGroupData({
    required this.key,
    required this.name,
    required this.options,
  });

  final String key;
  final String name;
  final List<(String label, String value)> options;
}
