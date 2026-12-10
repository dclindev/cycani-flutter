// 错误日志查看页：播放器 / 网络 / 未捕获异常写入的 warn、error 都会在这里按时间列出。
//
// 只读文件，不做过滤；最新一条在底部，进入时自动滚到底部，方便看刚发生的问题。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/error_log.dart';
import '../widgets/common.dart';
import '../widgets/loading_indicator.dart';

class ErrorLogPage extends StatefulWidget {
  const ErrorLogPage({super.key});

  @override
  State<ErrorLogPage> createState() => _ErrorLogPageState();
}

class _ErrorLogPageState extends State<ErrorLogPage> {
  final ScrollController _scrollController = ScrollController();
  List<String> _lines = const <String>[];
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final List<String> lines = await ErrorLog.instance.readLines();
      if (!mounted) return;
      setState(() {
        _lines = lines;
        _loading = false;
      });
      _scrollToBottom();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _copyAll() async {
    if (_lines.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: _lines.join('\n')));
    if (!mounted) return;
    _toast('错误日志已复制');
  }

  Future<void> _clear() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('清空错误日志'),
        content: const Text('删除已记录的错误日志，不影响缓存和设置。'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton.tonal(onPressed: () => Navigator.of(context).pop(true), child: const Text('清空')),
        ],
      ),
    );
    if (ok != true) return;
    await ErrorLog.instance.clear();
    if (!mounted) return;
    await _load();
    if (mounted) _toast('错误日志已清空');
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('错误日志'),
        actions: <Widget>[
          IconButton(
            tooltip: '复制全部',
            onPressed: _lines.isEmpty ? null : _copyAll,
            icon: const Icon(Icons.copy_all_rounded),
          ),
          IconButton(
            tooltip: '清空',
            onPressed: _lines.isEmpty ? null : _clear,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: _body(theme),
    );
  }

  Widget _body(ThemeData theme) {
    if (_loading) {
      return const Center(child: LoadingIndicator(size: 44));
    }
    if (_failed) {
      return ErrorView(message: '读取错误日志失败', onRetry: _load);
    }
    if (_lines.isEmpty) {
      return const EmptyView(message: '暂无错误日志', icon: Icons.receipt_long_outlined);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        itemCount: _lines.length,
        itemBuilder: (BuildContext context, int index) {
          final String line = _lines[index];
          final Color color = line.contains(' [E] ')
              ? theme.colorScheme.error
              : line.contains(' [W] ')
                  ? theme.colorScheme.tertiary
                  : theme.colorScheme.onSurface;
          return Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: SelectableText(
              line,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.35,
                color: color,
              ),
            ),
          );
        },
      ),
    );
  }
}
