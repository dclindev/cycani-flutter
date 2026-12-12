// 主题：与站点视觉对齐（品牌色 #E97F84 / #B9A1F0，深色底 0 0% 7%）。
// 支持两套取色：Material You 动态取色（dynamic_color，跟随系统壁纸 / 强调色，安卓 12+），
// 关掉时回落到下面的多套种子色。

import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_route_observer.dart';
import 'player/player_models.dart';
import 'player/video_enhance.dart';

const Color kBrandColor = Color(0xFFE97F84);
const Color kBrandAccent = Color(0xFFB9A1F0);

/// 一个带默认值的持久化设置项。
class _Pref<T> {
  const _Pref(this.key, this.defaultValue);

  final String key;
  final T defaultValue;
}

class SeedOption {
  final String id;
  final String label;
  final Color color;

  const SeedOption(this.id, this.label, this.color);
}

/// 系统动态强调色（Material You）。拿到才说明平台支持动态取色（安卓 12+）。
/// 由 [CycThemeBuilder] 在启动时填，外观设置页据此启停「动态配色」开关。
final ValueNotifier<Color?> dynamicAccentColor = ValueNotifier<Color?>(null);

const List<SeedOption> kSeedOptions = <SeedOption>[
  SeedOption('brand', '次元樱粉', kBrandColor),
  SeedOption('violet', '次元紫', kBrandAccent),
  SeedOption('indigo', '靛蓝', Color(0xFF4F6BED)),
  SeedOption('mint', '青柠', Color(0xFF3FAE7C)),
];

/// 当前生效的种子色：开了动态配色且系统给到了强调色，就用系统色，否则用设置里的配色方案。
Color effectiveSeedColor(AppSettings settings) {
  final Color? accent = dynamicAccentColor.value;
  return settings.dynamicColor && accent != null ? accent : settings.seed.color;
}

/// 压在视频黑底上的控件用的强调色。
///
/// 播放页跟随 app 主题后，浅色主题的 primary 是深色，放在黑色浮层上几乎看不见；
/// 浅色下提亮一半多，深色下直接用 primary。
Color videoOverlayAccent(ColorScheme colors) => colors.brightness == Brightness.dark
    ? colors.primary
    : Color.lerp(colors.primary, Colors.white, 0.55)!;

class AppSettings extends ChangeNotifier {
  static const _kMode = 'cyc.themeMode';
  static const _kSeed = 'cyc.seedColor';
  static const _kDynamic = 'cyc.dynamicColor';
  static const _kOled = 'cyc.oledDark';
  static const _kSpeed = 'cyc.defaultSpeed';
  static const _kAutoNext = 'cyc.autoNext';
  static const _kDanmaku = 'cyc.danmakuOn';
  static const _kSuperRes = 'cyc.player.superResolution';
  static const _kSuperResShader = 'cyc.player.superResolutionShader';
  static const _kHwdecEnabled = 'cyc.player.hwdecEnabled';
  static const _kHardwareDecoder = 'cyc.player.hardwareDecoder';
  static const _kVideoRenderer = 'cyc.player.videoRenderer';
  static const _kLowLatencyAudio = 'cyc.player.lowLatencyAudio';

  ThemeMode _mode = ThemeMode.system;
  String _seedId = 'brand';
  bool _dynamicColor = false;
  bool _oledDark = false;
  double _defaultSpeed = 1.0;
  bool _autoNext = true;
  bool _danmakuOn = true;
  SuperResolutionMode _superResolution = SuperResolutionMode.off;
  // 默认用计算着色器：跑在 gpu-next 的 compute 单元更省更快；若渲染器是 gpu 会自动退回片元。
  SuperResolutionShader _superResolutionShader = SuperResolutionShader.compute;
  bool _hwdecEnabled = true;
  String _hardwareDecoder = 'auto-safe';
  String _videoRenderer = 'auto';
  /// 默认 AudioTrack（兼容性优先），与 [load] 里的默认值保持一致；
  /// 打开后用 OpenSLES 换更低的延迟。
  bool _lowLatencyAudio = false;

  ThemeMode get mode => _mode;

  /// 超分辨率档位（Anime4K）。
  SuperResolutionMode get superResolution => _superResolution;

