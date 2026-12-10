// 通用组件：番剧封面卡、区块标题、加载/错误/空态。
// 视觉参考 Kazumi 的 Material 3 卡片 + 3:4 封面 + 圆角 + 角标。

import 'dart:developer' as developer;

import 'package:flutter/material.dart';

import '../data/cover_provider.dart';
import '../data/models.dart';
import 'pressable.dart';

/// 热度数字：一万以上折成「x.x万」，一亿以上折成「x.x亿」。
String formatHits(int hits) {
  if (hits >= 100000000) return '${(hits / 100000000).toStringAsFixed(1)}亿';
  if (hits >= 10000) return '${(hits / 10000).toStringAsFixed(1)}万';
  return '$hits';
}

/// 封面图：站点返回的是百度图床代理地址（gimg1.baidu.com/gimg/...），直连可取。
///
/// [logicalWidth] 是这个封面在界面上的显示宽度（逻辑像素），用来决定解码尺寸：
/// 站点源图常有 2912×4096，按原图解码一张就 ~47MB，列表十几张就能打满 ImageCache。
class CoverImage extends StatelessWidget {
  final String url;
  final BorderRadius borderRadius;
  final double? logicalWidth;

  const CoverImage({
    super.key,
    required this.url,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.logicalWidth,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(color: scheme.surfaceContainerHigh);
    if (url.isEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: borderRadius),
        child: Center(
          child: Icon(Icons.image_not_supported_outlined, color: scheme.onSurfaceVariant, size: 20),
        ),
      );
    }
    // 没给宽度（或给的是 infinity）时按屏宽兜底，至少不会按源图原尺寸解码。
    final double requestedWidth = logicalWidth ?? 0;
    final double decodeLogicalWidth =
        requestedWidth.isFinite && requestedWidth > 0 ? requestedWidth : MediaQuery.sizeOf(context).width;
    return ClipRRect(
      borderRadius: borderRadius,
      child: Image(
        image: CoverImageProvider(
          url,
          cacheWidth: coverDecodeWidth(
            decodeLogicalWidth,
            MediaQuery.devicePixelRatioOf(context),
          ),
        ),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) return child;
          return placeholder;
        },
        errorBuilder: (context, error, stack) {
          developer.log('[img] fail $url :: $error', name: 'cycani.img');
          return placeholder;
        },
      ),
    );
  }
}

/// 列表封面按小尺寸解码、详情页头图按屏宽解码，两者是不同的 ImageCache 条目。
/// Hero 默认用「落点」那张图；落点图还没解码完时，飞行途中会闪一块底色。
/// 这里改用「起点」已经解好的图，落地后再自然切成详情页的高清版。
Widget coverHeroShuttle(
  BuildContext flightContext,
  Animation<double> animation,
  HeroFlightDirection flightDirection,
  BuildContext fromHeroContext,
  BuildContext toHeroContext,
) {
  return (fromHeroContext.widget as Hero).child;
}

class AnimeCard extends StatelessWidget {
  final AnimeSummary anime;
  final double width;
  final VoidCallback? onTap;
  final bool showMeta;

  /// 非空时封面参与 Hero 过渡；同一个页面里调用方要保证它唯一。
  final String? heroTag;

  /// 封面解码宽度（逻辑像素）。放在网格里时 [width] 常是 `double.infinity`，
  /// 算不了解码尺寸，这时用网格单元的最大宽度；不传则按 [width]（有限时）。
  final double? decodeWidth;

