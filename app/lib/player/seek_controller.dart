// Seek 控制，移植自 Kazumi 的 PlayerSeekController。
//
// 「交互式 seek」指拖进度条和横滑快进：手指按下时先暂停，位置只移动预览值；
// 松手后才真正 seek，再恢复播放。这样拖动期间画面不会一边播一边跳。

import 'dart:async';

import 'async_session.dart';
import 'danmaku_controller.dart';
import 'playback_controller.dart';

class _InteractiveSeekSession {
  _InteractiveSeekSession({
    required this.pauseCompleted,
    required this.initialPosition,
    required this.wasPlaying,
  }) : target = initialPosition;

  final Future<void> pauseCompleted;
  final Duration initialPosition;
  final bool wasPlaying;
  Duration target;
  Future<bool>? completion;
}

class PlayerSeekController {
  PlayerSeekController({
    required this._playback,
    required this._danmaku,
    required this._pause,
    required this._play,
    required this._onSeekCompleted,
  });

  final PlayerPlaybackController _playback;
  final PlayerDanmakuController _danmaku;
  final Future<void> Function() _pause;
  final Future<void> Function() _play;
  final Future<void> Function() _onSeekCompleted;

  final AsyncSerialQueue _seekQueue = AsyncSerialQueue();
  _InteractiveSeekSession? _interactiveSession;

  bool get hasActiveInteractiveSeek => _interactiveSession != null;

  /// 直接跳转（进度条点按、无障碍操作）。
  Future<void> seekTo(Duration target) {
    final normalizedTarget = _normalize(target);
    _playback.holdPositionAt(normalizedTarget);
    // 目标位置的画面要等内核解出来，这期间给个转圈，不然像卡住。
    _playback.beginSeeking();
    // 跳转后屏幕上残留的弹幕、以及排队待投的弹幕都作废，之后从新位置重新投。
    _danmaku.clear();
    return _seekQueue.run(() async {
      try {
        await _playback.engine.seek(normalizedTarget);
      } catch (_) {
        return;
      }
      try {
        await _onSeekCompleted();
      } catch (_) {
        // 调用方通常不等待这个 Future，不能让它带着错误结束。
      }
    });
  }

  void beginInteractiveSeek() {
    final previous = _interactiveSession;
    // 连续两次拖动之间不松手时，沿用最初「是否在播」的判断。
    final wasPlaying = previous != null && _isCurrent(previous)
        ? previous.wasPlaying
        : _playback.playing;
    _playback.beginPreview();
    _interactiveSession = _InteractiveSeekSession(
      pauseCompleted: _pause(),
      initialPosition: _playback.currentPosition,
      wasPlaying: wasPlaying,
    );
  }

  bool updateInteractiveSeek(Duration target) {
    final session = _interactiveSession;
    if (session == null || !_isCurrent(session) || session.completion != null) {
      return false;
    }
    session.target = _normalize(target);
    _playback.setPreviewPosition(session.target);
    return true;
  }

  Future<bool> finishInteractiveSeek({bool cancelled = false}) {
    final session = _interactiveSession;
    if (session == null) {
      return Future<bool>.value(false);
    }
    return session.completion ??= _finishInteractiveSeek(session, cancelled: cancelled);
  }

  /// 切集时调用：丢弃还没结束的拖动会话。
  void invalidateInteractiveSeek() {
    _interactiveSession = null;
    _playback.endPreview();
  }

  Future<bool> _finishInteractiveSeek(
    _InteractiveSeekSession session, {
    required bool cancelled,
  }) async {
    try {
      if (!_isCurrent(session)) {
        return false;
      }
      if (cancelled) {
        // 只有预览位置动过，取消的话不需要通知内核。
        _playback.setPreviewPosition(session.initialPosition);
      }
      await session.pauseCompleted;
      if (!_isCurrent(session)) {
        return false;
      }
      if (!cancelled) {
        await seekTo(session.target);
        if (!_isCurrent(session)) {
          return false;
        }
      }
      if (!cancelled || session.wasPlaying) {
        await _play();
      }
      return _isCurrent(session);
    } finally {
      if (identical(_interactiveSession, session)) {
        _interactiveSession = null;
        // 没取消的话 seekTo 已经让界面停在目标位置，松手之后由它等内核跟上。
        _playback.endPreview();
      }
    }
  }

  Duration _normalize(Duration target) {
    var milliseconds = target.inMilliseconds;
    if (milliseconds < 0) {
      milliseconds = 0;
    }
    final duration = _playback.duration;
    if (duration > Duration.zero && milliseconds > duration.inMilliseconds) {
      milliseconds = duration.inMilliseconds;
    }
    return Duration(milliseconds: milliseconds);
  }

  bool _isCurrent(_InteractiveSeekSession session) => identical(_interactiveSession, session);
}
