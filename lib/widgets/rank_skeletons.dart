import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 一级分类 Tab 未就绪时的占位条（三枚胶囊）。
class RankSkeletonTabs extends StatelessWidget {
  const RankSkeletonTabs({super.key});

  @override
  Widget build(BuildContext context) {
    final Color base = context.colors.surfaceMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < 3; i++)
            Padding(
              padding: EdgeInsets.only(right: i == 2 ? 0 : 8),
              child: Container(
                height: 26,
                width: i == 0 ? 56 : 68,
                decoration: BoxDecoration(
                  color: base,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 榜单条目的灰色占位列表：按列宽铺成多列，形状随短剧/演员行切换。
class RankSkeletonSliver extends StatelessWidget {
  const RankSkeletonSliver({
    super.key,
    required this.horizontalPadding,
    required this.columns,
    required this.isActor,
    this.rows = 6,
  });

  final double horizontalPadding;
  final int columns;
  final bool isActor;
  final int rows;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 6, horizontalPadding, 0),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((BuildContext context, int index) {
          final int start = index * columns;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int j = start; j < start + columns; j++) ...<Widget>[
                  Expanded(
                    child: j < rows
                        ? _SkeletonTile(isActor: isActor)
                        : const SizedBox.shrink(),
                  ),
                  if (j < start + columns - 1) const SizedBox(width: 18),
                ],
              ],
            ),
          );
        }, childCount: (rows + columns - 1) ~/ columns),
      ),
    );
  }
}

class _SkeletonTile extends StatelessWidget {
  const _SkeletonTile({required this.isActor});

  final bool isActor;

  @override
  Widget build(BuildContext context) {
    final Color base = context.colors.surfaceMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: base,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 10),
          if (isActor)
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(color: base, shape: BoxShape.circle),
            )
          else
            Container(
              width: 62,
              height: 84,
              decoration: BoxDecoration(
                color: base,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _bar(base, 128, 13),
                const SizedBox(height: 9),
                _bar(base, 84, 10),
                if (!isActor) ...<Widget>[
                  const SizedBox(height: 8),
                  _bar(base, 60, 10),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar(Color color, double width, double height) {
    return Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}
