// 选集面板，对应 Kazumi 的 EpisodeSelectionPanel（去掉了范围分片、下载和排序）。
// 竖屏时在视频下方；换集后自动把当前这一集滚到看得见的位置。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/models.dart';

/// 一格多宽以内尽量多排：手机竖屏一行 3 个。
const double _kMaxTileWidth = 128;
const double _kTileHeight = 52;
const double _kTileGap = 8;

class EpisodeSelectionPanel extends StatefulWidget {
  const EpisodeSelectionPanel({
    super.key,
    required this.title,
    required this.sections,
    required this.sources,
    required this.sourceCode,
    required this.selectedIndex,
    this.onEpisodeSelected,
    this.onSourceSelected,
  });

  final String title;
  final List<AnimeSection> sections;
  final List<PlaySource> sources;
  final String? sourceCode;

  /// 正在加载或正在播放的那一集。
  final int selectedIndex;

  final ValueChanged<int>? onEpisodeSelected;
  final VoidCallback? onSourceSelected;

  @override
  State<EpisodeSelectionPanel> createState() => _EpisodeSelectionPanelState();
}

class _EpisodeSelectionPanelState extends State<EpisodeSelectionPanel> {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _selectedKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // 续播的那一集可能排在很后面，进来就滚过去。
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelected());
  }

  @override
  void didUpdateWidget(covariant EpisodeSelectionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelected());
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _revealSelected() {
    final BuildContext? target = _selectedKey.currentContext;
    if (target == null || !target.mounted) {
      return;
    }
    unawaited(Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    String sourceTitle = '';
    for (final PlaySource source in widget.sources) {
      if (source.code == widget.sourceCode) {
        sourceTitle = source.title;
      }
    }
    final bool canSwitchSource = widget.sources.length > 1 && widget.onSourceSelected != null;

    return ColoredBox(
      color: colors.surface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final int columns = math.max(1, (constraints.maxWidth / _kMaxTileWidth).floor());
          return ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
            children: <Widget>[
              Text(
                widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  if (sourceTitle.isNotEmpty)
                    Material(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(999),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: canSwitchSource ? widget.onSourceSelected : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(Icons.alt_route_rounded, size: 16, color: colors.onSurfaceVariant),
                              const SizedBox(width: 6),
                              Text(sourceTitle, style: theme.textTheme.labelLarge),
                              if (canSwitchSource) ...<Widget>[
                                const SizedBox(width: 2),
                                Icon(Icons.expand_more_rounded, size: 16, color: colors.onSurfaceVariant),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(width: 8),
                  Text(
                    widget.sections.isEmpty ? '' : '共 ${widget.sections.length} 集',
                    style: theme.textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
                  ),
                  const Spacer(),
                  if (widget.sections.isNotEmpty)
                    Tooltip(
                      message: '定位当前集',
                      child: SizedBox.square(
                        dimension: 34,
                        child: Material(
                          color: colors.surfaceContainerHigh,
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () => _revealSelected(),
                            child: Icon(
                              Icons.my_location_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (widget.sections.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Center(
                    child: Text(
                      '分集加载中…',
                      style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                )
                else
                  _buildGrid(theme, columns: columns),
            ],
          );
        },
      ),
    );
  }

  Widget _buildGrid(ThemeData theme, {required int columns}) {
    final List<Widget> rows = <Widget>[];
    for (var start = 0; start < widget.sections.length; start += columns) {
      final int end = math.min(start + columns, widget.sections.length);
      final List<Widget> cells = <Widget>[];
      for (var index = start; index < end; index++) {
        if (index > start) {
          cells.add(const SizedBox(width: _kTileGap));
        }
        final bool selected = index == widget.selectedIndex;
        cells.add(
          Expanded(
            child: SizedBox(
              key: selected ? _selectedKey : null,
              height: _kTileHeight,
              child: _EpisodeTile(
                label: widget.sections[index].title,
                selected: selected,
                onTap: widget.onEpisodeSelected == null ? null : () => widget.onEpisodeSelected!(index),
              ),
            ),
          ),
        );
      }
      rows.add(Row(children: cells));
      if (end < widget.sections.length) {
        rows.add(const SizedBox(height: _kTileGap));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        // 选中的那一格是药丸形，其余是圆角卡片（Kazumi 同款）。
        color: selected ? colors.primary : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(selected ? _kTileHeight / 2 : 14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected ? colors.onPrimary : colors.onSurface,
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
