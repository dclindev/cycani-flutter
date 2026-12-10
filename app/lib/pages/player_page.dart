// 播放页：竖屏是「16:9 视频 + 下方选集面板」，横屏或全屏时视频占满整个窗口。
// 页面本身只做三件事：排版、系统栏与横竖屏、把几个底部弹层接到面板上。
// 播放逻辑都在 lib/player/ 里：PlayerController 管播放器，VideoPageController 管站点这一侧。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import '../app_route_observer.dart';
import '../app_scope.dart';
import '../data/cover_provider.dart';
import '../data/models.dart';
import '../player/danmaku_settings_sheet.dart';
import '../player/episode_selection_panel.dart';
import '../player/episode_selector_panel.dart';
import '../player/player_controller.dart';
import '../player/player_item.dart';
import '../player/player_item_panel.dart';
import '../player/sleep_timer.dart';
import '../player/startup_cover.dart';
import '../player/video_details_sheet.dart';
import '../player/video_page_controller.dart';
import '../state/session.dart';
import '../theme.dart';
import 'login_page.dart';

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.detail,
    this.source,
    this.startSectionId,
    this.initialPosition,
    this.resumeUpdatedAt,
  });

  final AnimeDetail detail;

  /// 进入时使用的线路，默认取详情页的第一条。
  final PlaySource? source;

  /// 详情页给的续播点（服务端记录的那一集），可为空。
  final int? startSectionId;

  /// 详情页给的续播位置。
  final Duration? initialPosition;

  /// 详情页给的续播点是什么时候记的，用来和本机的续播记录比先后。可为空。
  final DateTime? resumeUpdatedAt;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final AppSettings _settings = settingsOf(context);
  late final Session _session = readSession(context);

  late final PlayerController _player;
  late final VideoPageController _page;
  late final SleepTimer _sleepTimer;

  /// 画面出来之前垫在视频区的封面。详情页刚显示过这张图，这里直接从缓存拿；
  /// 解码尺寸按屏宽算（源图常有 2912×4096，原尺寸解码一张要 ~47MB）。
  Widget? _buildStartupCover(BuildContext context) {
    final String url = widget.detail.base.coverUrl;
    if (url.isEmpty) return null;
    return StartupCover(
      cover: CoverImageProvider(
        url,
        cacheWidth: coverDecodeWidth(
          MediaQuery.sizeOf(context).width,
          MediaQuery.devicePixelRatioOf(context),
        ),
      ),
    );
  }

  /// 用户按了全屏按钮。它为 false 时如果窗口是横的，那是用户自己转的屏。
  bool _fullscreenRequested = false;

  @override
  void initState() {
    super.initState();
    // libmpv 只在真正要播放时加载：冷启动不再为 22.8MB 的 .so 付这 100–300ms。
    // 正常情况下详情页点「播放」时已经预加载过，这里是兜底（幂等）。
    MediaKit.ensureInitialized();
    _player = PlayerController(settings: _settings);
    _page = VideoPageController(
      detail: widget.detail,
      api: _session.api,
      settings: _settings,
      player: _player,
      source: widget.source,
      hintSectionId: widget.startSectionId,
      hintProgressSeconds: widget.initialPosition?.inSeconds,
      hintUpdatedAt: widget.resumeUpdatedAt,
    );
    _page.onToast = _toast;
    _sleepTimer = SleepTimer(onExpired: _onSleepTimerExpired);
    // 播放页允许横竖屏切换（app 其它页面是竖屏锁定的）。
    unawaited(_setOrientations(const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
    unawaited(_page.load());
    unawaited(_page.loadFavorite());
  }

  @override
  void dispose() {
    // 顺序有讲究：先把进度记完，再停播放器。
    _page.dispose();
    _player.dispose();
    _sleepTimer.dispose();
    // 回到 app 默认的竖屏。
    unawaited(_setOrientations(const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]));
    super.dispose();
  }

  /// 视频是否占满整个窗口：按了全屏，或者窗口本身是横的。
  bool get _fillsWindow =>
      _fullscreenRequested || MediaQuery.orientationOf(context) == Orientation.landscape;

  Future<void> _setOrientations(List<DeviceOrientation> orientations) {
    return SystemChrome.setPreferredOrientations(orientations).catchError((Object _) {});
  }

  Future<void> _toggleFullscreen() async {
    final bool enter = !_fillsWindow;
    setState(() => _fullscreenRequested = enter);
    // 进入全屏锁横屏，退出锁回竖屏。用户自己转横屏时按钮也显示成「退出」，
    // 按一下同样回到竖屏；之后本页不再跟随重力感应，再点全屏即可重新锁横屏。
    await _setOrientations(
      enter
          ? const <DeviceOrientation>[DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : const <DeviceOrientation>[DeviceOrientation.portraitUp],
    );
  }

  void _onBackPressed() {
    if (_fillsWindow) {
      // 横屏 / 全屏时先退回竖屏，再按一次才离开。
      unawaited(_toggleFullscreen());
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _onSleepTimerExpired() {
    if (_player.playback.playing) {
      unawaited(_player.pauseInBackground());
    }
    _toast('定时时间到，已暂停播放');
  }

  void _toast(String message) {
    if (!mounted) {
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          width: math.min(360, MediaQuery.sizeOf(context).width - 32),
          duration: const Duration(seconds: 2),
          content: Text(message),
        ),
      );
  }

  Future<void> _openLogin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (BuildContext _) => const LoginPage()),
    );
    if (!mounted || !_session.isLoggedIn) {
      return;
    }
    unawaited(_page.retry());
  }

  Future<void> _pickSource() async {
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                '选择播放线路',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            for (final PlaySource source in widget.detail.sources)
              ListTile(
                leading: const Icon(Icons.alt_route_rounded),
                title: Text(source.title),
                subtitle: source.count > 0 ? Text('${source.count} 集') : null,
                trailing: source.code == _page.source?.code ? const Icon(Icons.check_rounded) : null,
                onTap: () => Navigator.of(context).pop(source.code),
              ),
          ],
        ),
      ),
    );
    if (picked == null || picked == _page.source?.code || !mounted) {
      return;
    }
    unawaited(_page.switchSource(picked));
  }

  /// 全屏底栏的「选集」：右侧抽屉面板。弹出后 3 秒把播放器控件收掉，画面保持干净。
  Future<void> _showEpisodes() async {
    _player.panel.requestHideControls();
    final Size size = MediaQuery.sizeOf(context);
    final bool landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final double width = math.min(size.width * (landscape ? 0.42 : 0.88), 480.0);
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '选集',
      barrierColor: Colors.black.withValues(alpha: 0.28),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (BuildContext dialogContext, Animation<double> animation, Animation<double> secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: width,
            height: double.infinity,
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(24)),
              child: ListenableBuilder(
                listenable: _page,
                builder: (BuildContext context, Widget? _) => EpisodeSelectorPanel(
                  sections: _page.sections,
                  selectedIndex: _page.selectedIndex,
                  sourceTitle: _page.source?.title ?? '',
                  sourceCount: widget.detail.sources.length,
                  onEpisodeSelected: (int index) {
                    Navigator.of(dialogContext).pop();
                    unawaited(_page.changeEpisode(index));
                  },
                  onSourceSelected: widget.detail.sources.length > 1
                      ? () {
                          Navigator.of(dialogContext).pop();
                          unawaited(_pickSource());
                        }
                      : null,
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
        final CurvedAnimation curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero).animate(curved),
          child: child,
        );
      },
    );
  }

  void _copyWebLink() {
    unawaited(Clipboard.setData(ClipboardData(text: _page.webUrl)));
    _toast('网页版地址已复制');
  }

  @override
  Widget build(BuildContext context) {
    final bool fills = _fillsWindow;
    final ThemeData theme = Theme.of(context);
    final bool isDark = theme.brightness == Brightness.dark;
    // 主题跟 app 走：动态配色、浅色 / 深色、OLED 都和其它页面完全一致。
    // 视频画面和浮层控件自己铺黑底，不靠主题压暗。
    return _SystemBarsMode(
      fillsWindow: fills,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // 状态栏 / 导航栏露出来的是页面底色，图标明暗跟主题走。
        value: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        ),
        child: PopScope(
          // 横屏 / 全屏时返回键先退回竖屏，由 _onBackPressed 接管。
          canPop: !fills,
          onPopInvokedWithResult: (bool didPop, Object? _) {
            if (!didPop) {
              _onBackPressed();
              return;
            }
            // 页面开始退场：立刻暂停并把进度记下来，退场动画那零点几秒里不再出声。
            unawaited(_player.pauseInBackground());
          },
          child: Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            body: SafeArea(
              top: !fills,
              bottom: !fills,
              left: !fills,
              right: !fills,
              child: PlayerPageBody(
                fillsWindow: fills,
                stage: _buildPlayer(fills: fills),
                sidePanel: ListenableBuilder(
                  listenable: _page,
                  builder: (BuildContext context, Widget? _) => EpisodeSelectionPanel(
                    title: widget.detail.base.title,
                    sections: _page.sections,
                    sources: widget.detail.sources,
                    sourceCode: _page.source?.code,
                    selectedIndex: _page.selectedIndex,
                    onEpisodeSelected: (int index) => unawaited(_page.changeEpisode(index)),
                    onSourceSelected: () => unawaited(_pickSource()),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayer({required bool fills}) {
    final PlayerPanelActions actions = PlayerPanelActions(
      onBackPressed: _onBackPressed,
      onToggleFullscreen: () => unawaited(_toggleFullscreen()),
      isFullscreen: fills,
      onShowDanmakuSettings: () => unawaited(
        showDanmakuSettingsSheet(context, settings: _settings, playerController: _player),
      ),
      onShowDetails: () => unawaited(
        showVideoDetailsSheet(context, playerController: _player, pageController: _page),
      ),
      onCopyLink: _copyWebLink,
      sleepTimer: _sleepTimer,
      onSwitchSource: widget.detail.sources.length > 1 ? () => unawaited(_pickSource()) : null,
      onShowEpisodes: () => unawaited(_showEpisodes()),
    );
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        // 舞台常驻：换集、转屏都不卸载，画面层不会因为重建而闪一下。
        PlayerItem(
          playerController: _player,
          pageController: _page,
          actions: actions,
          fillsWindow: fills,
          placeholder: _buildStartupCover(context),
        ),
        _StatusLayer(
          page: _page,
          player: _player,
          onRetry: () => unawaited(_page.retry()),
          onLogin: () => unawaited(_openLogin()),
          onSwitchSource: widget.detail.sources.length > 1 ? () => unawaited(_pickSource()) : null,
        ),
      ],
    );
  }
}

/// 播放页的排版：竖屏是「16:9 舞台 + 下方选集」，占满窗口时只有舞台。
///
/// 两种排版下 [stage] 和 [sidePanel] 在控件树里的位置是固定的，变的只是各自的约束。
/// 这样转屏时舞台不会被卸载重建——画面层一重建就会黑一下，弹幕也得重新铺。
class PlayerPageBody extends StatelessWidget {
  const PlayerPageBody({
    super.key,
    required this.fillsWindow,
    required this.stage,
    required this.sidePanel,
  });

  final bool fillsWindow;

  /// 播放器舞台，见 [PlayerItem]。
  final Widget stage;

  /// 竖屏时放在舞台下面的选集面板。
  final Widget sidePanel;

  @override
  Widget build(BuildContext context) {
    return Column(
      // 横向拉满：占满窗口时舞台不能因为 16:9 的比例而变窄。
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 竖屏：不占弹性、按 16:9 定高；占满窗口：吃掉全部高度（约束是紧的，比例不生效）。
        Flexible(
          flex: fillsWindow ? 1 : 0,
          fit: fillsWindow ? FlexFit.tight : FlexFit.loose,
          child: AspectRatio(aspectRatio: 16 / 9, child: stage),
        ),
        Flexible(
          flex: fillsWindow ? 0 : 1,
          fit: fillsWindow ? FlexFit.loose : FlexFit.tight,
          child: fillsWindow ? const SizedBox.shrink() : sidePanel,
        ),
      ],
    );
  }
}

/// 盖在舞台上的状态层：打不开时给原因和按钮。加载中不归它管——那段时间视频区垫着封面，
/// 转圈在 PlayerItem 里。平时什么都不画。
class _StatusLayer extends StatelessWidget {
  const _StatusLayer({
    required this.page,
    required this.player,
    required this.onRetry,
    required this.onLogin,
    required this.onSwitchSource,
  });

  final VideoPageController page;
  final PlayerController player;
  final VoidCallback onRetry;
  final VoidCallback onLogin;
  final VoidCallback? onSwitchSource;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[page, player.playback]),
      builder: (BuildContext context, Widget? _) {
        // 站点这一侧的错误（没登录、取不到地址）优先于内核的加载失败。
        final String? error = page.errorMessage ?? player.playback.failure;
        if (error != null) {
          return _ErrorView(
            message: error,
            needLogin: page.needLogin,
            onRetry: onRetry,
            onLogin: onLogin,
            onSwitchSource: onSwitchSource,
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({
    required this.message,
    required this.needLogin,
    required this.onRetry,
    required this.onLogin,
    required this.onSwitchSource,
  });

  final String message;
  final bool needLogin;
  final VoidCallback onRetry;
  final VoidCallback onLogin;
  final VoidCallback? onSwitchSource;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 40),
              const SizedBox(height: 10),
              const Text(
                '暂时无法播放',
                style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (needLogin)
                    FilledButton.tonalIcon(
                      onPressed: onLogin,
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('登录后观看'),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('重试'),
                    ),
                  if (onSwitchSource != null)
                    FilledButton.tonalIcon(
                      onPressed: onSwitchSource,
                      icon: const Icon(Icons.alt_route_rounded, size: 18),
                      label: const Text('切换线路'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 横屏 / 全屏时隐藏状态栏和导航栏。
/// 上面盖了别的路由（登录页、底部弹层）或者页面退出时恢复，免得把系统栏的状态带给别的页面。
class _SystemBarsMode extends StatefulWidget {
  const _SystemBarsMode({required this.fillsWindow, required this.child});

  final bool fillsWindow;
  final Widget child;

  @override
  State<_SystemBarsMode> createState() => _SystemBarsModeState();
}

class _SystemBarsModeState extends State<_SystemBarsMode> {
  SystemUiMode? _applied;

  @override
  void initState() {
    super.initState();
    AppRouteObserver.instance.topRoute.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SystemBarsMode oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (!mounted) {
      return;
    }
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route == null) {
      return;
    }
    // 只有被「整页路由」（如登录页）盖住时才恢复系统栏；弹窗 / 底部弹层不算，
    // 否则在播放器里打开超分弹窗、弹幕设置时状态栏会突然冒出来。
    final Route<dynamic>? top = AppRouteObserver.instance.topRoute.value;
    final bool coveredByPage = top != null && !identical(top, route) && top is PageRoute;
    final SystemUiMode mode =
        widget.fillsWindow && !coveredByPage ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge;
    if (mode == _applied) {
      return;
    }
    _applied = mode;
    unawaited(SystemChrome.setEnabledSystemUIMode(mode).catchError((Object _) {}));
  }

  @override
  void dispose() {
    AppRouteObserver.instance.topRoute.removeListener(_sync);
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
