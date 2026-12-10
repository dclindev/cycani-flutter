// 全屏选集面板（仿 Kazumi 的右侧抽屉）：标题 + 关闭、线路切换、集数网格。
// 没有评论 / 下载，只保留站点真正有的功能。

import 'package:flutter/material.dart';

import '../data/models.dart';

class EpisodeSelectorPanel extends StatefulWidget {
  const EpisodeSelectorPanel({
    super.key,
    required this.sections,
    required this.selectedIndex,
    required this.sourceTitle,
    required this.sourceCount,
    required this.onEpisodeSelected,
    this.onSourceSelected,
  });

  final List<AnimeSection> sections;
  final int selectedIndex;
  final String sourceTitle;
  final int sourceCount;
  final ValueChanged<int> onEpisodeSelected;
  final VoidCallback? onSourceSelected;

  @override
  State<EpisodeSelectorPanel> createState() => _EpisodeSelectorPanelState();
}

class _EpisodeSelectorPanelState extends State<EpisodeSelectorPanel> {
  final ScrollController _scroll = ScrollController();

  static const int _columns = 3;
  static const double _tileExtent = 62;
  static const double _gap = 10;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelected(animate: false));
  }

  @override
  void didUpdateWidget(covariant EpisodeSelectorPanel oldWidget) {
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

  void _revealSelected({bool animate = true}) {
    if (!mounted || !_scroll.hasClients) return;
    final int row = widget.selectedIndex < 0 ? 0 : widget.selectedIndex ~/ _columns;
    final double target = (row * (_tileExtent + _gap)).clamp(0.0, _scroll.position.maxScrollExtent);
    if (animate) {
      _scroll.animateTo(target, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
    } else {
      _scroll.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final List<AnimeSection> sections = widget.sections;

    return Material(
      color: colors.surface,
      // 右侧抽屉不需要左侧安全区：横屏时系统导航栏在屏幕左侧，会把内容整体推右，
      // 面板左边就会出现一条很宽的白边。
      child: SafeArea(
        left: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text('选集', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  const Spacer(),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).maybePop(),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _sourceRow(theme),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Text(
                    '${sections.length} 集',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  SizedBox.square(
                    dimension: 34,
                    child: Material(
                      color: colors.surfaceContainerLow,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _revealSelected(),
                        child: Icon(Icons.my_location_rounded, size: 18, color: colors.onSurfaceVariant),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: sections.isEmpty
                    ? Center(
                        child: Text(
                          '分集加载中…',
                          style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      )
                    : GridView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.zero,
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: _columns,
                          mainAxisSpacing: _gap,
                          crossAxisSpacing: _gap,
                          mainAxisExtent: _tileExtent,
                        ),
                        itemCount: sections.length,
                        itemBuilder: (BuildContext context, int index) {
                          final bool selected = index == widget.selectedIndex;
                          return Material(
                            color: selected ? colors.primary : colors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(16),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => widget.onEpisodeSelected(index),
                              child: Center(
                                child: Text(
                                  sections[index].title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: selected ? colors.onPrimary : colors.onSurface,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceRow(ThemeData theme) {
    final ColorScheme colors = theme.colorScheme;
    final bool canSwitch = widget.sourceCount > 1 && widget.onSourceSelected != null;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canSwitch ? widget.onSourceSelected : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
          child: Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.alt_route_rounded, size: 20, color: colors.onPrimaryContainer),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      widget.sourceTitle.isEmpty ? '播放线路' : widget.sourceTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '播放线路 · 共 ${widget.sourceCount} 条',
                      style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (canSwitch) Icon(Icons.unfold_more_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