  const AnimeCard({
    super.key,
    required this.anime,
    this.width = 116,
    this.onTap,
    this.showMeta = true,
    this.heroTag,
    this.decodeWidth,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final double? coverWidth = decodeWidth ?? (width.isFinite ? width : null);
    final Widget cover = CoverImage(url: anime.coverUrl, logicalWidth: coverWidth);
    return SizedBox(
      width: width,
      child: PressableCard(
        onTap: onTap,
        pressedScale: 0.96,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 3 / 4,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (heroTag == null)
                    cover
                  else
                    Hero(tag: heroTag!, flightShuttleBuilder: coverHeroShuttle, child: cover),
                  if (anime.score > 0)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: _Badge(
                        text: anime.score.toStringAsFixed(1),
                        background: Colors.black.withValues(alpha: 0.55),
                        color: const Color(0xFFFFD166),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              anime.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
            ),
            if (showMeta && (anime.year != null || anime.area.isNotEmpty))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  <String>[
                    if (anime.year != null) '${anime.year}',
                    if (anime.area.isNotEmpty) anime.area,
                    if (anime.version.isNotEmpty) anime.version,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  final Color background;
  final Color color;

  const _Badge({required this.text, required this.background, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(6)),
      child: Text(
        text,
        style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w600, height: 1.2),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onMore;

  const SectionHeader({super.key, required this.title, this.subtitle, this.trailing, this.onMore});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 8, 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 4,
            height: 16,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 8),
          Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          if (subtitle != null) ...<Widget>[
            const SizedBox(width: 8),
            Text(subtitle!, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
          const Spacer(),
          if (trailing != null) trailing!,
          if (onMore != null)
            TextButton(
              onPressed: onMore,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[Text('更多'), Icon(Icons.chevron_right, size: 18)],
              ),
            ),
        ],
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;

  const ErrorView({super.key, required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.cloud_off_rounded, size: 44, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            if (onRetry != null) ...<Widget>[
              const SizedBox(height: 16),
              FilledButton.tonal(onPressed: onRetry, child: const Text('重试')),
            ],
          ],
        ),
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  final String message;
  final IconData icon;

  const EmptyView({super.key, required this.message, this.icon = Icons.inbox_outlined});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 40, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

/// 骨架屏的呼吸动画容器：一组占位块共用一个动画。
class SkeletonPulse extends StatefulWidget {
  const SkeletonPulse({super.key, required this.child});

  final Widget child;

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 1).animate(_c),
      child: widget.child,
    );
  }
}

/// 骨架占位块。
class SkeletonBlock extends StatelessWidget {
  const SkeletonBlock({super.key, this.width, this.height, this.radius = 8});

  final double? width;
  final double? height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// 骨架文字行：按可用宽度的比例画一条。
class SkeletonLine extends StatelessWidget {
  const SkeletonLine({super.key, this.widthFactor = 1, this.height = 10, this.radius = 6});

  final double widthFactor;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: SkeletonBlock(height: height, radius: radius),
    );
  }
}

/// 番剧目录 / 搜索的封面网格骨架，参数和真实网格保持一致，避免加载完跳一下。
class CoverGridSkeleton extends StatelessWidget {
  const CoverGridSkeleton({
    super.key,
    this.count = 9,
    this.padding = const EdgeInsets.fromLTRB(16, 12, 16, 0),
  });

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return SkeletonPulse(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 140,
          childAspectRatio: 0.52,
          crossAxisSpacing: 12,
          mainAxisSpacing: 16,
        ),
        itemCount: count,
        itemBuilder: (BuildContext context, int index) => const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            AspectRatio(aspectRatio: 3 / 4, child: SkeletonBlock(radius: 14)),
            SizedBox(height: 6),
            SkeletonLine(widthFactor: 0.9, height: 10),
            SizedBox(height: 4),
            SkeletonLine(widthFactor: 0.55, height: 8),
          ],
        ),
      ),
    );
  }
}

/// 内容被整体替换时做一次淡入。[trigger] 变了就重播，但**不替身子树**——
/// 用 AnimatedSwitcher 交叉淡入两个列表会让两个 Scrollable 同时挂同一个
/// ScrollController，所以这里只淡入当前子树。
class FadeOnChange extends StatefulWidget {
  final Object trigger;
  final Widget child;
  final Duration duration;

  const FadeOnChange({
    super.key,
    required this.trigger,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
  });

  @override
  State<FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<FadeOnChange> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
    value: 1,
  );
  late final Animation<double> _opacity = Tween<double>(begin: 0.35, end: 1).animate(
    CurvedAnimation(parent: _controller, curve: Curves.easeOut),
  );

  @override
  void didUpdateWidget(covariant FadeOnChange oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _opacity, child: widget.child);
}

/// 胶囊分段选择：一条 surfaceContainerLow 轨道 + 会滑动的 primary 选中块。
/// 分区（番剧目录）和榜单类型（排行榜）共用。
class SegmentedSwitch extends StatelessWidget {
  const SegmentedSwitch({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const double height = 42;

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    int index = selectedIndex;
    if (index < 0) index = 0;
    if (index >= labels.length) index = labels.length - 1;
    final double alignment = labels.length <= 1 ? 0 : -1 + 2 * index / (labels.length - 1);

    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Stack(
        children: <Widget>[
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment(alignment, 0),
            child: FractionallySizedBox(
              widthFactor: 1 / labels.length,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Row(
              children: <Widget>[
                for (var i = 0; i < labels.length; i++)
                  Expanded(
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onSelected(i),
                        child: Center(
                          child: Text(
                            labels[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: i == index ? colors.onPrimary : colors.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 列表行的小标签：连载状态 + 类型 + 地区（可选）+ 题材，去掉年份类标签。
List<String> animeTagLabels(AnimeSummary anime, {int max = 4, bool includeArea = false}) {
  final List<String> candidates = <String>[
    anime.completed ? '已完结' : '连载中',
    if (anime.version.isNotEmpty) anime.version,
    if (includeArea && anime.area.isNotEmpty) anime.area,
    ...anime.tags.where(
      (String tag) => tag.length <= 6 && !tag.contains('年') && !RegExp(r'^\d{4}$').hasMatch(tag),
    ),
  ];
  final List<String> out = <String>[];
  for (final String tag in candidates) {
    if (!out.contains(tag)) out.add(tag);
    if (out.length >= max) break;
  }
  return out;
}

/// 一行浅色圆角小标签，排行榜和时间表共用。
class AnimeTagChips extends StatelessWidget {
  const AnimeTagChips({
    super.key,
    required this.anime,
    this.max = 4,
    this.includeArea = false,
    this.background,
  });

  final AnimeSummary anime;
  final int max;
  final bool includeArea;

  /// 放在浅色卡片上时传一个更深的底色（默认的 surfaceContainerLow 会和卡片融为一体）。
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final List<String> labels = animeTagLabels(anime, max: max, includeArea: includeArea);
    if (labels.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: <Widget>[
        for (final String label in labels)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: background ?? colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}
