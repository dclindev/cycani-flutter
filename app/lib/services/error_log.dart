// 轻量错误日志：只收 warn / error，追加写到应用支持目录，供「存储与日志」查看。
//
// 不引第三方日志库：这里只需要「落盘 + 按行读回 + 限制体积」三件事。
// 写入用 Future 串起来，避免并发 append 互相覆盖；单文件超过上限时保留最近若干行。

import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class ErrorLogStats {
  const ErrorLogStats({required this.bytes, required this.lines});

  final int bytes;
  final int lines;

  static const ErrorLogStats empty = ErrorLogStats(bytes: 0, lines: 0);
}

class ErrorLog {
  ErrorLog._();

  static final ErrorLog instance = ErrorLog._();

  static const String _dirName = 'logs';
  static const String _fileName = 'cycani_errors.log';

  /// 超过 512KB 就裁剪，只保留最近 [keepLines] 行，避免长期使用无限增长。
  static const int maxBytes = 512 * 1024;
  static const int keepLines = 1500;

  /// 解析成功后的路径。只缓存成功结果：失败若也缓存，一次临时错误会让本次运行
  /// 永久写不了日志。
  String? _resolvedPath;

  Future<String> _filePath() async {
    final String? cached = _resolvedPath;
    if (cached != null) return cached;
    return _resolvedPath = await _resolvePath();
  }

  /// 同一条消息（数字归一化后）在窗口内只写一次：
  /// 一个坏分片会刷几十行 "Failed to parse header of NALU (type N)"，
  /// 以及同一个 mpv 错误会同时从 stream.error / stream.log 各来一遍。
  static const Duration _dedupeWindow = Duration(seconds: 5);
  final Map<String, DateTime> _recent = <String, DateTime>{};

  /// 写入串行化，避免并发 append 互相覆盖。
  Future<void> _queue = Future<void>.value();

  Future<String> _resolvePath() async {
    final Directory base = await getApplicationSupportDirectory();
    final Directory dir = Directory('${base.path}/$_dirName');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return '${dir.path}/$_fileName';
  }

  void warn(String tag, Object message, {Object? error}) {
    _enqueue('W', tag, message, error: error);
  }

  void error(String tag, Object message, {Object? error, StackTrace? stack}) {
    _enqueue('E', tag, message, error: error, stack: stack);
  }

  void _enqueue(String level, String tag, Object message, {Object? error, StackTrace? stack}) {
    final DateTime now = DateTime.now();
    final String signature = _signature('$message|${error ?? ''}');
    final DateTime? last = _recent[signature];
    if (last != null && now.difference(last) < _dedupeWindow) {
      return;
    }
    _recent[signature] = now;
    if (_recent.length > 256) {
      _recent.removeWhere((_, DateTime at) => now.difference(at) >= _dedupeWindow);
    }

    final StringBuffer buffer = StringBuffer('${_timestamp(now)} [$level] $tag: $message');
    if (error != null) {
      buffer.write(' | $error');
    }
    if (stack != null) {
      final Iterable<String> frames = stack.toString().split('\n').take(8);
      for (final String frame in frames) {
        buffer.write('\n    ${frame.trim()}');
      }
    }
    final String text = buffer.toString();
    _queue = _queue.then((_) => _append(text)).catchError((Object _) {});
  }

  Future<void> _append(String text) async {
    try {
      final File file = File(await _filePath());
      await file.writeAsString('$text\n', mode: FileMode.append, flush: true);
      if (await file.length() > maxBytes) {
        await _trim(file);
      }
    } catch (_) {
      // 日志本身不能反过来把应用搞崩。
    }
  }

  Future<void> _trim(File file) async {
    try {
      final List<String> lines = await file.readAsLines();
      if (lines.length <= keepLines) return;
      final List<String> tail = lines.sublist(lines.length - keepLines);
      await file.writeAsString('${tail.join('\n')}\n', flush: true);
    } catch (_) {}
  }

  /// 按写入顺序返回全部日志行；还没有日志时返回空列表。
  Future<List<String>> readLines() async {
    await _queue;
    try {
      final File file = File(await _filePath());
      if (!await file.exists()) return const <String>[];
      final List<String> lines = await file.readAsLines();
      return lines.where((String line) => line.trim().isNotEmpty).toList();
    } catch (_) {
      return const <String>[];
    }
  }

  Future<ErrorLogStats> stats() async {
    await _queue;
    try {
      final File file = File(await _filePath());
      if (!await file.exists()) return ErrorLogStats.empty;
      final int bytes = await file.length();
      final int lines = (await file.readAsLines()).where((String line) => line.trim().isNotEmpty).length;
      return ErrorLogStats(bytes: bytes, lines: lines);
    } catch (_) {
      return ErrorLogStats.empty;
    }
  }

  Future<void> clear() {
    _queue = _queue.then((_) async {
      try {
        final File file = File(await _filePath());
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    });
    return _queue;
  }

  /// 去掉十六进制/十进制数字后再比较：dts、NALU type、端口、错误码不同但本质相同的消息归为一条。
  static String _signature(String text) => text.replaceAll(RegExp(r'0x[0-9a-fA-F]+|-?\d+'), '#');

  static String _timestamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    final String millis = time.millisecond.toString().padLeft(3, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.$millis';
  }
}