  /// 超分着色器类型（片段 / 计算）。
  SuperResolutionShader get superResolutionShader => _superResolutionShader;

  /// 是否启用硬件解码（关掉用软解，最稳但最耗电）。
  bool get hwdecEnabled => _hwdecEnabled;

  /// 硬件解码器（auto-safe / auto-copy / mediacodec-copy）。
  String get hardwareDecoder => _hardwareDecoder;

  /// 视频渲染器（auto / gpu / gpu-next / mediacodec_embed）。
  String get videoRenderer => _videoRenderer;

  /// 低延迟音频：开 = OpenSLES，关 = AudioTrack。
  bool get lowLatencyAudio => _lowLatencyAudio;
  String get seedId => _seedId;

  /// 是否跟随系统动态取色（Material You）。系统不支持时由主题构建自动回落。
  bool get dynamicColor => _dynamicColor;

  /// 深色模式下是否用纯黑背景（OLED 省电）。
  bool get oledDark => _oledDark;

  double get defaultSpeed => _defaultSpeed;
  bool get autoNext => _autoNext;
  bool get danmakuOn => _danmakuOn;

  SeedOption get seed => kSeedOptions.firstWhere(
        (option) => option.id == _seedId,
        orElse: () => kSeedOptions.first,
      );

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _mode = switch (prefs.getString(_kMode)) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      _ => ThemeMode.system,
    };
    _seedId = prefs.getString(_kSeed) ?? 'brand';
    _dynamicColor = prefs.getBool(_kDynamic) ?? false;
    _oledDark = prefs.getBool(_kOled) ?? false;
    _defaultSpeed = prefs.getDouble(_kSpeed) ?? 1.0;
    _autoNext = prefs.getBool(_kAutoNext) ?? true;
    _danmakuOn = prefs.getBool(_kDanmaku) ?? true;
    _superResolution = SuperResolutionMode.fromStorageValue(prefs.getInt(_kSuperRes));
    // 没存过时默认 compute（用户显式选过片元则沿用片元）。
    _superResolutionShader = SuperResolutionShader.fromStorageValue(
      prefs.getInt(_kSuperResShader) ?? SuperResolutionShader.compute.storageValue,
    );
    _hwdecEnabled = prefs.getBool(_kHwdecEnabled) ?? true;
    _hardwareDecoder = prefs.getString(_kHardwareDecoder) ?? 'auto-safe';
    _videoRenderer = prefs.getString(_kVideoRenderer) ?? 'auto';
    // 官方 App 用 `ao=audiotrack,opensles`：优先 AudioTrack，失败再回退 OpenSLES。
    // AudioTrack 初始化比 OpenSLES 快，起播更稳；需要更低延时的用户可手动打开。
    _lowLatencyAudio = prefs.getBool(_kLowLatencyAudio) ?? false;
    for (final _Pref<dynamic> pref in _playerPrefs) {
      switch (pref.defaultValue) {
        case bool _:
          _player[pref.key] = prefs.getBool(pref.key) ?? pref.defaultValue;
        case int _:
          _player[pref.key] = prefs.getInt(pref.key) ?? pref.defaultValue;
        case double _:
          _player[pref.key] = prefs.getDouble(pref.key) ?? pref.defaultValue;
      }
    }
    notifyListeners();
  }

  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMode, switch (mode) {
      ThemeMode.dark => 'dark',
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
    });
  }

  Future<void> setSeed(String id) async {
    _seedId = id;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSeed, id);
  }

  Future<void> setDynamicColor(bool value) async {
    _dynamicColor = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDynamic, value);
  }

  Future<void> setOledDark(bool value) async {
    _oledDark = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOled, value);
  }

  Future<void> setDefaultSpeed(double speed) async {
    _defaultSpeed = speed;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kSpeed, speed);
  }

  Future<void> setAutoNext(bool value) async {
    _autoNext = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAutoNext, value);
  }

  Future<void> setDanmakuOn(bool value) async {
    _danmakuOn = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDanmaku, value);
  }

  Future<void> setSuperResolution(SuperResolutionMode value) async {
    _superResolution = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kSuperRes, value.storageValue);
  }

  Future<void> setSuperResolutionShader(SuperResolutionShader value) async {
    _superResolutionShader = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kSuperResShader, value.storageValue);
  }

  Future<void> setHwdecEnabled(bool value) async {
    _hwdecEnabled = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHwdecEnabled, value);
  }

  Future<void> setHardwareDecoder(String value) async {
    _hardwareDecoder = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHardwareDecoder, value);
  }

  Future<void> setVideoRenderer(String value) async {
    _videoRenderer = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kVideoRenderer, value);
  }

  Future<void> setLowLatencyAudio(bool value) async {
    _lowLatencyAudio = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kLowLatencyAudio, value);
  }

  // ---- 播放器（Kazumi 的同名设置）。改动会立刻作用到正在播放的播放器上。 ----

  static const _Pref<int> _kAspectRatio = _Pref<int>('cyc.player.aspectRatio', 1);
  static const _Pref<int> _kSkipSeconds = _Pref<int>('cyc.player.skipSeconds', 80);
  static const _Pref<double> _kLongPressSpeed = _Pref<double>('cyc.player.longPressSpeed', 2.0);
  static const _Pref<double> _kDanmakuFontSize = _Pref<double>('cyc.danmaku.fontSize', 18);
  static const _Pref<double> _kDanmakuOpacity = _Pref<double>('cyc.danmaku.opacity', 1);
  static const _Pref<double> _kDanmakuArea = _Pref<double>('cyc.danmaku.area', 1);
  static const _Pref<double> _kDanmakuDuration = _Pref<double>('cyc.danmaku.duration', 10);
  static const _Pref<double> _kDanmakuLineHeight = _Pref<double>('cyc.danmaku.lineHeight', 1.6);
  static const _Pref<bool> _kDanmakuBorder = _Pref<bool>('cyc.danmaku.border', true);
  static const _Pref<bool> _kDanmakuTop = _Pref<bool>('cyc.danmaku.top', true);
  static const _Pref<bool> _kDanmakuScroll = _Pref<bool>('cyc.danmaku.scroll', true);
  static const _Pref<bool> _kDanmakuBottom = _Pref<bool>('cyc.danmaku.bottom', false);
  static const _Pref<bool> _kDanmakuFollowSpeed = _Pref<bool>('cyc.danmaku.followSpeed', false);

  static const List<_Pref<dynamic>> _playerPrefs = <_Pref<dynamic>>[
    _kAspectRatio,
    _kSkipSeconds,
    _kLongPressSpeed,
    _kDanmakuFontSize,
    _kDanmakuOpacity,
    _kDanmakuArea,
    _kDanmakuDuration,
    _kDanmakuLineHeight,
    _kDanmakuBorder,
    _kDanmakuTop,
    _kDanmakuScroll,
    _kDanmakuBottom,
    _kDanmakuFollowSpeed,
  ];

  final Map<String, Object> _player = <String, Object>{};

  T _get<T extends Object>(_Pref<T> pref) => (_player[pref.key] as T?) ?? pref.defaultValue;

  Future<void> _put<T extends Object>(_Pref<T> pref, T value) async {
    _player[pref.key] = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    switch (value) {
      case final bool boolean:
        await prefs.setBool(pref.key, boolean);
      case final int integer:
        await prefs.setInt(pref.key, integer);
      case final double decimal:
        await prefs.setDouble(pref.key, decimal);
    }
  }

  PlayerAspectRatio get aspectRatio => PlayerAspectRatio.fromStorageValue(_get(_kAspectRatio));
  Future<void> setAspectRatio(PlayerAspectRatio mode) => _put(_kAspectRatio, mode.storageValue);

  /// 「跳过片头」按钮一次快进多少秒。
  int get skipSeconds => _get(_kSkipSeconds);
  Future<void> setSkipSeconds(int seconds) => _put(_kSkipSeconds, seconds);

  /// 长按画面时的临时倍速。
  double get longPressSpeed => _get(_kLongPressSpeed);
  Future<void> setLongPressSpeed(double speed) => _put(_kLongPressSpeed, speed);

  double get danmakuFontSize => _get(_kDanmakuFontSize);
  Future<void> setDanmakuFontSize(double value) => _put(_kDanmakuFontSize, value);

  double get danmakuOpacity => _get(_kDanmakuOpacity);
  Future<void> setDanmakuOpacity(double value) => _put(_kDanmakuOpacity, value);

  double get danmakuArea => _get(_kDanmakuArea);
  Future<void> setDanmakuArea(double value) => _put(_kDanmakuArea, value);

  /// 弹幕飞过屏幕用的秒数（1 倍速下）。
  double get danmakuDuration => _get(_kDanmakuDuration);
  Future<void> setDanmakuDuration(double value) => _put(_kDanmakuDuration, value);

  double get danmakuLineHeight => _get(_kDanmakuLineHeight);
  Future<void> setDanmakuLineHeight(double value) => _put(_kDanmakuLineHeight, value);

  bool get danmakuBorder => _get(_kDanmakuBorder);
  Future<void> setDanmakuBorder(bool value) => _put(_kDanmakuBorder, value);

  bool get danmakuTop => _get(_kDanmakuTop);
  Future<void> setDanmakuTop(bool value) => _put(_kDanmakuTop, value);

  bool get danmakuScroll => _get(_kDanmakuScroll);
  Future<void> setDanmakuScroll(bool value) => _put(_kDanmakuScroll, value);

  bool get danmakuBottom => _get(_kDanmakuBottom);
  Future<void> setDanmakuBottom(bool value) => _put(_kDanmakuBottom, value);

  /// 开启后弹幕飞行时长跟着倍速缩短。
  bool get danmakuFollowSpeed => _get(_kDanmakuFollowSpeed);
  Future<void> setDanmakuFollowSpeed(bool value) => _put(_kDanmakuFollowSpeed, value);
}

