import 'package:flutter/material.dart';

import 'soft_chip.dart';
import 'underline_tabs.dart';

/// 榜单的两级 Tab：一级是内容分类（胶囊横滑），二级是该分类下的榜单（下划线）。
///
/// 只有一个分类或只有一个榜单时对应的一级隐藏，避免出现无意义的单项选中条。
class RankTabBar extends StatelessWidget {
  const RankTabBar({
    super.key,
    required this.contentLabels,
    required this.contentIds,
    required this.selectedContentIndex,
    required this.onContentSelected,
    required this.boardLabels,
    required this.boardIds,
    required this.selectedBoardIndex,
    required this.onBoardSelected,
  });

  final List<String> contentLabels;
  final List<String> contentIds;
  final int selectedContentIndex;
  final ValueChanged<String> onContentSelected;

  final List<String> boardLabels;
  final List<String> boardIds;
  final int selectedBoardIndex;

  /// 二级榜单回调带上它所属的内容分类，切换后请求不会丢失一级 ID。
  final void Function(String contentId, String boardId) onBoardSelected;

  @override
  Widget build(BuildContext context) {
    final bool hasContents = contentLabels.length > 1;
    final bool hasBoards = boardLabels.length > 1;
    final String contentId = selectedContentIndex >= 0 &&
            selectedContentIndex < contentIds.length
        ? contentIds[selectedContentIndex]
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (hasContents)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Row(
              children: <Widget>[
                for (int i = 0; i < contentLabels.length; i++)
                  Padding(
                    padding: EdgeInsets.only(
                      right: i == contentLabels.length - 1 ? 0 : 8,
                    ),
                    child: SoftChip(
                      label: contentLabels[i],
                      selected: i == selectedContentIndex,
                      dense: true,
                      onTap: () => onContentSelected(contentIds[i]),
                    ),
                  ),
              ],
            ),
          ),
        if (hasBoards)
          UnderlineTabs(
            labels: boardLabels,
            selectedIndex: selectedBoardIndex,
            dense: true,
            spacing: 20,
            onChanged: (int index) {
              if (index < 0 || index >= boardIds.length) {
                return;
              }
              onBoardSelected(contentId, boardIds[index]);
            },
          ),
      ],
    );
  }
}
