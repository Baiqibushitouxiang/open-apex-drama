import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../app_state/danmaku_prefs.dart';
import '../app_state/playback_prefs.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/danmaku_settings_common.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// 打开「播放设置」页（设置页入口）。
Future<void> openPlaybackSettings(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (BuildContext _) => const PlaybackSettingsScreen(),
    ),
  );
}

/// 播放设置：把播放页里分散的手势 / 弹层开关集中到设置页。
///
/// 全部走 `app_state` 的全局 notifier（与播放页同一份），改动即时生效
/// 并在下次启动沿用；不在这里复制播放页的运行时状态。
class PlaybackSettingsScreen extends StatefulWidget {
  const PlaybackSettingsScreen({super.key});

  @override
  State<PlaybackSettingsScreen> createState() => _PlaybackSettingsScreenState();
}

class _PlaybackSettingsScreenState extends State<PlaybackSettingsScreen> {
  /// 桌面预加载开关是普通全局布尔（播放页直接读），本地留一份用于重绘。
  bool _preloadEnabled = windowsPreloadEnabled;

  @override
  Widget build(BuildContext context) {
    final double horizontal = horizontalPagePadding(context);
    return Scaffold(
      backgroundColor: context.colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: '播放设置'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  const SettingsSectionTitle(text: '播放习惯'),
                  SettingsGroup(
                    children: <Widget>[
                      ValueListenableBuilder<double>(
                        valueListenable: playbackRateNotifier,
                        builder:
                            (
                              BuildContext context,
                              double rate,
                              Widget? child,
                            ) {
                              return SettingTile(
                                icon: Icons.speed_rounded,
                                title: '默认倍速',
                                value: _rateText(rate),
                                onTap: () => _pickRate(context, rate),
                              );
                            },
                      ),
                      ValueListenableBuilder<String>(
                        valueListenable: preferredDefinitionNotifier,
                        builder:
                            (
                              BuildContext context,
                              String definition,
                              Widget? child,
                            ) {
                              return SettingTile(
                                icon: Icons.hd_outlined,
                                title: '默认清晰度',
                                value: playbackDefinitionLabel(definition),
                                onTap: () =>
                                    _pickDefinition(context, definition),
                              );
                            },
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: autoPlayNotifier,
                        builder:
                            (
                              BuildContext context,
                              bool enabled,
                              Widget? child,
                            ) {
                              return SettingTile(
                                icon: Icons.playlist_play_rounded,
                                title: '自动连播下一集',
                                showDivider: false,
                                trailing: Switch(
                                  value: enabled,
                                  onChanged: (bool value) =>
                                      saveAutoPlay(value),
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              );
                            },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // 下一集预加载只在桌面播放链路生效，移动端展示会误导。
                  if (Platform.isWindows) ...<Widget>[
                    const SizedBox(height: 16),
                    const SettingsSectionTitle(text: '画面与性能'),
                    SettingsGroup(
                      children: <Widget>[
                        SettingTile(
                          icon: Icons.bolt_rounded,
                          title: '提前准备下一集',
                          showDivider: false,
                          trailing: Switch(
                            value: _preloadEnabled,
                            onChanged: (bool value) {
                              setState(() => _preloadEnabled = value);
                              saveWindowsPreload(value);
                            },
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  const SettingsSectionTitle(text: '弹幕'),
                  const _DanmakuPrefsGroup(),
                  const SizedBox(height: 12),
                  Text(
                    '播放页里的同名开关与这里共用同一份设置，改任意一处都会同步。',
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      color: context.colors.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickRate(BuildContext context, double current) {
    return _pickOption<double>(
      context,
      title: '默认倍速',
      options: kPlaybackRateOptions,
      selected: current,
      labelOf: _rateText,
      onPick: (double rate) => savePlaybackRate(rate),
    );
  }

  Future<void> _pickDefinition(BuildContext context, String current) {
    return _pickOption<String>(
      context,
      title: '默认清晰度',
      options: kPlaybackDefinitionOptions,
      selected: current,
      labelOf: playbackDefinitionLabel,
      onPick: (String definition) =>
          savePreferredDefinition(definition),
    );
  }
}

/// 倍速文案：整数档显示 `1x`，半档显示 `0.75x`。
String _rateText(double rate) {
  final String text = rate == rate.roundToDouble()
      ? rate.toStringAsFixed(0)
      : '$rate';
  return '${text}x';
}

/// 弹幕偏好：开关 + 字号 / 速度 / 位置（与播放页面板同一份数据）。
class _DanmakuPrefsGroup extends StatelessWidget {
  const _DanmakuPrefsGroup();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SettingsGroup(
      children: <Widget>[
        ValueListenableBuilder<bool>(
          valueListenable: danmakuEnabledNotifier,
          builder: (BuildContext context, bool enabled, Widget? child) {
            return SettingTile(
              icon: Icons.subtitles_outlined,
              title: '显示弹幕',
              showDivider: false,
              trailing: Switch(
                value: enabled,
                onChanged: (bool value) => saveDanmakuEnabled(value),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            );
          },
        ),
        ValueListenableBuilder<DanmakuSettings>(
          valueListenable: danmakuSettingsNotifier,
          builder: (BuildContext context, DanmakuSettings settings, _) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _PrefLabel(text: '字号', colors: colors),
                  _ChoiceRow<double>(
                    choices: kMobileDanmakuSizes,
                    selected: settings.fontSize,
                    onSelected: (double value) => applyDanmakuSettings(
                      settings.copyWith(fontSize: value),
                    ),
                  ),
                  _PrefLabel(text: '滚动速度', colors: colors),
                  _ChoiceRow<int>(
                    choices: kMobileDanmakuSpeeds,
                    selected: settings.travel.inMilliseconds,
                    onSelected: (int value) => applyDanmakuSettings(
                      settings.copyWith(travel: Duration(milliseconds: value)),
                    ),
                  ),
                  _PrefLabel(text: '出现位置', colors: colors),
                  _ChoiceRow<DanmakuArea>(
                    choices: kDanmakuAreas,
                    selected: settings.area,
                    onSelected: (DanmakuArea value) => applyDanmakuSettings(
                      settings.copyWith(area: value),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

class _PrefLabel extends StatelessWidget {
  const _PrefLabel({required this.text, required this.colors});

  final String text;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.2,
          color: colors.textSecondary,
        ),
      ),
    );
  }
}

/// 等宽档位行：设置页用主题色，不复用播放页的深色档位样式。
class _ChoiceRow<T> extends StatelessWidget {
  const _ChoiceRow({
    required this.choices,
    required this.selected,
    required this.onSelected,
  });

  final List<DanmakuChoice<T>> choices;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < choices.length; i++)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                child: _ChoiceButton(
                  label: choices[i].label,
                  selected: choices[i].value == selected,
                  onTap: () => onSelected(choices[i].value),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChoiceButton extends StatelessWidget {
  const _ChoiceButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.accentSoft : colors.surfaceMuted,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: selected ? colors.accentSoftBorder : Colors.transparent,
                width: 0.8,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.2,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? colors.accentText : colors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 单选弹层：点选即回调并关闭。
Future<void> _pickOption<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required T selected,
  required String Function(T) labelOf,
  required ValueChanged<T> onPick,
}) async {
  final T? picked = await showModalBottomSheet<T>(
    context: context,
    backgroundColor: context.colors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (BuildContext context) => _OptionSheet<T>(
      title: title,
      options: options,
      selected: selected,
      labelOf: labelOf,
    ),
  );
  if (picked != null) {
    onPick(picked);
  }
}

class _OptionSheet<T> extends StatelessWidget {
  const _OptionSheet({
    required this.title,
    required this.options,
    required this.selected,
    required this.labelOf,
  });

  final String title;
  final List<T> options;
  final T selected;
  final String Function(T) labelOf;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 12),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
            ),
            for (final T option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _ChoiceButton(
                  label: labelOf(option),
                  selected: option == selected,
                  onTap: () => Navigator.of(context).pop(option),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
