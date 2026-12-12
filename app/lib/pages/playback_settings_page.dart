// 播放设置：仿 Kazumi 的版式，分「解码与渲染 / 播放行为」两组。
// 只放 Android 上真正支持的项：硬件解码开关、硬件解码器、视频渲染器、低延迟音频、超分辨率。
// 除超分（可播放中即时切换）外，其余选项在下次进入播放页时生效。

import 'package:flutter/material.dart';

import '../app_scope.dart';
import '../player/video_enhance.dart';
import '../player/super_resolution_dialog.dart';
import '../theme.dart';

class PlaybackSettingsPage extends StatelessWidget {
  const PlaybackSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = watchSettings(context);
    final theme = Theme.of(context);
    // 主列表右侧只显示简短的当前值，避免长描述把标题挤成两行。
    const Map<String, String> rendererShort = <String, String>{
      'auto': '自动',
      'gpu': 'gpu',
      'gpu-next': 'gpu-next',
      'mediacodec_embed': 'MC 嵌入',
    };
    final String rendererLabel = rendererShort[settings.videoRenderer] ?? settings.videoRenderer;
    final String decoderLabel = settings.hardwareDecoder;
    return Scaffold(
      appBar: AppBar(title: const Text('播放设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: <Widget>[
          _groupTitle(theme, '解码与渲染'),
          _card(theme, <Widget>[
            SwitchListTile(
              secondary: const Icon(Icons.developer_board_rounded),
              value: settings.hwdecEnabled,
              onChanged: settings.setHwdecEnabled,
              title: const Text('硬件解码'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            ListTile(
              leading: const Icon(Icons.grid_view_rounded),
              enabled: settings.hwdecEnabled,
              title: const Text('硬件解码器'),
              subtitle: settings.hwdecEnabled ? null : const Text('硬件解码已关闭'),
              trailing: _trailing(theme, decoderLabel),
              onTap: settings.hwdecEnabled ? () => _pickHardwareDecoder(context, settings) : null,
            ),
            ListTile(
              leading: const Icon(Icons.tv_rounded),
              title: const Text('视频渲染器'),
              subtitle: const Text('选择视频输出方式'),
              trailing: _trailing(theme, rendererLabel),
              onTap: () => _pickVideoRenderer(context, settings),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.graphic_eq_rounded),
              value: settings.lowLatencyAudio,
              onChanged: settings.setLowLatencyAudio,
              title: const Text('低延迟音频'),
              subtitle: const Text('启用 OpenSLES 音频输出以降低延时'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            ListTile(
              leading: const Icon(Icons.auto_awesome_rounded),
              title: const Text('超分辨率'),
              subtitle: Text('Anime4K · ${settings.superResolutionShader.label}'),
              trailing: _trailing(theme, settings.superResolution.label),
              onTap: () => _pickSuperResolution(context, settings),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Text(
              '视频渲染器 / 硬件解码器改动在下次进入播放页时生效；超分辨率可在播放页「更多」里即时切换。'
              'gpu-next 基于 Vulkan，需设备支持 Vulkan 1.2。',
              style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          _groupTitle(theme, '播放行为'),
          _card(theme, <Widget>[
            ListTile(
              leading: const Icon(Icons.speed_rounded),
              title: const Text('默认播放速度'),
              trailing: Text('${settings.defaultSpeed}x', style: theme.textTheme.labelLarge),
              onTap: () => _pickSpeed(context, settings),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.skip_next_rounded),
              value: settings.autoNext,
              onChanged: settings.setAutoNext,
              title: const Text('自动连播下一集'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.subtitles_rounded),
              value: settings.danmakuOn,
              onChanged: settings.setDanmakuOn,
              title: const Text('默认开启弹幕'),
              subtitle: const Text('进入播放页时是否显示弹幕'),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _trailing(ThemeData theme, String value) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(width: 4),
        Icon(Icons.chevron_right_rounded, color: theme.colorScheme.onSurfaceVariant),
      ],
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
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Future<void> _pickHardwareDecoder(BuildContext context, AppSettings settings) async {
    final String? picked = await _pickRadio(
      context,
      title: '硬件解码器',
      hint: '选择不受支持的解码器将回退到软件解码',
      options: kHardwareDecoderLabels,
      current: settings.hardwareDecoder,
    );
    if (picked != null) await settings.setHardwareDecoder(picked);
  }

  Future<void> _pickVideoRenderer(BuildContext context, AppSettings settings) async {
    final String? picked = await _pickRadio(
      context,
      title: '视频渲染器',
      hint: '选择合适的渲染器以获得最佳播放体验',
      options: kVideoRendererLabels,
      current: settings.videoRenderer,
    );
    if (picked != null) await settings.setVideoRenderer(picked);
  }

  Future<String?> _pickRadio(
    BuildContext context, {
    required String title,
    required String hint,
    required Map<String, String> options,
    required String current,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    hint,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
            for (final MapEntry<String, String> e in options.entries)
              ListTile(
                title: Text(e.key),
                subtitle: Text(e.value),
                trailing: current == e.key ? const Icon(Icons.check_rounded) : null,
                selected: current == e.key,
                onTap: () => Navigator.of(context).pop(e.key),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _pickSuperResolution(BuildContext context, AppSettings settings) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) {
          final theme = Theme.of(context);
          return SafeArea(
            top: false,
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
                  child: Text('超分辨率', style: theme.textTheme.titleMedium),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Text('档位',
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary)),
                ),
                for (final SuperResolutionMode mode in SuperResolutionMode.values)
                  ListTile(
                    title: Text(mode.label),
                    subtitle: Text(switch (mode) {
                      SuperResolutionMode.off => '不加载任何着色器',
                      SuperResolutionMode.efficiency => '轻量模型，帧率优先',
                      SuperResolutionMode.quality => '大模型，画质优先，发热和掉帧更明显',
                    }),
                    trailing: settings.superResolution == mode ? const Icon(Icons.check_rounded) : null,
                    selected: settings.superResolution == mode,
                    onTap: () async {
                      // mediacodec_embed 用不了超分，选开档时弹兼容性提示（关档不拦）。
                      if (mode != SuperResolutionMode.off && settings.videoRenderer == 'mediacodec_embed') {
                        await showMediacodecUnsupportedDialog(context);
                        return;
                      }
                      await settings.setSuperResolution(mode);
                      // 用户在 await 期间关掉弹层：这个 StatefulBuilder 已经销毁，别再 setState。
                      if (context.mounted) setSheetState(() {});
                    },
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
                  child: Text('着色器类型',
                      style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.primary)),
                ),
                for (final SuperResolutionShader shader in SuperResolutionShader.values)
                  ListTile(
                    title: Text(shader.label),
                    subtitle: Text(shader.description),
                    trailing: settings.superResolutionShader == shader ? const Icon(Icons.check_rounded) : null,
                    selected: settings.superResolutionShader == shader,
                    onTap: () async {
                      await settings.setSuperResolutionShader(shader);
                      if (context.mounted) setSheetState(() {});
                    },
                  ),
                const SizedBox(height: 8),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _pickSpeed(BuildContext context, AppSettings settings) async {
    final double? picked = await showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: <Widget>[
            for (final double speed in <double>[0.75, 1.0, 1.25, 1.5, 2.0])
              ListTile(
                title: Text('${speed}x'),
                trailing: speed == settings.defaultSpeed ? const Icon(Icons.check_rounded) : null,
                selected: speed == settings.defaultSpeed,
                onTap: () => Navigator.of(context).pop(speed),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await settings.setDefaultSpeed(picked);
  }
}
