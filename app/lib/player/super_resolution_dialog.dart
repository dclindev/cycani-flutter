// 超分辨率选择弹窗，样式对齐 Kazumi：档位 + 着色器两组分段选择，标题旁的「?」给出简短说明。
// 返回选中的 (档位, 着色器)，取消返回 null。

import 'dart:io';

import 'package:flutter/material.dart';

import 'video_enhance.dart';

Future<(SuperResolutionMode, SuperResolutionShader)?> showSuperResolutionDialog(
  BuildContext context, {
  required SuperResolutionMode mode,
  required SuperResolutionShader shader,
}) {
  return showDialog<(SuperResolutionMode, SuperResolutionShader)>(
    context: context,
    builder: (BuildContext context) => _SuperResolutionDialog(mode: mode, shader: shader),
  );
}

/// 渲染器为 mediacodec_embed 时直接贴 Surface、用不了 glsl 着色器，弹兼容性提示。
/// 文案对齐 Kazumi。
Future<void> showMediacodecUnsupportedDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('兼容性提示'),
      content: const Text('MediaCodec 渲染器不支持超分辨率功能。\n\n'
          '如需使用超分辨率，请在播放设置中将视频渲染器切换为 gpu 或 gpu-next。'),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('确定')),
      ],
    ),
  );
}

class _SuperResolutionDialog extends StatefulWidget {
  const _SuperResolutionDialog({required this.mode, required this.shader});

  final SuperResolutionMode mode;
  final SuperResolutionShader shader;

  @override
  State<_SuperResolutionDialog> createState() => _SuperResolutionDialogState();
}

class _SuperResolutionDialogState extends State<_SuperResolutionDialog> {
  late SuperResolutionMode _mode = widget.mode;
  late SuperResolutionShader _shader = widget.shader;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Size size = MediaQuery.sizeOf(context);
    // 横屏（矮）时去掉大图标、压紧间距；够宽就把两组并排，避免竖向溢出/重叠。
    final bool compact = size.height < 520;
    final bool sideBySide = compact && size.width >= 600;

    final Widget modeGroup = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _GroupHeader(
          title: '档位',
          entries: <(String, String)>[
            for (final SuperResolutionMode m in SuperResolutionMode.values)
              (m.label, switch (m) {
                SuperResolutionMode.off => '不加载任何着色器',
                SuperResolutionMode.efficiency => '轻量模型，帧率优先',
                SuperResolutionMode.quality => '大模型，画质更好，更吃性能',
              }),
          ],
        ),
        const SizedBox(height: 8),
        _SegmentedGroup<SuperResolutionMode>(
          segments: <(SuperResolutionMode, String)>[
            for (final SuperResolutionMode m in SuperResolutionMode.values) (m, m.label),
          ],
          selected: _mode,
          onSelected: (SuperResolutionMode m) => setState(() => _mode = m),
        ),
        _SelectionWarning(
          visible: _mode == SuperResolutionMode.quality,
          message: '图形性能不足时可能卡顿',
        ),
      ],
    );

    final Widget shaderGroup = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _GroupHeader(
          title: '着色器',
          entries: <(String, String)>[
            for (final SuperResolutionShader s in SuperResolutionShader.values) (s.label, s.description),
          ],
        ),
        const SizedBox(height: 8),
        _SegmentedGroup<SuperResolutionShader>(
          segments: <(SuperResolutionShader, String)>[
            for (final SuperResolutionShader s in SuperResolutionShader.values) (s, s.label),
          ],
          selected: _shader,
          onSelected: (SuperResolutionShader s) => setState(() => _shader = s),
        ),
        _SelectionWarning(
          visible: Platform.isAndroid && _shader == SuperResolutionShader.compute,
          message: '仅 Android 14+（gpu-next）生效，其余设备自动用片段着色器',
        ),
      ],
    );

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      constraints: BoxConstraints(minWidth: 300, maxWidth: sideBySide ? 640 : 440),
      backgroundColor: colors.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      clipBehavior: Clip.antiAlias,
      scrollable: true,
      icon: compact
          ? null
          : Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(Icons.auto_awesome_rounded, color: colors.onPrimaryContainer, size: 28),
            ),
      iconPadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
      titlePadding: EdgeInsets.fromLTRB(24, compact ? 22 : 16, 24, 0),
      title: Text(
        '超分辨率',
        textAlign: compact ? TextAlign.start : TextAlign.center,
        style: theme.textTheme.headlineSmall?.copyWith(
          color: colors.onSurface,
          fontWeight: FontWeight.w600,
        ),
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
      content: SizedBox(
        width: sideBySide ? 560 : 392,
        child: sideBySide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: modeGroup),
                  const SizedBox(width: 24),
                  Expanded(child: shaderGroup),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  modeGroup,
                  const SizedBox(height: 20),
                  shaderGroup,
                ],
              ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((_mode, _shader)),
          child: const Text('应用'),
        ),
      ],
    );
  }
}

/// 段落标题 + 右侧「?」，点开显示每项的一句话说明。
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.entries});

  final String title;
  final List<(String, String)> entries;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Row(
      children: <Widget>[
        Text(title, style: theme.textTheme.titleSmall?.copyWith(color: colors.primary, fontWeight: FontWeight.w700)),
        const SizedBox(width: 2),
        Tooltip(
          triggerMode: TooltipTriggerMode.tap,
          showDuration: const Duration(seconds: 5),
          constraints: const BoxConstraints(maxWidth: 300),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          richMessage: TextSpan(
            children: <InlineSpan>[
              for (int i = 0; i < entries.length; i++) ...<InlineSpan>[
                if (i > 0) const TextSpan(text: '\n\n'),
                TextSpan(text: '${entries[i].$1}\n', style: theme.textTheme.titleSmall?.copyWith(color: colors.onSurface)),
                TextSpan(text: entries[i].$2, style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
              ],
            ],
          ),
          child: SizedBox.square(
            dimension: 28,
            child: Icon(Icons.help_outline_rounded, size: 17, color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 单选分段按钮（Material 3 connected 风格）。
class _SegmentedGroup<T> extends StatelessWidget {
  const _SegmentedGroup({required this.segments, required this.selected, required this.onSelected});

  final List<(T, String)> segments;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        children: <Widget>[
          for (final (T value, String label) in segments)
            Expanded(
              child: _Segment(
                label: label,
                selected: value == selected,
                onTap: () => onSelected(value),
              ),
            ),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? colors.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(100),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected ? colors.onPrimary : colors.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectionWarning extends StatelessWidget {
  const _SelectionWarning({required this.visible, required this.message});

  final bool visible;
  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: visible
          ? Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
              child: Row(
                children: <Widget>[
                  Icon(Icons.warning_amber_rounded, size: 16, color: colors.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            )
          : const SizedBox.shrink(),
    );
  }
}
