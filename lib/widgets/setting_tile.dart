import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 值文本最多占该行可用宽度的比例：超过则省略号截断，
/// 避免窄屏下的长值（仓库地址 / 官网域名）把标题挤没。
const double _maxValueWidthFactor = 0.55;

/// 值右间距 / 箭头占位，用于反推值可用的宽度。
const double _trailingChrome = 4 + 19;

/// 无论值多长，标题至少保留的宽度（窄屏下也不至于完全消失）。
const double _minTitleWidth = 48;

class SettingTile extends StatelessWidget {
  const SettingTile({
    super.key,
    required this.icon,
    required this.title,
    this.value,
    this.onTap,
    this.showDivider = true,
    this.iconSize = 20,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback? onTap;
  final bool showDivider;
  final double iconSize;

  /// Replaces the default value + chevron, e.g. with a switch.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Column(
      children: <Widget>[
        InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 54,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  // 值可用宽度：行内宽度扣掉图标、标题最小保留和右侧箭头，
                  // 再与比例上限取小，两者都不会让 Row 溢出。
                  final double valueLimit = math.min(
                    constraints.maxWidth * _maxValueWidthFactor,
                    math.max(
                      0,
                      constraints.maxWidth -
                          iconSize -
                          14 -
                          _minTitleWidth -
                          _trailingChrome,
                    ),
                  );
                  return Row(
                    children: <Widget>[
                      Icon(
                        icon,
                        size: iconSize,
                        color: colors.textPrimary.withValues(alpha: 0.86),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14.5,
                            height: 1.3,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      // 值 + 箭头必须整体贴右：标题用 Expanded 独占剩余宽度，
                      // 值用受限的上限宽度包住，否则两者各 flex:1 会平分空间，
                      // 把值和箭头挤到卡片中间（Windows 宽窗尤其明显）。
                      // 上限按行内实际可用宽度算，嵌套在窄容器里也不会撑爆。
                      if (trailing != null)
                        trailing!
                      else ...<Widget>[
                        if (value != null) ...<Widget>[
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: valueLimit),
                            child: Text(
                              value!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.2,
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 19,
                          color: colors.textTertiary,
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        if (showDivider)
          Divider(
            height: 0.8,
            thickness: 0.8,
            indent: 50,
            endIndent: 16,
            color: colors.hairline,
          ),
      ],
    );
  }
}
