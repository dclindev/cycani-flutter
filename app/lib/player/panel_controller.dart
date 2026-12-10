// 播放器界面的状态，对应 Kazumi 的 PlayerPanelController（mobx 换成 ChangeNotifier）。
// 它和播放状态是两回事：这里只描述「界面现在长什么样」——面板显隐、HUD、手势进行到哪一步。

import 'package:flutter/foundation.dart';

import 'player_models.dart';

class PlayerPanelController extends ChangeNotifier {
  bool _disposed = false;

  PlayerAspectRatio _aspectRatioMode = PlayerAspectRatio.automatic;

  /// 视频画面比例
  PlayerAspectRatio get aspectRatioMode => _aspectRatioMode;
  set aspectRatioMode(PlayerAspectRatio value) {
    if (_aspectRatioMode == value) return;
    _aspectRatioMode = value;
    _notify();
  }

  double _brightness = 0;

  /// 当前屏幕亮度，0–1
  double get brightness => _brightness;
  set brightness(double value) {
    if (_brightness == value) return;
    _brightness = value;
    _notify();
  }

  bool _lockPanel = false;

  /// 锁定后隐藏全部控件并禁用手势
  bool get lockPanel => _lockPanel;
  set lockPanel(bool value) {
    if (_lockPanel == value) return;
    _lockPanel = value;
    _notify();
  }

  bool _showVideoController = true;
  bool get showVideoController => _showVideoController;
  set showVideoController(bool value) {
    if (_showVideoController == value) return;
    _showVideoController = value;
    _notify();
  }

  bool _showSeekTime = false;
  bool get showSeekTime => _showSeekTime;
  set showSeekTime(bool value) {
    if (_showSeekTime == value) return;
    _showSeekTime = value;
    _notify();
  }

  bool _seekCancelPending = false;
  bool get seekCancelPending => _seekCancelPending;
  set seekCancelPending(bool value) {
    if (_seekCancelPending == value) return;
    _seekCancelPending = value;
    _notify();
  }

  bool _showBrightness = false;
  bool get showBrightness => _showBrightness;
  set showBrightness(bool value) {
    if (_showBrightness == value) return;
    _showBrightness = value;
    _notify();
  }

  bool _showVolume = false;
  bool get showVolume => _showVolume;
  set showVolume(bool value) {
    if (_showVolume == value) return;
    _showVolume = value;
    _notify();
  }

  bool _showPlaySpeed = false;
  bool get showPlaySpeed => _showPlaySpeed;
  set showPlaySpeed(bool value) {
    if (_showPlaySpeed == value) return;
    _showPlaySpeed = value;
    _notify();
  }

  bool _brightnessSeeking = false;
  bool get brightnessSeeking => _brightnessSeeking;
  set brightnessSeeking(bool value) {
    if (_brightnessSeeking == value) return;
    _brightnessSeeking = value;
    _notify();
  }

  bool _volumeSeeking = false;
  bool get volumeSeeking => _volumeSeeking;
  set volumeSeeking(bool value) {
    if (_volumeSeeking == value) return;
    _volumeSeeking = value;
    _notify();
  }

  /// 1 快进、-1 快退、0 未知
  int _seekDirection = 0;
  int get seekDirection => _seekDirection;
  set seekDirection(int value) {
    if (_seekDirection == value) return;
    _seekDirection = value;
    _notify();
  }

  int _hideControlsRequest = 0;

  /// 选集等面板弹出时请求隐藏播放器控件；PlayerItem 监听后 3 秒执行。
  int get hideControlsRequest => _hideControlsRequest;
  void requestHideControls() {
    _hideControlsRequest++;
    _notify();
  }

  bool _canHidePlayerPanel = true;

  /// false 表示有菜单打开、进度条正被拖着，这时面板不能自动隐藏
  bool get canHidePlayerPanel => _canHidePlayerPanel;
  set canHidePlayerPanel(bool value) {
    if (_canHidePlayerPanel == value) return;
    _canHidePlayerPanel = value;
    _notify();
  }

  /// 页面退出或切回竖屏时清回初始状态，只通知一次。
  void reset() {
    _lockPanel = false;
    _showVideoController = true;
    _showSeekTime = false;
    _seekCancelPending = false;
    _showBrightness = false;
    _showVolume = false;
    _showPlaySpeed = false;
    _brightnessSeeking = false;
    _volumeSeeking = false;
    _seekDirection = 0;
    _canHidePlayerPanel = true;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// 播放器舞台的销毁顺序不保证在控制器之前，销毁之后再改界面状态就静默忽略。
  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }
}
