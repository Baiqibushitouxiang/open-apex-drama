import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state/project_info.dart';
import '../services/diagnostic_log.dart';
import '../services/external_link.dart';
import '../theme/app_colors.dart';
import '../widgets/ambient_glow.dart';
import '../widgets/page_header.dart';
import '../widgets/page_layout.dart';
import '../widgets/setting_tile.dart';
import '../widgets/settings_group.dart';

/// 打开意见反馈页。
void openFeedback(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (BuildContext _) => const FeedbackScreen()),
  );
}

/// 意见反馈页：无后端依赖，通过 GitHub Issues 预填模板与脱敏诊断日志收集反馈。
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key});

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  String _versionLabel = '未知';
  bool _copyingLog = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      if (!mounted) {
        return;
      }
      setState(() => _versionLabel = '${info.version}+${info.buildNumber}');
    } catch (_) {
      // 忽略版本读取异常，沿用默认值。
    }
  }

  String _envBlock() {
    return '应用版本：$_versionLabel\n'
        '运行平台：${Platform.operatingSystem}\n'
        '系统版本：${Platform.operatingSystemVersion}';
  }

  Future<void> _openIssue({
    required String label,
    required String titlePrefix,
    required String promptBody,
  }) async {
    final Uri uri = Uri.parse('$projectRepoUrl/issues/new').replace(
      queryParameters: <String, String>{
        'labels': label,
        'title': titlePrefix,
        'body': '$promptBody\n\n### 运行环境\n```\n${_envBlock()}\n```\n',
      },
    );
    await openInBrowser(context, uri.toString());
  }

  Future<void> _copyTemplate() async {
    final String template =
        '【问题 / 建议描述】\n\n【复现步骤（如为问题）】\n1. \n2. \n\n【运行环境】\n${_envBlock()}';
    await Clipboard.setData(ClipboardData(text: template));
    _snack('反馈模板与环境信息已复制');
  }

  Future<void> _copyDiagnostics() async {
    if (_copyingLog) {
      return;
    }
    setState(() => _copyingLog = true);
    try {
      final String report = await DiagnosticLog.instance.buildReport(
        appVersion: _versionLabel,
        platform: Platform.operatingSystem,
        osVersion: Platform.operatingSystemVersion,
      );
      await Clipboard.setData(ClipboardData(text: report));
      _snack('脱敏诊断日志已复制，可粘贴到反馈中');
    } catch (_) {
      _snack('日志导出失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() => _copyingLog = false);
      }
    }
  }

  void _snack(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    final double horizontal = horizontalPagePadding(context);

    return Scaffold(
      backgroundColor: colors.page,
      body: AmbientGlow(
        child: Column(
          children: <Widget>[
            const PageHeader(title: '意见反馈'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(horizontal, 10, horizontal, 28),
                children: <Widget>[
                  SettingsGroup(
                    children: <Widget>[
                      SettingTile(
                        icon: Icons.bug_report_outlined,
                        title: '报告问题 / 播放异常',
                        value: 'GitHub Issue',
                        onTap: () => _openIssue(
                          label: 'bug',
                          titlePrefix: '[Bug] ',
                          promptBody: '### 问题描述\n\n### 复现步骤\n1. \n2. \n',
                        ),
                      ),
                      SettingTile(
                        icon: Icons.lightbulb_outline_rounded,
                        title: '提交功能建议',
                        value: 'GitHub Issue',
                        onTap: () => _openIssue(
                          label: 'enhancement',
                          titlePrefix: '[建议] ',
                          promptBody: '### 期望功能\n\n### 使用场景\n',
                        ),
                      ),
                      SettingTile(
                        icon: Icons.copy_all_rounded,
                        title: '复制环境信息与反馈模板',
                        value: '无账号可用',
                        onTap: _copyTemplate,
                      ),
                      SettingTile(
                        icon: Icons.article_outlined,
                        title: '复制脱敏诊断日志',
                        value: _copyingLog ? '生成中…' : '排查故障用',
                        showDivider: false,
                        onTap: _copyingLog ? null : _copyDiagnostics,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const _FaqCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FaqCard extends StatelessWidget {
  const _FaqCard();

  @override
  Widget build(BuildContext context) {
    final AppColors colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.hairline, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '常见排查建议',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          _item(colors, '1. 播放卡顿或加载失败时，建议先切换网络或重启应用，并在反馈时附上诊断日志。'),
          const SizedBox(height: 8),
          _item(colors, '2. 更换设备或重装前，可在「设置 → WebDAV 云同步」中备份收藏与观看进度。'),
          const SizedBox(height: 8),
          _item(colors, '3. 诊断日志已自动去除个人隐私信息，仅保留事件摘要与运行环境。'),
        ],
      ),
    );
  }

  Widget _item(AppColors colors, String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.55,
        color: colors.textSecondary,
      ),
    );
  }
}
