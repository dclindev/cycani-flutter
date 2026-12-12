// Material 3 Expressive loading indicator。
// 移植自 Kazumi（Predidit/Kazumi，lib/bean/widget/loading_indicator.dart），
// 其本身是 Compose Material3 的对应组件的 Dart 版：
//   · 用一个只增不减的“已运行秒数”驱动
//   · 7 个 RoundedPolygon 轮转，相邻形状之间用 Morph + 弹簧插值过渡（所以有回弹感）
//   · 每变形一次叠加 1/4 圈，再叠稳态旋转

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

class LoadingIndicator extends StatefulWidget {
  const LoadingIndicator({
    super.key,
    this.size = 48,
    this.color,
    this.semanticsLabel = '加载中',
  });

  final double size;
  final Color? color;
  final String semanticsLabel;

  @override
  State<LoadingIndicator> createState() => _LoadingIndicatorState();
}

class _LoadingIndicatorState extends State<LoadingIndicator> with SingleTickerProviderStateMixin {
  /// 已经运行的秒数（无限增长，不做 0~1 循环）
  late final _elapsed = AnimationController.unbounded(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations || !TickerMode.valuesOf(context).enabled) {
      _elapsed.stop();
    } else if (!_elapsed.isAnimating) {
      _elapsed.animateWith(_Clock(_elapsed.value));
    }
  }

  @override
  void dispose() {
    _elapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.semanticsLabel,
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _LoadingShapePainter(
              elapsed: _elapsed,
              color: widget.color ?? Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

class _Clock extends Simulation {
  _Clock(this.start);

  final double start;

  @override
  double x(double time) => start + time;

  @override
  double dx(double time) => 1;

  @override
  bool isDone(double time) => false;
}

class _LoadingShapePainter extends CustomPainter {
  _LoadingShapePainter({required this.elapsed, required this.color}) : super(repaint: elapsed);

  static const _morphInterval = 0.65;
  static const _rotationPeriod = 4.666;
  static final _morphProgress = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 200, ratio: 0.6),
    0,
    1,
    0,
  );
  static final _shapes = <RoundedPolygon>[
    MaterialShapes.softBurst,
    MaterialShapes.cookie9Sided,
    MaterialShapes.pentagon,
    MaterialShapes.pill,
    MaterialShapes.sunny,
    MaterialShapes.cookie4Sided,
    MaterialShapes.oval,
  ];
  // 形状插值的路径匹配开销较大，多个实例共用
  static final _morphs = List<Morph>.generate(
    _shapes.length,
    (index) => Morph(_shapes[index], _shapes[(index + 1) % _shapes.length]),
  );
  // 容器 48dp 里放 38dp 的图形，再按最“胖”的形状缩一点，保证旋转时不越界
  static final _scale = 38 / 48 * _shapes.map(_rotationFit).reduce(math.min);

  static double _rotationFit(RoundedPolygon shape) {
    final bounds = shape.calculateBounds();
    final maxBounds = shape.calculateMaxBounds();
    return math.max(
      (bounds[2] - bounds[0]) / (maxBounds[2] - maxBounds[0]),
      (bounds[3] - bounds[1]) / (maxBounds[3] - maxBounds[1]),
    );
  }

  final Animation<double> elapsed;
  final Color color;
  final Path _path = Path();

  @override
  void paint(Canvas canvas, Size size) {
    final time = elapsed.value;
    final step = (time / _morphInterval).floor();
    final progress = _morphProgress.x(time - step * _morphInterval);
    final path = _morphs[step % _morphs.length].toPath(progress: progress, path: _path);
    // 每完成一次变形多转 1/4 圈，再叠加匀速自转
    final turns = (step + 1 + progress) / 4 + time / _rotationPeriod;
    final center = path.getBounds().center;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(turns * math.pi * 2);
    canvas.scale(size.width * _scale, size.height * _scale);
    canvas.translate(-center.dx, -center.dy);
    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LoadingShapePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.elapsed != elapsed;
}
