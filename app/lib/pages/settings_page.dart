import 'package:flutter/material.dart';

import 'about_page.dart';
import 'appearance_settings_page.dart';
import 'playback_settings_page.dart';
import 'storage_page.dart';

/// 设置总入口：外观设置 / 播放设置各自是独立页，这里只放入口和「数据与应用」。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: <Widget>[
          _groupTitle(theme, '外观'),
          _card(theme, <Widget>[
            ListTile(
              leading: const Icon(Icons.palette_rounded),
              title: const Text('外观设置'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AppearanceSettingsPage()),
              ),
            ),
          ]),
          _groupTitle(theme, '播放'),
          _card(theme, <Widget>[
            ListTile(
              leading: const Icon(Icons.play_circle_fill_rounded),
              title: const Text('播放设置'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PlaybackSettingsPage()),
              ),
            ),
          ]),
          _groupTitle(theme, '数据与应用'),
          _card(theme, <Widget>[
            ListTile(
              leading: const Icon(Icons.storage_rounded),
              title: const Text('存储与日志'),
              subtitle: const Text('缓存占用、错误日志'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const StoragePage()),
              ),
            ),
            const ListTile(
              leading: Icon(Icons.info_outline_rounded),
              title: Text('版本'),
              trailing: Text(kAppVersionName),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _groupTitle(ThemeData theme, String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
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
    // Material 打底，ListTile 的水波纹才画得出来
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}
