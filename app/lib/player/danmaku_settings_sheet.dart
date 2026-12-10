// 弹幕设置底部弹层，对应 Kazumi 的 danmaku_settings_sheet（保留外观和播放两部分）。
// 改动立刻作用到正在显示的弹幕上，并写进设置，下次进来沿用。

import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import 'player_controller.dart';

Future<void> showDanmakuSettingsSheet(
  BuildContext context, {
  required AppSettings settings,
  required PlayerController playerController,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (BuildContext context) =>
        _DanmakuSettingsSheet(settings: settings, playerController: playerController),
  );
}

class _DanmakuSettingsSheet extends StatelessWidget {
  const _DanmakuSettingsSheet({required this.settings, required this.playerController});

  final AppSettings settings;
  final PlayerController playerController;

  /// 先存设置，再让播放器按最新设置重算弹幕参数。
  void _apply(Future<void> Function() save) {
    unawaited(save());
    playerController.danmaku.updateOption(playerController.danmakuOption);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: ListenableBuilder(
          listenable: settings,
          builder: (BuildContext context, Widget? _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '弹幕设置',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              _SliderRow(
                title: '字体大小',
                value: settings.danmakuFontSize,
                min: 12,
                max: 36,
                divisions: 24,
                label: '${settings.danmakuFontSize.round()}',
                onChanged: (double value) =>
                    _apply(() => settings.setDanmakuFontSize(value.roundToDouble())),
              ),
              _SliderRow(
                title: '不透明度',
                value: settings.danmakuOpacity,
                min: 0.1,
                max: 1,
                label: '${(settings.danmakuOpacity * 100).round()}%',
                onChanged: (double value) => _apply(
                  () => settings.setDanmakuOpacity(double.parse(value.toStringAsFixed(2))),
                ),
              ),
              _SliderRow(
                title: '显示区域',
                value: settings.danmakuArea,
                min: 0.25,
                max: 1,
                divisions: 3,
                label: '${(settings.danmakuArea * 100).round()}%',
                onChanged: (double value) => _apply(() => settings.setDanmakuArea(value)),
              ),
              _SliderRow(
                title: '停留时长',
                value: settings.danmakuDuration,
                min: 4,
                max: 14,
                divisions: 10,
                label: '${settings.danmakuDuration.round()} 秒',
                onChanged: (double value) =>
                    _apply(() => settings.setDanmakuDuration(value.roundToDouble())),
              ),
              const SizedBox(height: 4),
              _SwitchRow(
                title: '顶部弹幕',
                value: settings.danmakuTop,
                onChanged: (bool value) => _apply(() => settings.setDanmakuTop(value)),
              ),
              _SwitchRow(
                title: '滚动弹幕',
                value: settings.danmakuScroll,
                onChanged: (bool value) => _apply(() => settings.setDanmakuScroll(value)),
              ),
              _SwitchRow(
                title: '底部弹幕',
                value: settings.danmakuBottom,
                onChanged: (bool value) => _apply(() => settings.setDanmakuBottom(value)),
              ),
              _SwitchRow(
                title: '描边',
                value: settings.danmakuBorder,
                onChanged: (bool value) => _apply(() => settings.setDanmakuBorder(value)),
              ),
              _SwitchRow(
                title: '跟随倍速',
                subtitle: '倍速播放时弹幕也飞得更快',
                value: settings.danmakuFollowSpeed,
                onChanged: (bool value) => _apply(() => settings.setDanmakuFollowSpeed(value)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.label,
    required this.onChanged,
    this.divisions,
  });

  final String title;
  final double value;
  final double min;
  final double max;
  final int? divisions;
  final String label;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      children: <Widget>[
        SizedBox(
          width: 72,
          child: Text(title, style: theme.textTheme.labelLarge),
        ),
        Expanded(
          child: Slider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged),
        ),
        SizedBox(
          width: 56,
          child: Text(
            label,
            textAlign: TextAlign.right,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.title, required this.value, required this.onChanged, this.subtitle});

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      value: value,
      onChanged: onChanged,
    );
  }
}
