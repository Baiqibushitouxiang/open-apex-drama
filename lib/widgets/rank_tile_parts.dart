import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 榜单名次数字：第一名品牌色、前三名金色，其余灰色；保留排行榜的斜体加粗。
class RankNumber extends StatelessWidget {
  const RankNumber({super.key, required this.rank});

  final int rank;

  Color _color(AppColors colors) {
    if (rank == 1) {
      return colors.brand;
    }
    if (rank <= 3) {
      return colors.rankGold;
    }
    return colors.textTertiary;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 34,
      child: Text(
        '$rank',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: rank <= 3 ? 24 : 20,
          height: 1,
          fontWeight: FontWeight.w800,
          fontStyle: FontStyle.italic,
          color: _color(context.colors),
          letterSpacing: -0.5,
        ),
      ),
    );
  }
}

/// 热度行：火苗 + 服务端给的热度/人气文案。
class RankScoreLine extends StatelessWidget {
  const RankScoreLine({super.key, required this.score});

  final String score;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Row(
      children: <Widget>[
        Icon(
          Icons.local_fire_department_rounded,
          size: 13,
          color: colors.brand,
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            score,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.2,
              color: colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

/// 演员头像：缺 URL、加载中或失败都回落到人物占位。
class RankActorAvatar extends StatelessWidget {
  const RankActorAvatar({super.key, required this.url});

  final String url;

  static const double size = 54;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final Widget placeholder = ColoredBox(
      color: colors.surfaceMuted,
      child: Icon(
        Icons.person_rounded,
        size: 30,
        color: colors.textTertiary.withValues(alpha: 0.7),
      ),
    );

    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: colors.hairline.withValues(alpha: 0.9),
          width: 0.8,
        ),
      ),
      child: ClipOval(
        child: url.isEmpty
            ? placeholder
            : Image.network(
                url,
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => placeholder,
                // 解码完成前先露出占位，避免圆头像里闪白。
                frameBuilder:
                    (BuildContext context, Widget child, int? frame, bool sync) {
                      return sync || frame != null ? child : placeholder;
                    },
              ),
      ),
    );
  }
}
