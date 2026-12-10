// 外观设置：独立一页，版式对齐 Kazumi 的外观设置。
// 分组：外观（深色模式 / 配色方案 / 动态配色）＋ 显示（OLED 优化）。
// 动态取色用 dynamic_color（Material You），系统不支持时开关不可点、自动回落到种子色。

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../theme.dart';

class AppearanceSettingsPage extends StatelessWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = watchSettings(context);
    final theme = Theme.of(context);
    final bool dark = theme.brightness == Brightness.dark;

    // 拿到系统强调色才算支持动态取色；由主题构建在启动时探测（见 theme.dart）。
    return ValueListenableBuilder<Color?>(
      valueListenable: dynamicAccentColor,
      builder: (context, Color? accent, _) {
        final bool dynamicSupported = accent != null;
        // 动态配色开着时，配色的种子色不生效，把「配色方案」置灰。
        final bool seedEnabled = !(settings.dynamicColor && dynamicSupported);
        final Widget page = Scaffold(
          appBar: AppBar(title: const Text('外观设置')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: <Widget>[
              _groupTitle(theme, '外观'),
              _card(theme, <Widget>[
                _settingTile(
                  theme,
                  icon: dark ? Icons.dark_mode_rounded : Icons.brightness_auto_rounded,
                  title: '深色模式',
                  trailing: _trailingValue(theme, _modeLabel(settings.mode), () => _pickMode(context, settings)),
                  onTap: () => _pickMode(context, settings),
                ),
                _settingTile(
                  theme,
                  icon: Icons.palette_rounded,
                  title: '配色方案',
                  enabled: seedEnabled,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          color: settings.seed.color,
                          shape: BoxShape.circle,
                          border: Border.all(color: theme.colorScheme.outlineVariant),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right_rounded, color: theme.colorScheme.onSurfaceVariant),
                    ],
                  ),
                  onTap: seedEnabled ? () => _pickSeed(context, settings) : null,
                ),
                SwitchListTile(
                  secondary: Icon(
                    Icons.colorize_rounded,
                    color: dynamicSupported ? null : theme.disabledColor,
                  ),
                  value: settings.dynamicColor && dynamicSupported,
                  onChanged: dynamicSupported
                      ? (bool value) => settings.setDynamicColor(value)
                      : null,
                  title: const Text('动态配色'),
                  subtitle: Text(
                    dynamicSupported ? '跟随系统壁纸 / 强调色取色' : '当前系统不支持（需安卓 12 及以上）',
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                ),
              ]),
              _groupTitle(theme, '显示'),
              _card(theme, <Widget>[
                SwitchListTile(
                  secondary: const Icon(Icons.brightness_2_rounded),
                  value: settings.oledDark,
                  onChanged: settings.setOledDark,
                  title: const Text('OLED 优化'),
                  subtitle: const Text('深色模式下使用纯黑背景'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                ),
              ]),
            ],
          ),
        );
        return page;
      },
    );
  }

  static String _modeLabel(ThemeMode mode) => switch (mode) {
        ThemeMode.system => '跟随系统',
        ThemeMode.dark => '深色',
        ThemeMode.light => '浅色',
      };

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
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _settingTile(
    ThemeData theme, {
    required IconData icon,
    required String title,
    required Widget trailing,
    required VoidCallback? onTap,
    bool enabled = true,
  }) {
    return ListTile(
      enabled: enabled,
      leading: Icon(icon),
      title: Text(title),
      trailing: trailing,
      onTap: onTap,
    );
  }

  Widget _trailingValue(ThemeData theme, String value, VoidCallback _) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(value, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        const SizedBox(width: 4),
        Icon(Icons.arrow_drop_down_rounded, color: theme.colorScheme.onSurfaceVariant),
      ],
    );
  }

  Future<void> _pickMode(BuildContext context, AppSettings settings) async {
    final ThemeMode? picked = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            for (final (ThemeMode mode, IconData icon, String label) in <(ThemeMode, IconData, String)>[
              (ThemeMode.system, Icons.brightness_auto_rounded, '跟随系统'),
              (ThemeMode.light, Icons.light_mode_rounded, '浅色'),
              (ThemeMode.dark, Icons.dark_mode_rounded, '深色'),
            ])
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                trailing: settings.mode == mode ? const Icon(Icons.check_rounded) : null,
                selected: settings.mode == mode,
                onTap: () => Navigator.of(context).pop(mode),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await settings.setMode(picked);
  }

  Future<void> _pickSeed(BuildContext context, AppSettings settings) async {
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            for (final SeedOption seed in kSeedOptions)
              ListTile(
                leading: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: seed.color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                  ),
                ),
                title: Text(seed.label),
                trailing: settings.seedId == seed.id ? const Icon(Icons.check_rounded) : null,
                selected: settings.seedId == seed.id,
                onTap: () => Navigator.of(context).pop(seed.id),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await settings.setSeed(picked);
  }
}
