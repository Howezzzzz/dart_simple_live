import 'dart:async';
import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:window_manager/window_manager.dart';

class WindowService extends GetxService {
  static WindowService get instance => Get.find<WindowService>();

  List<int> _windows = []; // new window->add window.id
  int? _windowId;

  static final Window mainWindow = WindowManager.instance.getCurrent()!;

  bool isPIP = false;
  bool isMaxAuto = false;
  bool isMaxState = false;

  /// Windows 自绘标题栏：全屏 / 小窗时为 true（隐藏自绘栏）。
  final RxBool titleBarHidden = false.obs;

  /// 当前窗口是否最大化（自绘标题栏按钮图标用）。
  final RxBool isWindowMaximized = false.obs;

  // because moved and resize return data always, so timer need
  static const _eDuration = Duration(milliseconds: 200);
  Timer? _moveTimer;
  Timer? _resizeTimer;

  WindowService();

  Future<void> init() async {
    isMaxAuto = AppSettingsController.instance.windowMaxAuto.value;
    isMaxState = AppSettingsController.instance.windowMaxState.value;
    final width = LocalStorageService.instance.getValue(LocalStorageService.kWindowWidth, 1280.0);
    final height = LocalStorageService.instance.getValue(LocalStorageService.kWindowHeight, 720.0);
    final x = LocalStorageService.instance.getValue(LocalStorageService.kWindowX, 320.0);
    final y = LocalStorageService.instance.getValue(LocalStorageService.kWindowY, 180.0);
    final wasMaximized =
        LocalStorageService.instance.getValue(LocalStorageService.kWindowWasMaximized, false);

    AppSettingsController.instance.danmakuFontResize = danmakuFontClamped();
    mainWindow.position = Offset(x, y).toNative();
    mainWindow.setSize(Size(width, height).toNative(), false);
    mainWindow.minimumSize = Size(320, 280).toNative();
    mainWindow.titleBarStyle = Platform.isWindows ? TitleBarStyle.hidden : TitleBarStyle.normal;
    mainWindow.show();
    if (wasMaximized || (isMaxAuto && isMaxState)) {
      await WidgetsBinding.instance.endOfFrame;
      mainWindow.maximize();
      isWindowMaximized.value = true;
    }
    mainWindow.focus();

    _windowId = mainWindow.addListener(
      (event) async {
        switch (event) {
          case WindowMovedEvent():
            _moveTimer?.cancel();
            _moveTimer = Timer(_eDuration, windowStateChanged);
            break;
          case WindowFocusedEvent():
            break;
          case WindowBlurredEvent():
            break;
          case WindowMinimizedEvent():
            break;
          case WindowMaximizedEvent():
            isWindowMaximized.value = true;
            LocalStorageService.instance.setValue(LocalStorageService.kWindowWasMaximized, true);
            if (AppSettingsController.instance.windowMaxAuto.value) {
              AppSettingsController.instance.setWindowMaxState(true);
            }
            await danmakuFontClamped();
            break;
          case WindowRestoredEvent():
            isWindowMaximized.value = false;
            LocalStorageService.instance.setValue(LocalStorageService.kWindowWasMaximized, false);
            AppSettingsController.instance.setWindowMaxState(false);
            await danmakuFontClamped();
            break;
          case WindowResizedEvent():
            _resizeTimer?.cancel();
            _resizeTimer = Timer(_eDuration, windowStateChanged);
            break;
          case WindowCreatedEvent():
            break;
          case WindowClosedEvent():
            await saveNormalWindowState();
            if (Platform.isLinux) {
              exit(0);
            }
            break;
          case WindowEnteredFullScreenEvent():
            danmakuFontClamped();
            break;
          case WindowExitedFullScreenEvent():
            danmakuFontClamped();
            break;
          case WindowCloseRequestedEvent():
            await saveNormalWindowState();
            onClose();
            break;
          case WindowPropertyChangedEvent():
            break;
          case WindowOcclusionChangedEvent():
            break;
          case WindowDockedEvent():
            break;
          case WindowUndockedEvent():
            break;
          default:
            break;
        }
      },
    );
  }

  void windowStateChanged() {
    final size = mainWindow.size.toSize();
    final position = mainWindow.position.toOffset();
    bool maxState = mainWindow.isMaximized;
    isWindowMaximized.value = maxState;

    if (isPIP) {
      _savePipSizeAndPositon(size, position);
      return;
    }
    if (!maxState && !mainWindow.isFullScreen) {
      _saveSizeAndPositon(size, position);
      Log.d('window_resize_record');
      danmakuFontClamped();
    }
  }

  Future<void> saveNormalWindowState() async {
    try {
      final isMax = mainWindow.isMaximized;
      final isFull = mainWindow.isFullScreen;
      LocalStorageService.instance
          .setValue(LocalStorageService.kWindowWasMaximized, isMax);
      if (isMax || isFull) {
        return;
      }
      final size = mainWindow.size.toSize();
      final position = mainWindow.position.toOffset();
      _saveSizeAndPositon(size, position);
    } catch (e) {
      Log.logPrint(e);
    }
  }

  void _saveSizeAndPositon(Size s, Offset position) {
    LocalStorageService.instance.setValue(LocalStorageService.kWindowX, position.dx);
    LocalStorageService.instance.setValue(LocalStorageService.kWindowY, position.dy);
    LocalStorageService.instance.setValue(LocalStorageService.kWindowWidth, s.width);
    LocalStorageService.instance.setValue(LocalStorageService.kWindowHeight, s.height);
  }

  void _savePipSizeAndPositon(Size s, Offset position) {
    AppSettingsController.instance.setWindowPipX(position.dx);
    AppSettingsController.instance.setWindowPipY(position.dy);
    AppSettingsController.instance.setWindowPipWidth(s.width);
    AppSettingsController.instance.setWindowPipHeight(s.height);
  }

  double danmakuFontClamped() {
    if (AppSettingsController.instance.danmakuFontClamped.value && !isPIP) {
      final size = mainWindow.size.toSize();
      var windowH = size.height;
      Log.i('player_danmaku_size_h: $windowH');
      var reSizeFont = Utils.scaleValue(
        value: AppSettingsController.instance.danmuSize.value,
        playerH: windowH,
        designH: 720.0,
        upSens: AppSettingsController.instance.danmakuFontClampUpSens.value / 10,
        downSens: AppSettingsController.instance.danmakuFontClampDownSens.value / 10,
        minSize: 8,
        maxSize: 48,
      );
      EventBus.instance.emit(Constant.kUpdateDanmaku, reSizeFont);
      Log.i('player_danmaku_size: $reSizeFont');
      return reSizeFont;
    } else {
      EventBus.instance.emit(Constant.kUpdateDanmaku, AppSettingsController.instance.danmuSize.value);
      return AppSettingsController.instance.danmuSize.value;
    }
  }

  @override
  void onClose() {
    saveNormalWindowState();
    _moveTimer?.cancel();
    _resizeTimer?.cancel();
    mainWindow.removeListener(_windowId!);
    super.onClose();
  }
}