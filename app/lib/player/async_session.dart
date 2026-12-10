// 可被「后来的请求」作废的异步会话，以及串行队列。
// 移植自 Kazumi（utils/async_session.dart、utils/async_serial_queue.dart）。

import 'dart:async';

/// 「只有最后一次算数」的异步操作的所有者。
/// 每次 [begin] 拿到一个会话，再 [begin] 会让上一个过期；
/// 切集、切线路这类操作靠它在每个 await 之后判断自己是否已经作废。
final class AsyncSessionOwner {
  int _version = 0;
  bool _closed = false;

  bool get isClosed => _closed;

  AsyncSession begin() {
    if (_closed) {
      throw StateError('Cannot begin a session after the owner is closed.');
    }
    return AsyncSession._(this, ++_version);
  }

  /// 作废当前会话，所有者之后还能继续用。
  void cancel() {
    if (!_closed) {
      _version++;
    }
  }

  /// 永久关闭，之后不能再 [begin]。
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _version++;
  }

  bool _owns(AsyncSession session) {
    return !_closed && identical(session._owner, this) && session._version == _version;
  }
}

final class AsyncSession {
  const AsyncSession._(this._owner, this._version);

  final AsyncSessionOwner _owner;
  final int _version;

  bool get isActive => _owner._owns(this);

  bool get isStale => !isActive;
}

/// 按提交顺序一次跑一个异步操作。
/// 进度上报用它排队，保证服务端收到的是先后有序的请求。
class AsyncSerialQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final previous = _tail;
    final completer = Completer<T>();
    _tail = () async {
      try {
        await previous;
      } catch (_) {}
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    }();
    return completer.future;
  }
}
