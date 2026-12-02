import '../models/catalog.dart';

/// 一级内容分类：同一 contentId 下的二级榜单按服务端顺序排列。
class RankContentGroup {
  RankContentGroup({required this.contentId, required this.label});

  final String contentId;
  final String label;
  final List<RankTab> boards = <RankTab>[];

  /// contentSelected 与 selected 都表示服务端实际选中的分类/榜单。
  bool get selected =>
      boards.any((RankTab b) => b.contentSelected || b.selected);
}

/// 服务端返回的 Tab 菜单：按 contentId 归并成一级分类，并解析当前高亮项。
///
/// 服务端一次返回整份菜单（所有分类的所有榜单），所以切分类重新加载时仍能用
/// 上一份菜单撑住 Tab 条。高亮优先级依次为：服务端实际选中的 ID、本次请求的
/// ID、该分类上次看过的榜单、服务端标记的选中项、第一项。
class RankMenu {
  RankMenu._(this.groups);

  factory RankMenu.fromTabs(List<RankTab> tabs) {
    final List<RankContentGroup> groups = <RankContentGroup>[];
    for (final RankTab tab in tabs) {
      final int index = groups.indexWhere(
        (RankContentGroup group) => group.contentId == tab.contentId,
      );
      if (index >= 0) {
        groups[index].boards.add(tab);
      } else {
        groups.add(
          RankContentGroup(
            contentId: tab.contentId,
            label: tab.contentLabel.isEmpty ? '全部' : tab.contentLabel,
          )..boards.add(tab),
        );
      }
    }
    return RankMenu._(groups);
  }

  final List<RankContentGroup> groups;

  bool get isEmpty => groups.isEmpty;

  List<String> get contentLabels =>
      <String>[for (final RankContentGroup group in groups) group.label];

  List<String> get contentIds =>
      <String>[for (final RankContentGroup group in groups) group.contentId];

  RankContentGroup? groupAt(int index) {
    if (index < 0 || index >= groups.length) {
      return null;
    }
    return groups[index];
  }

  int contentIndex({required String served, required String requested}) {
    if (groups.isEmpty) {
      return 0;
    }
    int index = served.isEmpty
        ? -1
        : groups.indexWhere((RankContentGroup g) => g.contentId == served);
    if (index < 0 && requested.isNotEmpty) {
      index = groups.indexWhere((RankContentGroup g) => g.contentId == requested);
    }
    if (index < 0) {
      index = groups.indexWhere((RankContentGroup g) => g.selected);
    }
    return index < 0 ? 0 : index;
  }

  int boardIndex(
    int contentIndex, {
    required String served,
    required String requested,
    Map<String, String> known = const <String, String>{},
  }) {
    final RankContentGroup? group = groupAt(contentIndex);
    if (group == null || group.boards.isEmpty) {
      return 0;
    }
    final List<RankTab> boards = group.boards;
    int index = served.isEmpty
        ? -1
        : boards.indexWhere((RankTab b) => b.boardId == served);
    if (index < 0 && requested.isNotEmpty) {
      index = boards.indexWhere((RankTab b) => b.boardId == requested);
    }
    final String knownBoard = known[group.contentId] ?? '';
    if (index < 0 && knownBoard.isNotEmpty) {
      index = boards.indexWhere((RankTab b) => b.boardId == knownBoard);
    }
    if (index < 0) {
      index = boards.indexWhere((RankTab b) => b.selected);
    }
    return index < 0 ? 0 : index;
  }
}
