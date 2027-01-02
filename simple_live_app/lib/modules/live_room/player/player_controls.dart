import 'dart:io';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/settings/appstyle_settings/appstyle_setting_contorller.dart';
import 'package:simple_live_app/modules/settings/danmu_settings_page.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/desktop_refresh_button.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/services/window_service.dart';

Widget playerControls(
  VideoState videoState,
  LiveRoomController controller,
) {
  return Obx(() {
    if (controller.fullScreenState.value || controller.windowFillState.value) {
      return buildFullControls(
        videoState,
        controller,
      );
    }
    return buildControls(
      videoState.context.orientation == Orientation.portrait,
      videoState,
      controller,
    );
  });
}

Widget buildDragToMoveArea({required Widget child}) {
  return (!Platform.isAndroid && !Platform.isIOS)
      ? GestureDetector(
          onPanStart: (_) => WindowService.mainWindow.startDragging(),
          child: child,
        )
      : child;
}

Widget buildFullControls(
  VideoState videoState,
  LiveRoomController controller,
) {
  var padding = MediaQuery.of(videoState.context).padding;
  GlobalKey volumeButtonKey = GlobalKey();
  return buildDragToMoveArea(
    child: Stack(
      children: [
        Container(),
        buildDanmuView(videoState, controller),

        // 上游缓冲圈已统一到就绪门遮罩，此处不再单独显示。
        Positioned.fill(
          child: GestureDetector(
            onTap: controller.onTap,
            onDoubleTapDown: controller.onDoubleTap,
            onLongPress: () {
              if (controller.lockControlsState.value) {
                return;
              }
              // 2026-10-22 Howe：长按行为由页面按当帧布局决定（非全屏+收起态→划出弹幕栏；否则关注列表）
              final h = controller.videoLongPressHandler;
              Log.d('[长按] handler=${h != null}');
              if (h != null) {
                h();
                return;
              }
              showFollowUser(controller);
            },
            onVerticalDragStart: controller.onVerticalDragStart,
            onVerticalDragUpdate: controller.onVerticalDragUpdate,
            onVerticalDragEnd: controller.onVerticalDragEnd,
            child: MouseRegion(
              onHover: (PointerHoverEvent event) {
                controller.onHover(event, videoState.context);
              },
              child: Container(
                width: double.infinity,
                height: double.infinity,
                color: Colors.transparent,
                // child: Visibility(
                //   //拖拽区域
                //   visible: controller.smallWindowState.value,
                //   child: DragToMoveArea(
                //       child: Container(
                //     width: double.infinity,
                //     height: double.infinity,
                //     color: Colors.transparent,
                //   )),
                // ),
              ),
            ),
          ),
        ),

        // 顶部
        Obx(
          () => AnimatedPositioned(
            left: 0,
            right: 0,
            top: (controller.showControlsState.value && !controller.lockControlsState.value) ? 0 : -(48 + padding.top),
            duration: const Duration(milliseconds: 200),
            child: Container(
              height: 48 + padding.top,
              padding: EdgeInsets.only(
                left: padding.left + 12,
                right: padding.right + 12,
                top: padding.top,
              ),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black87,
                  ],
                ),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () {
                      if (controller.smallWindowState.value) {
                        controller.exitSmallWindow();
                      } else if (controller.windowFillState.value && !controller.fullScreenState.value) {
                        controller.exitWindowFill();
                      } else {
                        controller.exitFull();
                      }
                    },
                    icon: const Icon(
                      Icons.arrow_back,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  AppStyle.hGap12,
                  Expanded(
                    child: Text(
                      "${controller.detail.value?.title} - ${controller.detail.value?.userName}",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16),
                    ),
                  ),
                  AppStyle.hGap12,
                  IconButton(
                    onPressed: () {
                      controller.saveScreenshot();
                    },
                    icon: const Icon(
                      Icons.camera_alt_outlined,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      controller.showSuperChatSheet();
                    },
                    icon: const Icon(
                      RemixIcons.discuss_line,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      showFollowUser(controller);
                    },
                    icon: const Icon(
                      Remix.play_list_2_line,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  Visibility(
                    visible: Platform.isAndroid,
                    child: IconButton(
                      onPressed: () {
                        controller.enablePIP();
                      },
                      icon: const Icon(
                        Icons.picture_in_picture,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      showPlayerSettings(controller);
                    },
                    icon: const Icon(
                      Icons.more_horiz,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  // 窗口全屏态：最右端窗口按钮（最小化/最大化/关闭）——仅 Windows，且非系统全屏
                  if (Platform.isWindows &&
                      controller.windowFillState.value &&
                      !controller.fullScreenState.value) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      onPressed: () => WindowService.mainWindow.minimize(),
                      icon: const Icon(Icons.remove, color: Colors.white, size: 24),
                    ),
                    Obx(
                      () => IconButton(
                        onPressed: () async {
                          if (WindowService.mainWindow.isMaximized) {
                            WindowService.mainWindow.unmaximize();
                          } else {
                            WindowService.mainWindow.maximize();
                          }
                        },
                        icon: Icon(
                          WindowService.instance.isWindowMaximized.value
                              ? Icons.filter_none
                              : Icons.crop_square,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => WindowService.mainWindow.close(),
                      icon: const Icon(Icons.close, color: Colors.white, size: 24),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        // 底部
        Obx(
          () => AnimatedPositioned(
            left: 0,
            right: 0,
            bottom: (controller.showControlsState.value && !controller.lockControlsState.value)
                ? 0
                : -(80 + padding.bottom),
            duration: const Duration(milliseconds: 200),
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black87,
                  ],
                ),
              ),
              padding: EdgeInsets.only(
                left: padding.left + 12,
                right: padding.right + 12,
                bottom: padding.bottom,
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () {
                      controller.refreshRoom();
                    },
                    icon: const Icon(
                      Remix.refresh_line,
                      color: Colors.white,
                    ),
                  ),
                  Offstage(
                    offstage: controller.showDanmakuState.value,
                    child: IconButton(
                      onPressed: () => controller.showDanmakuState.value = !controller.showDanmakuState.value,
                      icon: const ImageIcon(
                        AssetImage('assets/icons/icon_danmaku_open.png'),
                        size: 24,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Offstage(
                    offstage: !controller.showDanmakuState.value,
                    child: IconButton(
                      onPressed: () => controller.showDanmakuState.value = !controller.showDanmakuState.value,
                      icon: const ImageIcon(
                        AssetImage('assets/icons/icon_danmaku_close.png'),
                        size: 24,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      controller.showDanmuSettingsSheet();
                    },
                    icon: const ImageIcon(
                      AssetImage('assets/icons/icon_danmaku_setting.png'),
                      size: 24,
                      color: Colors.white,
                    ),
                  ),
                  const Expanded(child: Center()),
                  Visibility(
                    visible: !Platform.isAndroid && !Platform.isIOS,
                    child: IconButton(
                      key: volumeButtonKey,
                      onPressed: () {
                        controller.showVolumeSlider(volumeButtonKey.currentContext!);
                      },
                      icon: const Icon(
                        Icons.volume_down,
                        size: 24,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      showQualitesInfo(controller);
                    },
                    child: Obx(
                      () => Text(
                        controller.currentQualityInfo.value,
                        style: const TextStyle(color: Colors.white, fontSize: 15),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      showLinesInfo(controller);
                    },
                    child: Text(
                      controller.currentLineInfo.value,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ),
                  Obx(
                    // only pip
                    () => Visibility(
                      visible: controller.smallWindowState.value,
                      child: IconButton(
                        onPressed: () {
                          controller.enterFullScreen();
                        },
                        icon: const Icon(
                          Remix.fullscreen_line,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      if (controller.smallWindowState.value) {
                        controller.exitSmallWindow();
                      } else if (controller.windowFillState.value && !controller.fullScreenState.value) {
                        controller.exitWindowFill();
                      } else {
                        controller.exitFull();
                      }
                    },
                    icon: const Icon(
                      Remix.fullscreen_exit_fill,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // 右侧锁定
        Obx(
          () => AnimatedPositioned(
            top: 0,
            bottom: 0,
            right: controller.showControlsState.value ? padding.right + 12 : -(64 + padding.right),
            duration: const Duration(milliseconds: 200),
            child: buildLockButton(controller),
          ),
        ),
        // 左侧锁定
        Obx(
          () => AnimatedPositioned(
            top: 0,
            bottom: 0,
            left: controller.showControlsState.value ? padding.left + 12 : -(64 + padding.right),
            duration: const Duration(milliseconds: 200),
            child: buildLockButton(controller),
          ),
        ),
        Obx(
          () => Offstage(
            offstage: !controller.showGestureTip.value,
            child: Center(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey.shade900,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  controller.gestureTipText.value,
                  style: const TextStyle(fontSize: 18, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

Widget buildLockButton(LiveRoomController controller) {
  return Center(
    child: InkWell(
      onTap: () {
        controller.setLockState();
      },
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black45,
          borderRadius: AppStyle.radius8,
        ),
        width: 40,
        height: 40,
        child: Center(
          child: Icon(
            controller.lockControlsState.value ? Icons.lock_outline_rounded : Icons.lock_open_outlined,
            color: Colors.white,
            size: 20,
          ),
        ),
      ),
    ),
  );
}

Widget buildControls(
  bool isPortrait,
  VideoState videoState,
  LiveRoomController controller,
) {
  GlobalKey volumeButtonKey = GlobalKey();
  return Stack(
    children: [
      Container(),
      buildDanmuView(videoState, controller),
      // 上游缓冲圈已统一到就绪门遮罩，此处不再单独显示。
      Positioned.fill(
        child: GestureDetector(
          onTap: controller.onTap,
          onDoubleTapDown: controller.onDoubleTap,
          onVerticalDragStart: controller.onVerticalDragStart,
          onVerticalDragUpdate: controller.onVerticalDragUpdate,
          onVerticalDragEnd: controller.onVerticalDragEnd,
          // 2026-10-22 Howe：直播间（非全屏）长按也要能划出弹幕栏（此前此行被注释→长按无人处理）
          onLongPress: () {
            if (controller.lockControlsState.value) return;
            final h = controller.videoLongPressHandler;
            Log.d('[长按] buildControls handler=${h != null}');
            if (h != null) {
              h();
            } else {
              showFollowUser(controller);
            }
          },
          child: MouseRegion(
            onHover: (PointerHoverEvent event) {
              controller.onHover(event, videoState.context);
            },
            child: Container(
              width: double.infinity,
              height: double.infinity,
              color: Colors.transparent,
            ),
          ),
        ),
      ),
      Obx(
        () => AnimatedPositioned(
          left: 0,
          right: 0,
          bottom: controller.showControlsState.value ? 0 : -48,
          duration: const Duration(milliseconds: 200),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.black87,
                ],
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  onPressed: () {
                    controller.refreshRoom();
                  },
                  icon: const Icon(
                    Remix.refresh_line,
                    color: Colors.white,
                  ),
                ),
                Offstage(
                  offstage: controller.showDanmakuState.value,
                  child: IconButton(
                    onPressed: () => controller.showDanmakuState.value = !controller.showDanmakuState.value,
                    icon: const ImageIcon(
                      AssetImage('assets/icons/icon_danmaku_open.png'),
                      size: 24,
                      color: Colors.white,
                    ),
                  ),
                ),
                Offstage(
                  offstage: !controller.showDanmakuState.value,
                  child: IconButton(
                    onPressed: () => controller.showDanmakuState.value = !controller.showDanmakuState.value,
                    icon: const ImageIcon(
                      AssetImage('assets/icons/icon_danmaku_close.png'),
                      size: 24,
                      color: Colors.white,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () {
                    controller.setVideoState();
                  },
                  icon: Icon(
                    controller.showVideoState.value ? RemixIcons.video_on_line : RemixIcons.video_off_line, // 修上游笔误（Remix 未定义，应 RemixIcons）
                    size: 24,
                    color: Colors.white,
                  ),
                ),
                IconButton(
                  onPressed: () {
                    controller.showDanmuSettingsSheet();
                  },
                  icon: const ImageIcon(
                    AssetImage('assets/icons/icon_danmaku_setting.png'),
                    size: 24,
                    color: Colors.white,
                  ),
                ),
                // 2026-12-14 Howe：AB 流控件只在桌面端插入。安卓横屏平板实测：即使不可见，
                // 这个 Obx+Visibility 留在底栏 Row 里也会让直播间画面右侧被一层近不透明灰盖住
                // （1.08.110~117；去掉后恢复，见 1.08.118）。机理未查实，按实测处理。
                // 2026-12-17 上游 #220 独立给出同款修法（把平台门控提到 Obx 外层），与我方案等价。
                if (!Platform.isAndroid && !Platform.isIOS)
                  Obx(
                    () => Visibility(
                      visible: controller.abStreamState.value,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.white24, width: 1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  onPressed: () => controller.syncAudioDelay(tune: false),
                                  icon: Icon(Remix.arrow_left_s_line, size: 24, color: Colors.white),
                                  visualDensity: VisualDensity.compact,
                                ),
                                Container(width: 1, height: 24, color: Colors.white24),
                                IconButton(
                                  onPressed: () => controller.syncAudioDelay(tune: true),
                                  icon: Icon(Remix.arrow_right_s_line, size: 24, color: Colors.white),
                                  visualDensity: VisualDensity.compact,
                                ),
                                Container(width: 1, height: 24, color: Colors.white24),
                                IconButton(
                                  onPressed: () => controller.syncAudioDelay(reset: true),
                                  icon: Icon(Remix.loop_left_line, size: 20, color: Colors.white),
                                  visualDensity: VisualDensity.compact,
                                ),
                              ],
                            ),
                          ),
                          Positioned(
                            left: 8,
                            top: -6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              color: Colors.transparent,
                              child: Obx(
                                () => Text(
                                  'AB ${controller.audioLag.value}',
                                  style: TextStyle(fontSize: 10, color: Colors.white70),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const Expanded(child: Center()),
                Visibility(
                  visible: !Platform.isAndroid && !Platform.isIOS,
                  child: IconButton(
                    key: volumeButtonKey,
                    onPressed: () {
                      controller.showVolumeSlider(
                        volumeButtonKey.currentContext!,
                      );
                    },
                    icon: const Icon(
                      Icons.volume_down,
                      size: 24,
                      color: Colors.white,
                    ),
                  ),
                ),
                Offstage(
                  offstage: isPortrait,
                  child: TextButton(
                    onPressed: () {
                      controller.showQualitySheet();
                    },
                    child: Obx(
                      () => Text(
                        controller.currentQualityInfo.value,
                        style: const TextStyle(color: Colors.white, fontSize: 15),
                      ),
                    ),
                  ),
                ),
                Offstage(
                  offstage: isPortrait,
                  child: TextButton(
                    onPressed: () {
                      controller.showPlayUrlsSheet();
                    },
                    child: Text(
                      controller.currentLineInfo.value,
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ),
                ),
                Visibility(
                  visible: !Platform.isAndroid && !Platform.isIOS,
                  child: IconButton(
                    onPressed: () {
                      controller.enterSmallWindow();
                    },
                    icon: const Icon(
                      Icons.picture_in_picture,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ),
                Visibility(
                  visible: !Platform.isAndroid && !Platform.isIOS,
                  child: IconButton(
                    onPressed: () {
                      controller.toggleWindowFill();
                    },
                    tooltip: controller.windowFillState.value ? "退出窗口全屏" : "窗口全屏",
                    icon: const Icon(
                      Icons.fit_screen,
                      color: Colors.white,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () {
                    controller.enterFullScreen();
                  },
                  icon: const Icon(
                    Remix.fullscreen_line,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      Obx(
        () => Offstage(
          offstage: !controller.showGestureTip.value,
          child: Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade900,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                controller.gestureTipText.value,
                style: const TextStyle(fontSize: 18, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

Widget buildDanmuView(VideoState videoState, LiveRoomController controller) {
  var padding = MediaQuery.of(videoState.context).padding;
  // completed: resizeDanmakuFontSize if clamped is true
  // danmakuFontResize is temp
  var reSize = AppSettingsController.instance.danmakuFontClamped.value
      ? AppSettingsController.instance.danmakuFontResize
      : AppSettingsController.instance.danmuSize.value;
  controller.danmakuView ??= DanmakuScreen(
    createdController: controller.initDanmakuController,
    option: DanmakuOption(
      fontSize: reSize,
      area: AppSettingsController.instance.danmuArea.value,
      duration: AppSettingsController.instance.danmuSpeed.value,
      opacity: AppSettingsController.instance.danmuOpacity.value,
      strokeWidth: AppSettingsController.instance.danmuStrokeWidth.value,
      fontWeight: AppSettingsController.instance.danmuFontWeight.value,
      fontFamily: AppStyleSettingController.instance.curFontName.value,
    ),
  );
  return Positioned.fill(
    top: padding.top,
    bottom: padding.bottom,
    child: Obx(
      () => Offstage(
        offstage: !controller.showDanmakuState.value,
        child: Padding(
          padding: (controller.fullScreenState.value || controller.windowFillState.value)
              ? EdgeInsets.only(
                  top: AppSettingsController.instance.danmuTopMargin.value,
                  bottom: AppSettingsController.instance.danmuBottomMargin.value,
                )
              : EdgeInsets.zero,
          child: controller.danmakuView!,
        ),
      ),
    ),
  );
}

void showLinesInfo(LiveRoomController controller) {
  if (controller.isVertical.value) {
    controller.showPlayUrlsSheet();
    return;
  }
  Utils.showRightDialog(
    title: "线路",
    useSystem: true,
    child: ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: controller.playUrls.length,
      itemBuilder: (_, i) {
        return ListTile(
          selected: controller.currentLineIndex == i,
          title: Text.rich(
            TextSpan(
              text: "线路${i + 1}",
              children: [
                WidgetSpan(
                    child: Container(
                  decoration: BoxDecoration(
                    borderRadius: AppStyle.radius4,
                    border: Border.all(
                      color: Colors.grey,
                    ),
                  ),
                  padding: AppStyle.edgeInsetsH4,
                  margin: AppStyle.edgeInsetsL8,
                  child: Text(
                    controller.playUrls[i].contains(".flv") ? "FLV" : "HLS",
                    style: const TextStyle(
                      fontSize: 12,
                    ),
                  ),
                )),
              ],
            ),
            style: const TextStyle(fontSize: 14),
          ),
          minLeadingWidth: 16,
          onTap: () {
            Utils.hideRightDialog();
            //controller.currentLineIndex = i;
            //controller.setPlayer();
            // ② 批次 B（ISS-291 / R4-1）：用户主动换线路 ⇒ 传 userInitiated 复位每源刷新预算。
            controller.changePlayLine(i, userInitiated: true);
          },
        );
      },
    ),
  );
}

void showQualitesInfo(LiveRoomController controller) {
  if (controller.isVertical.value) {
    controller.showQualitySheet();
    return;
  }
  Utils.showRightDialog(
    title: "清晰度",
    useSystem: true,
    child: ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: controller.qualities.length,
      itemBuilder: (_, i) {
        var item = controller.qualities[i];
        return ListTile(
          selected: controller.currentQuality == i,
          title: Text(
            item.quality,
            style: const TextStyle(fontSize: 14),
          ),
          minLeadingWidth: 16,
          onTap: () {
            Utils.hideRightDialog();
            // ② 批次 B（ISS-291 / R4-1）：第二个切清晰度入口（不经 lrc 的 showQualitySheet），
            // 统一走 switchQuality —— 漏它则桌面端切清晰度无法复位每源刷新预算。
            controller.switchQuality(i);
          },
        );
      },
    ),
  );
}

void showDanmakuSettings(LiveRoomController controller) {
  if (controller.isVertical.value) {
    controller.showDanmuSettingsSheet();
    return;
  }
  Utils.showRightDialog(
    title: "弹幕设置",
    width: 400,
    useSystem: true,
    child: ListView(
      padding: AppStyle.edgeInsetsA12,
      children: [
        DanmuSettingsView(
          danmakuController: controller.danmakuController,
          // 斗鱼专属项只在斗鱼直播间显示
          showDouyuOptions: controller.site.id == "douyu",
        ),
      ],
    ),
  );
}

void showPlayerSettings(LiveRoomController controller) {
  if (controller.isVertical.value) {
    controller.showPlayerSettingsSheet();
    return;
  }
  Utils.showRightDialog(
    title: "设置",
    width: 320,
    useSystem: true,
    child: Obx(
      () => ListView(
        padding: AppStyle.edgeInsetsV12,
        children: [
          Padding(
            padding: AppStyle.edgeInsetsH16,
            child: Text(
              "画面尺寸",
              style: Get.textTheme.titleMedium,
            ),
          ),
          RadioGroup(
            groupValue: AppSettingsController.instance.scaleMode.value,
            onChanged: (e) {
              AppSettingsController.instance.setScaleMode(e ?? 0);
              controller.updateScaleMode();
            },
            child: Column(
              children: [
                RadioListTile(
                  value: 0,
                  contentPadding: AppStyle.edgeInsetsH4,
                  title: const Text("适应"),
                  visualDensity: VisualDensity.compact,
                ),
                RadioListTile(
                  value: 1,
                  contentPadding: AppStyle.edgeInsetsH4,
                  title: const Text("拉伸"),
                  visualDensity: VisualDensity.compact,
                ),
                RadioListTile(
                  value: 2,
                  contentPadding: AppStyle.edgeInsetsH4,
                  title: const Text("铺满"),
                  visualDensity: VisualDensity.compact,
                ),
                RadioListTile(
                  value: 3,
                  contentPadding: AppStyle.edgeInsetsH4,
                  title: const Text("16:9"),
                  visualDensity: VisualDensity.compact,
                ),
                RadioListTile(
                  value: 4,
                  contentPadding: AppStyle.edgeInsetsH4,
                  title: const Text("4:3"),
                  visualDensity: VisualDensity.compact,
                ),
                RadioListTile(
                  value: 5,
                  contentPadding: AppStyle.edgeInsetsH4,
                  title: Obx(() => Text(
                      "自定义（${AppSettingsController.instance.aspectWidth.value}:${AppSettingsController.instance.aspectHeight.value}）")),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

void showFollowUser(LiveRoomController controller) {
  if (controller.isVertical.value) {
    controller.showFollowUserSheet();
    return;
  }

  // 弹窗内两个页签：关注列表 / 观看历史（上游 ce76de69 + edb7e5af 的功能）
  // 标题交给 TabBar，对话框本身不再写标题
  Utils.showRightDialog(
    title: "",
    width: 400,
    useSystem: true,
    child: _buildFollowAndHistoryTabs(controller),
  );
}

/// 关注列表 / 观看历史 双页签容器。
/// 用 DefaultTabController（自带 vsync）而不用自建 TabController + setState，
/// 只用 onTap 回写记住的页签——避开上游「切页签时弹窗被立即关闭」那类重建问题。
Widget _buildFollowAndHistoryTabs(LiveRoomController controller) {
  return DefaultTabController(
    length: 2,
    initialIndex: controller.showFollowList.value ? 0 : 1,
    child: Column(
      children: [
        TabBar(
          indicatorSize: TabBarIndicatorSize.tab,
          labelPadding: EdgeInsets.zero,
          indicatorWeight: 1.0,
          tabs: const [
            Tab(text: "关注列表"),
            Tab(text: "观看历史"),
          ],
          onTap: (index) => controller.showFollowList.value = index == 0,
        ),
        Expanded(
          child: TabBarView(
            // 禁用手势滑动（阶段3 对抗审查 P1-4）：滑动不会触发 TabBar.onTap，
            // 会“记住页签”失灵；弹窗内页签靠点击切换已经够用
            physics: const NeverScrollableScrollPhysics(),
            children: [
              _buildFollowListForDialog(controller),
              _buildHistoryListForDialog(controller),
            ],
          ),
        ),
      ],
    ),
  );
}

Widget _buildFollowListForDialog(LiveRoomController controller) {
  return Obx(
    () => Stack(
      children: [
        RefreshIndicator(
          onRefresh: FollowService.instance.loadData,
          child: ListView.builder(
            itemCount: FollowService.instance.liveList.length,
            itemBuilder: (_, i) {
              var item = FollowService.instance.liveList[i];
              return Obx(
                () => FollowUserItem(
                  item: item,
                  playing: controller.rxSite.value.id == item.siteId && controller.rxRoomId.value == item.roomId,
                  onTap: () {
                    Utils.hideRightDialog();
                    controller.resetRoom(
                      Sites.allSites[item.siteId]!,
                      item.roomId,
                    );
                  },
                ),
              );
            },
          ),
        ),
        if (Platform.isLinux || Platform.isWindows || Platform.isMacOS)
          Positioned(
            right: 12,
            bottom: 12,
            child: Obx(
              () => DesktopRefreshButton(
                refreshing: FollowService.instance.updating.value,
                onPressed: FollowService.instance.loadData,
              ),
            ),
          ),
      ],
    ),
  );
}

Widget _buildHistoryListForDialog(LiveRoomController controller) {
  var historyList = DBService.instance.getHistories();
  if (historyList.isEmpty) {
    return const Center(child: Text("还没有观看记录"));
  }
  return ListView.builder(
    itemCount: historyList.length,
    itemBuilder: (_, i) {
      var item = historyList[i];
      var itemSite = Sites.allSites[item.siteId];
      if (itemSite == null) return const SizedBox.shrink();

      return ListTile(
        contentPadding: AppStyle.edgeInsetsL16.copyWith(right: 4),
        leading: NetImage(
          item.face,
          width: 48,
          height: 48,
          borderRadius: 24,
        ),
        title: Text(item.userName),
        subtitle: Row(
          children: [
            Image.asset(
              itemSite.logo,
              width: 20,
            ),
            AppStyle.hGap4,
            Text(
              itemSite.name,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.grey,
              ),
            ),
            AppStyle.hGap8,
            Text(
              Utils.parseTime(item.updateTime),
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        trailing: (controller.rxSite.value.id == item.siteId && controller.rxRoomId.value == item.roomId)
            ? const SizedBox(
                width: 64,
                child: Center(
                  child: Icon(Icons.play_arrow),
                ),
              )
            : null,
        onTap: () {
          Utils.hideRightDialog();
          controller.resetRoom(
            itemSite,
            item.roomId,
          );
        },
      );
    },
  );
}