/// 构建主题。[scheme] 给了就直接用（动态取色拿到的系统色板），否则按 [seed] 生成。
/// [oledDark] 为真且是深色时，背景和导航栏用纯黑。
ThemeData buildCycTheme(
  Brightness brightness, {
  Color seed = kBrandColor,
  ColorScheme? scheme,
  bool oledDark = false,
}) {
  final s = scheme ?? ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  final bool dark = brightness == Brightness.dark;
  final base = ThemeData(useMaterial3: true, colorScheme: s, brightness: brightness);
  return base.copyWith(
    scaffoldBackgroundColor: dark ? (oledDark ? Colors.black : const Color(0xFF121212)) : null,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      backgroundColor: dark ? (oledDark ? Colors.black : const Color(0xFF18181A)) : s.surfaceContainerLow,
      indicatorColor: s.primaryContainer,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
      },
    ),
  );
}

class CycThemeBuilder extends StatefulWidget {
  final AppSettings settings;
  final Widget child;

  const CycThemeBuilder({super.key, required this.settings, required this.child});

  @override
  State<CycThemeBuilder> createState() => _CycThemeBuilderState();
}

class _CycThemeBuilderState extends State<CycThemeBuilder> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAccent();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 系统里换了强调色不会通知 app，回前台时重新读一次色板，不然要杀进程重开才生效。
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadAccent());
    }
  }

  /// 从系统的 Material You 色板里取主色当种子。
  ///
  /// 注意两点：dynamic_color 2.1.0 的安卓端只实现了 `getCorePalette`（`getAccentColor`
  /// 是 macOS/Windows/Linux 才有的，安卓调用会 notImplemented），所以这里必须用 CorePalette；
  /// 而它给的是整份 material_ui ColorScheme，和 Flutter 自带 ColorScheme 是两套类型，
  /// 因此只取一个 `Color`（dart:ui），再交给 `ColorScheme.fromSeed`，避开类型冲突。
  Future<void> _loadAccent() async {
    Color? accent;
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (palette != null) {
        accent = Color(palette.primary.get(40));
      }
    } catch (_) {}
    if (!mounted) return;
    dynamicAccentColor.value = accent;
    // 强调色是异步拿到的，拿到后重建一次让 [effectiveSeedColor] 生效。
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.settings,
      builder: (context, _) {
        final AppSettings settings = widget.settings;
        final Color seed = effectiveSeedColor(settings);
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: '次元城动画',
          navigatorObservers: <NavigatorObserver>[AppRouteObserver.instance],
          themeMode: settings.mode,
          theme: buildCycTheme(Brightness.light, seed: seed),
          darkTheme: buildCycTheme(Brightness.dark, seed: seed, oledDark: settings.oledDark),
          home: widget.child,
        );
      },
    );
  }
}
