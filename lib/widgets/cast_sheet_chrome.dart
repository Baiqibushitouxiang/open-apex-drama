import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// 投屏弹层顶部的拖动把手（设备选择与控制面板共用）。
class CastSheetHandle extends StatelessWidget {
  const CastSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.22),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// 弹层底部的运行提示：iOS 切后台即断流，其余平台只要应用还在跑就行。
String castKeepRunningHint() => defaultTargetPlatform == TargetPlatform.iOS
    ? '投屏期间请保持本应用在前台且勿锁屏：视频由本机实时解密后传给电视。'
    : '视频经本机解密后传给电视，自动连播与进度记录期间请保持应用运行。';

/// 弹层底部提示的统一样式。
class CastSheetHint extends StatelessWidget {
  const CastSheetHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 14),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 11.5,
          height: 1.5,
          color: AppTokens.immersiveTextTertiary,
        ),
      ),
    );
  }
}

const TextStyle castClockStyle = TextStyle(
  fontSize: 11.5,
  color: AppTokens.immersiveTextTertiary,
  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
);

String castClock(Duration value) {
  final int total = value.inSeconds < 0 ? 0 : value.inSeconds;
  final int hours = total ~/ 3600;
  final int minutes = (total % 3600) ~/ 60;
  final int seconds = total % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
}
