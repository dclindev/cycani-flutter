// 弹幕控制，对应 Kazumi 的 PlayerDanmakuController，渲染交给 canvas_danmaku（单画布，Kazumi 同款）。
//
// 站点的弹幕带小数时间点，这里按「秒」分桶；播放时每秒把经过的桶投出去。
// 同一秒里有多条时在那一秒内错开投放，避免整排同时飞出来。

import 'dart:ui' show Color;

import 'package:canvas_danmaku/canvas_danmaku.dart' hide DanmakuItem;
import 'package:flutter/foundation.dart';

import '../data/models.dart';

class PlayerDanmakuController extends ChangeNotifier {
  PlayerDanmakuController({required this.option});

  DanmakuOption option;

  /// 画布控制器，由 DanmakuScreen 创建后通过 [attachCanvas] 回填。
  DanmakuController? canvasController;

  bool _danmakuOn = false;
  bool get danmakuOn => _danmakuOn;
  set danmakuOn(bool value) {
    if (_danmakuOn == value) return;
    _danmakuOn = value;
    _syncCanvas();
    _notify();
  }

  /// 视频是否在播。暂停时画布也停，弹幕不会自己飘走。
  bool _playing = false;

  void setPlaying(bool value) {
    if (_playing == value) return;
    _playing = value;
    _syncCanvas();
  }

  /// 只有「视频在播」且「弹幕开着」时画布才运行。
  void _syncCanvas() {
    if (_disposed) return;
    final DanmakuController? canvas = canvasController;
    if (canvas == null) return;
    if (_playing && _danmakuOn) {
      canvas.resume();
    } else {
      canvas.pause();
    }
  }

  bool _danmakuLoading = false;
  bool get danmakuLoading => _danmakuLoading;
  set danmakuLoading(bool value) {
    if (_danmakuLoading == value) return;
    _danmakuLoading = value;
    _notify();
  }

  final Map<int, List<DanmakuItem>> _bySecond = <int, List<DanmakuItem>>{};
  int _count = 0;

  /// 当前这一集的弹幕条数。
  int get count => _count;
  bool get hasDanmaku => _count > 0;

  /// 最后一个已经投过的秒。按它推进，倍速播放时不会漏掉中间的秒，也不会重复投。
  int? _lastEmittedSecond;

  /// 每次 seek、换集都加一，还没轮到投放的弹幕凭它判断自己是否已经作废。
  int _generation = 0;

  void attachCanvas(DanmakuController controller) {
    canvasController = controller;
    controller.updateOption(option);
    _syncCanvas();
  }

  /// 开始换一集的弹幕：清空旧数据，按钮转圈。
  void beginLoad() {
    _bySecond.clear();
    _count = 0;
    _lastEmittedSecond = null;
    _invalidateScheduled();
    danmakuLoading = true;
  }

  /// 换集失败或被更新的请求取代时的收尾。
  void finishLoad({bool disable = false}) {
    if (disable) {
      _bySecond.clear();
      _count = 0;
      _lastEmittedSecond = null;
      danmakuOn = false;
    }
    danmakuLoading = false;
  }

  void setDanmakuEnabled(bool value) {
    danmakuOn = value;
  }

  /// 套用一集的弹幕数据。[enabled] 是用户「默认开启弹幕」的设置，没有弹幕时强制关闭。
  void apply(List<DanmakuItem> items, {required bool enabled}) {
    _bySecond.clear();
    for (final item in items) {
      final second = item.timePoint.floor().clamp(0, 1 << 31);
      (_bySecond[second] ??= <DanmakuItem>[]).add(item);
    }
    _count = items.length;
    _lastEmittedSecond = null;
    _invalidateScheduled();
    danmakuLoading = false;
    danmakuOn = enabled && items.isNotEmpty;
  }

  /// 跳转后调用：清掉屏幕上的弹幕，并作废排队待投的那批，之后从新位置重新投。
  void clear() {
    _invalidateScheduled();
    // 不重置的话，回拖到更早的时间点会被当成「已经投过」。
    _lastEmittedSecond = null;
    canvasController?.clear();
  }

  /// 播放到 [position] 时，把「上一个秒到这里」之间经过的弹幕都投出去。
  void emitUpTo(Duration position) {
    final second = position.inSeconds;
    final last = _lastEmittedSecond;
    if (last != null && second <= last) {
      return;
    }
    final from = last == null ? second : last + 1;
    _lastEmittedSecond = second;

    final canvas = canvasController;
    if (canvas == null || !_danmakuOn) {
      return;
    }
    final generation = _generation;
    for (var slot = from; slot <= second; slot++) {
      final items = _bySecond[slot];
      if (items == null || items.isEmpty) {
        continue;
      }
      for (var index = 0; index < items.length; index++) {
        final item = items[index];
        Future<void>.delayed(
          Duration(milliseconds: index * 1000 ~/ items.length),
          () {
            if (generation != _generation || !_danmakuOn) {
              return;
            }
            canvasController?.addDanmaku(_contentOf(item));
          },
        );
      }
    }
  }

  /// 自己发出去的弹幕立刻上屏（带描边），不用等接口返回再拉取。
  void addLocal(String text) {
    canvasController?.addDanmaku(DanmakuContentItem<String>(text, selfSend: true));
  }

  void updateOption(DanmakuOption next) {
    option = next;
    canvasController?.updateOption(next);
  }

  void _invalidateScheduled() {
    _generation++;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    // 画布由 DanmakuScreen 在自己的 dispose 里销毁，这里先断开引用，并作废排队待投的弹幕：
    // 否则延迟投放的回调会打到已销毁的 DanmakuController 上。
    _invalidateScheduled();
    canvasController = null;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static DanmakuContentItem<String> _contentOf(DanmakuItem item) {
    final DanmakuItemType type;
    switch (item.mode) {
      case 'top':
        type = DanmakuItemType.top;
      case 'bottom':
        type = DanmakuItemType.bottom;
      default:
        type = DanmakuItemType.scroll;
    }
    return DanmakuContentItem<String>(
      item.content,
      color: Color(0xFF000000 | item.color),
      type: type,
    );
  }
}
