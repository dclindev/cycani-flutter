// 关于：独立页，版式参考 Kazumi 的「关于」。
// 大标题 + 版本 + 一句话说明，下面分「项目 / 开源」两组链接。

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

const String _appName = '次元城动画';

/// 版本号统一放这里，「关于」和「设置」都引用它，发版只改这一处。
/// 只显示语义版本，不再带内部构建号。
const String kAppVersionName = '3.1.0';

const String _tagline = '基于 cycani.org 公开接口的第三方番剧客户端';

class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _appName,
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: theme.colorScheme.primary,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  kAppVersionName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                Text(_tagline, style: theme.textTheme.bodyLarge),
              ],
            ),
          ),
          _groupTitle(theme, '项目'),
          _card(theme, <Widget>[
            _linkTile(
              theme,
              icon: Icons.public_rounded,
              title: '项目主页',
              url: 'https://www.cycani.org/',
            ),
            _linkTile(
              theme,
              icon: Icons.code_rounded,
              title: '界面参考 Kazumi',
              url: 'https://github.com/Predidit/Kazumi',
            ),
          ]),
          _groupTitle(theme, '开源'),
          _card(theme, <Widget>[
            ListTile(
              leading: const Icon(Icons.favorite_outline_rounded),
              title: const Text('致谢'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => _showCredits(context),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _groupTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  Widget _card(ThemeData theme, List<Widget> children) {
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _linkTile(ThemeData theme, {required IconData icon, required String title, required String url}) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      trailing: Icon(Icons.open_in_new_rounded, size: 18, color: theme.colorScheme.onSurfaceVariant),
      onTap: () async {
        try {
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
        } catch (_) {}
      },
    );
  }

  void _showCredits(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('致谢'),
        content: const SingleChildScrollView(
          child: Text(
            '番剧数据与账号体系来自 cycani.org 公开接口。\n\n'
            'UI 结构与交互参考开源项目 Kazumi（Predidit/Kazumi）。\n\n'
            '播放内核 media_kit（libmpv），弹幕渲染 canvas_danmaku，'
            '动态取色 dynamic_color，M3E 加载动画参考 Compose Material3。',
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('知道了')),
        ],
      ),
    );
  }
}
