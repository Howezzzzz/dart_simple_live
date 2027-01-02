import 'dart:io';

import 'package:floating/floating.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:get/get.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/utils/rtx_vsr_notice.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils/panel_width.dart';
import 'package:simple_live_app/modules/live_room/danmaku/chat_emoticon_span.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/context_menu.dart';
import 'package:simple_live_app/widgets/desktop_refresh_button.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/keep_alive_wrapper.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/settings/settings_action.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';
import 'package:simple_live_app/widgets/settings/settings_number.dart';
import 'package:simple_live_app/widgets/settings/settings_switch.dart';
import 'package:simple_live_app/widgets/superchat_card.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_app/app/utils/pixel_shift.dart';

class LiveRoomPage extends GetView<LiveRoomController> {
  const LiveRoomPage({super.key});

  @override
  Widget build(BuildContext context) {
    final page = Obx(
      () {
        if (controller.loadError.value) {
          return Scaffold(
            appBar: PixelShiftBar(child: AppBar(
              title: const Text("直播间加载失败"),
            )),
            body: Padding(
              padding: AppStyle.edgeInsetsA12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  LottieBuilder.asset(
                    'assets/lotties/error.json',
                    height: 140,
                    repeat: false,
                  ),
                  const Text(
                    "直播间加载失败",
                    textAlign: TextAlign.center,
                  ),
                  AppStyle.vGap4,
                  Text(
                    controller.error?.toString() ?? "未知错误",
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  AppStyle.vGap4,
                  Text(
                    "${controller.rxSite.value.id} - ${controller.rxRoomId.value}",
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton.icon(
                        onPressed: controller.copyErrorDetail,
                        icon: const Icon(Remix.file_copy_line),
                        label: const Text("复制信息"),
                      ),
                      TextButton.icon(
                        onPressed: controller.refreshRoom,
                        icon: const Icon(Remix.refresh_line),
                        label: const Text("刷新"),
                      ),
                    ],
                  )
                ],
              ),
            ),
          );
        }
        if (controller.fullScreenState.value || controller.windowFillState.value) {
          controller.videoLongPressHandler = null; // 全屏/窗口全屏：长按仍出关注列表
          Widget fillPage = PopScope(
            canPop: false,
            onPopInvokedWithResult: (e, r) {
              if (controller.fullScreenState.value) {
                controller.exitFull();
              } else {
                controller.exitWindowFill();
              }
            },
            child: Scaffold(
              body: buildMediaPlayer(),
            ),
          );
          // 窗口全屏状态下 ESC 退出（系统全屏的 ESC 已由 main.dart 全局处理，避免重复响应）
          if (!controller.fullScreenState.value) {
            fillPage = Focus(
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
                  controller.exitWindowFill();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: fillPage,
            );
          }
          return fillPage;
        } else {
          return buildPageUI();
        }
      },
    );
    if (!Platform.isAndroid) {
      return page;
    }
    return PiPSwitcher(
      floating: controller.pip,
      childWhenDisabled: page,
      childWhenEnabled: buildMediaPlayer(),
    );
  }

  Widget buildPageUI() {
    return OrientationBuilder(
      builder: (context, orientation) {
        final desktop = !(Platform.isAndroid || Platform.isIOS);
        final tablet = orientation == Orientation.landscape;
        // 桌面横屏 + 安卓横屏：顶栏叠在画面上（沉浸式）→ 不加 AppBar。
        // （2026-10-21 Howe：安卓端顶栏也要半透明 + 界面延伸到系统状态栏）
        final overlayBar = tablet && (desktop || Platform.isAndroid);
        // 注意（2026-11-28 灰屏教训）：**不要**在 Scaffold 外面再套一层 Obx 来门控 appBar！
        // 本页 buildTabletUI 里有 LayoutBuilder→Obx（面板布局引擎），若其外层再加 Obx，
        // GetX 会在 LayoutBuilder.rebuildWithConstraints 阶段抛 “improper use of a GetX” → 整页灰屏。
        // appBar 的折叠效果舍弃（桌面/横屏本就是 null，不影响 Windows），面板折叠走 panelVisible。
        final scaffold = Scaffold(
          appBar: overlayBar
              ? null
              : AppBar(
                  title: Obx(
                    () => Text(controller.detail.value?.title ?? "直播间"),
                  ),
                  actions: buildAppbarActions(context),
                ),
          body: tablet ? buildTabletUI(context, showOverlayBar: overlayBar) : buildPhoneUI(context),
        );
        // 沉浸式（视频延伸到状态栏后）：浅色状态栏图标；非沉浸式保持主题/全局设置不动
        if (!overlayBar) return scaffold;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: scaffold,
        );
      },
    );
  }

  /// 叠在画面顶部的控制栏（返回 / 标题 / 更多）：桌面横屏 + 安卓横屏（沉浸式）使用。
  /// 背景半透明渐变延伸到状态栏后面，内容用状态栏高度垫开（安卓）；桌面无状态栏不受影响。
  Widget buildVideoTopBar(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black.withAlpha(150), Colors.transparent],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(top: topPad),
        child: Row(
          children: [
            IconButton(
              tooltip: "返回",
              icon: const Icon(Icons.arrow_back, color: Colors.white),
              onPressed: () => Get.back(),
            ),
            Expanded(
              child: Obx(
                () => Text(
                  controller.detail.value?.title ?? "直播间",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
            IconButton(
              tooltip: "更多",
              icon: const Icon(Icons.more_horiz, color: Colors.white),
              onPressed: showMore,
            ),
          ],
        ),
      ),
    );
  }

  Widget buildTabletUI(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: buildMediaPlayer(),
              ),
              Obx(
                () => TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    end: controller.showMessagePanel.value ? 300 : 0,
                  ),
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.fastOutSlowIn,
                  builder: (context, width, child) {
                    return SizedBox(
                      width: width,
                      child: child,
                    );
                  },
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 300,
                    maxWidth: 300,
                    child: SizedBox(
                      width: 300,
                      child: Column(
                        children: [
                          buildUserProfile(context),
                          buildMessageArea(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Obx(
          () => AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: (controller.showControlsState.value || controller.showMessagePanel.value)
                ? Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardColor,
                      border: Border(
                        top: BorderSide(
                          color: Colors.grey.withAlpha(25),
                        ),
                      ),
                    ),
                    padding: AppStyle.edgeInsetsV4.copyWith(
                      bottom: AppStyle.bottomBarHeight + 4,
                    ),
                    child: Row(
                      children: [
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            textStyle: const TextStyle(fontSize: 14),
                          ),
                          onPressed: controller.refreshRoom,
                          icon: const Icon(Remix.refresh_line),
                          label: const Text("刷新"),
                        ),
                        Obx(
                          () => controller.followed.value
                              ? TextButton.icon(
                                  style: TextButton.styleFrom(
                                    textStyle: const TextStyle(fontSize: 14),
                                  ),
                                  onPressed: controller.removeFollowUser,
                                  icon: const Icon(Remix.heart_fill),
                                  label: const Text("取消关注"),
                                )
                              : TextButton.icon(
                                  style: TextButton.styleFrom(
                                    textStyle: const TextStyle(fontSize: 14),
                                  ),
                                  onPressed: controller.followUser,
                                  icon: const Icon(Remix.heart_line),
                                  label: const Text("关注"),
                                ),
                        ),
                        const Expanded(child: Center()),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            textStyle: const TextStyle(fontSize: 14),
                          ),
                          onPressed: controller.share,
                          icon: const Icon(Remix.share_line),
                          label: const Text("分享"),
                        ),
                        (Platform.isWindows || Platform.isLinux)
                            ? TextButton.icon(
                                style: TextButton.styleFrom(
                                  textStyle: const TextStyle(fontSize: 14),
                                ),
                                onPressed: controller.visitWebLive,
                                icon: const Icon(Remix.chrome_fill),
                                label: const Text("浏览器打开"),
                              )
                            : TextButton.icon(
                                style: TextButton.styleFrom(
                                  textStyle: const TextStyle(fontSize: 14),
                                ),
                                onPressed: controller.copyUrl,
                                icon: const Icon(Remix.file_copy_line),
                                label: const Text("复制链接"),
                              ),
                        Obx(
                          () => IconButton(
                            icon: controller.showMessagePanel.value
                                ? Icon(Icons.chevron_right)
                                : Icon(Icons.chevron_left),
                            onPressed: () => controller.setShowMessagePanel(),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ),
        //buildBottomActions(context),
      ],
    );
  }



  Widget buildPhoneUI(BuildContext context) {
    // 竖屏无分栏/覆盖层：清掉横屏残留的覆盖记忆（防长按误触发“划出弹幕栏”）
    controller.panelOverlayActive = false;
    controller.videoLongPressHandler = null; // 竖屏：长按走默认（关注列表），不涉弹幕栏
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: buildMediaPlayer(),
        ),
        buildUserProfile(context),
        buildMessageArea(),
        buildBottomActions(context),
      ],
    );
  }

  /// 播放器与右侧消息面板之间的分隔条：
  /// 横向拖拽调节面板宽度（实时生效，松手时持久化），双击恢复默认
  Widget buildPanelResizeHandle(BuildContext context, {bool wide = false, double? dragCap, double? dockFrom}) {
    final settings = AppSettingsController.instance;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // 拖拽 = 本次房间手动宽度：不再动「按分辨率自适应」开关（2026-10-21 Howe：
        // 此前拖一下开关就被关掉且持久化、之后进房都不再自适应）；运行时标记覆盖 auto 派生，切房即恢复。
        onHorizontalDragStart: (_) {
          // 用户一旦手动拖动 → 取消「强制形态」覆盖，交回常规判定：
          // 拖到最小临界点（<180）以下即自动回到悬浮弹幕栏（Howe 2026-10-25）
          if (controller.panelLayoutOverride != LiveRoomController.kPanelOverrideAuto) {
            controller.panelLayoutOverride = LiveRoomController.kPanelOverrideAuto;
            controller.panelLayoutEpoch.value++;
          }
          if (settings.autoFitWindowWidth.value && !controller.panelManualOverride) {
            controller.panelManualOverride = true;
            // auto → 手动切换：把意图宽同步成当前渲染宽，避免第一帧从旧意图值跳变（Howe 2026-10-21）
            if (dockFrom != null) {
              settings.setMessagePanelWidth(dockFrom);
            }
          }
          // 覆盖式拖拽：挂起滞回判定（computePanelLayout 的 overlayActive 参数），
          // 拖到可用空间上限即可 dock 成分栏；否则滞回 +24 会让分栏带窄成一条缝
          if (dragCap != null) controller.panelDragActive = true;
        },
        onHorizontalDragUpdate: (d) {
          // 范围 0~800：0 = 收起面板（走覆盖式）；<180 视为"要更窄"（同样覆盖式）
          // 覆盖式拖拽时上限钳到「本次可用的空间」：向左加宽必然 dock 成分栏，不会拖过头又弹回覆盖式
          final maxW = dragCap ?? kMessagePanelMaxWidth;
          final w = settings.messagePanelWidth.value - d.delta.dx;
          settings.messagePanelWidth.value = w.isFinite ? w.clamp(0.0, maxW < 0 ? 0.0 : maxW) : 0.0;
        },
        onHorizontalDragEnd: (_) {
          controller.panelDragActive = false;
          settings.saveMessagePanelWidth();
          final w = settings.messagePanelWidth.value;
          // 拖完仍停在覆盖式（dragCap != null）= 窗口放不下 → 提示拉宽；否则正常提示
          showPanelHint(
            context,
            (dragCap != null || w < kMessagePanelMinWidth)
                ? '面板宽度 ${w.round()} · 窗口放不下分栏，保持覆盖式（拉宽后 ≥180 即并排）'
                : '面板宽度 ${w.round()} · 本次房间手动宽度（双击分隔条恢复自适应默认）',
          );
        },
        onDoubleTap: () => _restoreDefaultPanel(context),
        child: Container(
          width: wide ? 16 : 8,
          color: Colors.transparent,
          alignment: Alignment.center,
          child: Container(
            width: 2,
            color: Colors.grey.withAlpha(50),
          ),
        ),
      ),
    );
  }

  /// 轻提示（拖动/双击后反馈，避免"拖不动/没反应"的错觉）
  void showPanelHint(BuildContext context, String msg) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontSize: 13)),
        duration: const Duration(milliseconds: 1800),
        behavior: SnackBarBehavior.floating,
        width: 340,
      ),
    );
  }

  /// 「回到分栏/恢复默认」：恢复 180 + 按分辨率自适应，并**显式退出滞回记忆**
  /// （否则 avail 在 [180,204) 区间时会被滞回按在覆盖式，双击/点「分栏」像没反应）。
  /// 下一帧重建后 `panelOverlayActive` 已反映新布局：false=已回分栏、true=窗口仍放不下。
  /// （2026-10-21 Howe：双击恢复 300 后仍是覆盖式；要求 ≥180 且窗口放得下就分栏）
  /// （2026-10-25 Howe：默认宽 300→180——180 已能完整显示弹幕内容）
  void _restoreDefaultPanel(BuildContext context) {
    final settings = AppSettingsController.instance;
    controller.panelOverlayActive = false;
    controller.panelManualOverride = false; // 手动宽度只作用于当前房间，双击/「分栏」即恢复
    settings.setMessagePanelWidth(kMessagePanelDefaultWidth);
    settings.setAutoFitWindowWidth(true);
    // 上述两个字段是普通字段、两个 Rx 又可能本就等于目标值（无通知）→ 必须显式踢一次重算，
    // 否则点「分栏」会出现「状态已清、界面不动」的假死（2026-10-25 Howe 真机）。
    controller.panelLayoutEpoch.value++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      showPanelHint(
        context,
        controller.panelOverlayActive ? '窗口太窄，无法分栏，请拉宽窗口' : '已恢复默认：面板宽 180 + 按分辨率自适应',
      );
    });
  }

  /// 面板形态切换（Howe 2026-10-25）：覆盖式头部「分栏」 ↔ 分栏头部「悬浮弹幕栏」。
  /// 显式覆盖 → 不再看余量：分栏时画面让位/留黑边（面板照常占位），悬浮时面板浮在画面上。
  /// 仅当前房间有效（切房复位，见 LiveRoomController.resetRoom）。
  void _setPanelForm(BuildContext context, {required bool forceSplit}) {
    controller.panelLayoutOverride = forceSplit
        ? LiveRoomController.kPanelOverrideSplit
        : LiveRoomController.kPanelOverrideOverlay;
    controller.panelOverlayActive = false; // 清滞回记忆，避免把显式覆盖又按回原形态
    controller.panelManualOverride = false;
    // 悬浮一律以**收起态**（右缘小按钮）呈现（Howe 2026-10-25：「悬浮弹幕栏」= 变成右缘那个小按钮）；
    // 分栏时覆盖层由 build 自动收起
    controller.panelOverlayOpen.value = false;
    controller.panelLayoutEpoch.value++; // 普通字段改不动 UI，必须显式踢一次重算
  }

  /// 分栏模式面板头部的「悬浮弹幕栏」切换按钮（与覆盖式头部的「分栏」按钮对称）。
  Widget _buildPanelFormBar(BuildContext context) {
    return Row(
      children: [
        const SizedBox(width: 8),
        const Text("弹幕", style: TextStyle(fontSize: 13)),
        const Spacer(),
        TextButton.icon(
          onPressed: () => _setPanelForm(context, forceSplit: false),
          icon: const Icon(Icons.picture_in_picture_alt, size: 15),
          label: const Text("悬浮弹幕栏", style: TextStyle(fontSize: 12)),
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
        ),
      ],
    );
  }

  /// 极窄窗口的**覆盖式弹幕面板**（RISK-17 方案 B，2026-10-21 Howe 定）：
  /// 默认收起、右缘一个展开按钮；点开后以覆盖层从右侧滑出（不挤压播放区）。
  Widget _buildOverlayPanel(BuildContext context, double panelW, double topInset) {
    return Obx(key: const ValueKey('overlayPanel'), // 固定身份：防插入兄弟时状态重置→动画闪入
        () {
      final open = controller.panelOverlayOpen.value;
      return Stack(
        children: [
          if (!open)
            // 展开按钮：内移 6px（不贴边）、加大命中区（~38×54）、圆角描边更显眼；
            // 图标用左箭头（从右往左展开的直觉）。2026-10-21 Howe：原按钮太小太靠右点不到。
            Positioned(
              right: 6,
              top: 0,
              bottom: 0,
              child: Center(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => controller.panelOverlayOpen.value = true,
                  child: Tooltip(
                    message: "展开弹幕",
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
                      decoration: BoxDecoration(
                        color: Colors.black.withAlpha(110),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.white.withAlpha(60)),
                      ),
                      child: const Icon(Icons.chevron_left, size: 22, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            right: open ? 0 : -panelW,
            top: 0,
            bottom: 0,
            width: panelW,
            child: Container(
              color: Theme.of(context).cardColor,
              // 背景延伸到状态栏后面（沉浸式观感）；只把内容垫开状态栏高度，
              // 否则「弹幕」标题与按钮会压在系统状态栏上（Howe 2026-10-24 真机）
              child: Padding(
                padding: EdgeInsets.only(top: topInset),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 8),
                        const Text("弹幕", style: TextStyle(fontSize: 13)),
                        const Spacer(),
                        // 「分栏」按钮（Howe 2026-10-25：与分栏头部的「悬浮弹幕栏」互切）
                        TextButton.icon(
                          onPressed: () => _setPanelForm(context, forceSplit: true),
                          icon: const Icon(Icons.vertical_split, size: 15),
                          label: const Text("分栏", style: TextStyle(fontSize: 12)),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => controller.panelOverlayOpen.value = false,
                        ),
                      ],
                    ),
                    Expanded(child: buildMessageArea()),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget buildTabletUI(BuildContext context, {bool showOverlayBar = false}) {
    // 安卓/桌面横屏沉浸式（edgeToEdge）：body 画到状态栏后面，右侧面板顶部内容需要垫开状态栏高度
    // （与 buildVideoTopBar 同口径）。非沉浸式（有一体 AppBar）时 = 0，不重复垫。
    final topInset = showOverlayBar ? MediaQuery.paddingOf(context).top : 0.0;
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Obx(
                () {
                  final settings = AppSettingsController.instance;
                  // **单帧派生**（判定与渲染同源；2026-10-21 rev.5）：
                  // 用户意图宽 = messagePanelWidth（0~800，0 = 收起）；自动模式 = autoFitWindowWidth。
                  final layout = computePanelLayout(
                    contentWidth: constraints.maxWidth,
                    playerHeight: constraints.maxHeight,
                    videoWidth: controller.videoWidthRx.value.toDouble(),
                    videoHeight: controller.videoHeightRx.value.toDouble(),
                    manualWidth: settings.messagePanelWidth.value,
                    autoMode: settings.autoFitWindowWidth.value && !controller.panelManualOverride,
                    forceSplit: controller.panelLayoutOverride == LiveRoomController.kPanelOverrideSplit,
                    forceOverlay: controller.panelLayoutOverride == LiveRoomController.kPanelOverrideOverlay,
                    overlayActive: controller.panelOverlayActive && !controller.panelDragActive,
                    scaleMode: settings.scaleMode.value,
                    aspectByUser: settings.aspectByUser.value,
                  );
                  // 普通字段（非 Rx）：build 期写入仅作"下一次判定的滞回记忆"，不触发重建
                  controller.panelOverlayActive = layout.overlay;
                  // 长按画面：用**当帧布局**决定（非全屏 + 覆盖式收起 → 划出弹幕栏；否则关注列表）
                  controller.videoLongPressHandler = () {
                    if (controller.lockControlsState.value) return;
                    if (layout.overlay && !controller.panelOverlayOpen.value) {
                      controller.panelOverlayOpen.value = true;
                      Log.d('[长按] 划出弹幕栏');
                      return;
                    }
                    showFollowUser(controller);
                  };
                  final overlay = layout.overlay;
                  final renderW = layout.renderW;
                  final openOverlay = controller.panelOverlayOpen.value;
                  // 上游 99c0db9/50a879b：消息面板折叠状态（F11 / 底栏折叠按钮切换）。
                  // false 时收起右侧面板（分栏面板/覆盖面板一并收起），把画面让给视频。
                  final panelVisible = controller.showMessagePanel.value;
                  // 订阅「重算信号」：用户动作（如点「分栏」）后自增即触发本 Obx 重算
                  // （普通字段 panelOverlayActive/panelManualOverride 改不动 UI，见控制器注释）
                  final panelEpoch = controller.panelLayoutEpoch.value;
                  if (settings.logEnable.value) {
                    Log.d('panelOverlay content=${constraints.maxWidth.toStringAsFixed(0)} '
                        'playerH=${constraints.maxHeight.toStringAsFixed(0)} '
                        'video=${controller.videoWidthRx.value}x${controller.videoHeightRx.value} '
                        'manual=${settings.messagePanelWidth.value.toStringAsFixed(0)} '
                        'auto=${settings.autoFitWindowWidth.value} epoch=$panelEpoch $layout');
                  }
                  if (!overlay && controller.panelOverlayOpen.value) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      controller.panelOverlayOpen.value = false;
                    });
                  }
                  return Stack(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            // 视频窗格整体接长按：贴底后上方黑边区没有媒体组件的手势层（Howe 2026-10-22）
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onLongPress: () {
                                if (controller.lockControlsState.value) return;
                                final h = controller.videoLongPressHandler;
                                if (h != null) {
                                  h();
                                } else {
                                  showFollowUser(controller);
                                }
                              },
                              child: buildMediaPlayer(),
                            ),
                          ),
                          if (!overlay && panelVisible)
                            SizedBox(
                              width: renderW,
                              child: Container(
                                color: Theme.of(context).cardColor,
                                // 沉浸式下垫开状态栏：否则「用户信息」压在系统状态栏上（与覆盖式弹幕栏同一问题）
                                child: Padding(
                                  padding: EdgeInsets.only(top: topInset),
                                  child: Column(
                                    children: [
                                      _buildPanelFormBar(context),
                                      buildUserProfile(context),
                                      buildMessageArea(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      // 覆盖层展开时，点击画面空白处直接收起弹幕栏（Howe 2026-10-21）：
                      // 置于顶栏之前（不挡顶栏按钮）、只在视频区（覆盖层左侧）生效；收起后恢复正常点击
                      if (overlay && openOverlay && panelVisible)
                        Positioned(
                          key: const ValueKey('overlayTapCatcher'), // 固定身份：避免插入/移除时兄弟元素错位（弹幕栏动画失效）
                          left: 0,
                          top: 0,
                          bottom: 0,
                          right: layout.overlayW,
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: () => controller.panelOverlayOpen.value = false,
                          ),
                        ),
                      // 沉浸式：顶栏叠在画面顶部（不覆盖右侧弹幕栏）
                      if (showOverlayBar)
                        AnimatedPositioned(
                          key: const ValueKey('videoTopBar'), // 固定身份：防插入兄弟时状态重置
                          left: 0,
                          top: (controller.showControlsState.value && !controller.lockControlsState.value)
                              ? 0
                              : -(64 + MediaQuery.paddingOf(context).top),
                          // 右边界对齐面板左缘（原来是 renderW+8，把 8px 拖拽手柄那一竖条露在顶栏渐变之外 → Windows 桌面恒分栏，能看见一条未压暗的竖缝，Howe 2026-10-24）；
                          // 手柄在本顶栏之后绘制，照样可拖，不受影响
                          right: (overlay || !panelVisible) ? 0.0 : renderW,
                          duration: const Duration(milliseconds: 200),
                          child: MouseRegion(
                            // 鼠标移到顶栏上等同移到画面上：唤出并重新计时
                            onHover: (_) => controller.showControls(),
                            child: GestureDetector(
                              onTap: controller.onTap,
                              child: buildVideoTopBar(context),
                            ),
                          ),
                        ),
                      // 覆盖层置于顶栏之后（否则顶栏会压住其关闭按钮）；宽度夹逼防遮满画面
                      if (overlay && panelVisible) _buildOverlayPanel(context, layout.overlayW, topInset),
                      // 手柄**常驻且始终最后绘制**（同一 Element，翻转时不丢手势）：
                      // 分栏 → 贴面板左缘；覆盖式展开 → 贴覆盖层左缘（照样能拖）
                      // 2026-10-22 Howe：**覆盖式收起态不放手柄**——它贴屏幕最右缘会抢安卓边缘返回手势（右缘左滑变拖宽）
                      if (!(overlay && !openOverlay) && panelVisible)
                        Positioned(
                          key: const ValueKey('panelHandle'), // 固定身份
                          right: !overlay ? renderW : layout.overlayW,
                          top: 0,
                          bottom: 0,
                          child: buildPanelResizeHandle(
                            context,
                            wide: overlay,
                            // available=0（尺寸未就绪）时不钳制，避免误把宽度拖成 0
                            dragCap: (overlay && layout.available > 0) ? layout.available : null,
                            // auto 分栏时把当前渲染宽传给拖拽起点（防切手动第一帧跳变）
                            dockFrom: (!overlay && settings.autoFitWindowWidth.value) ? layout.renderW : null,
                          ),
                        ),
                    ],
                  );
                },
              );
            },
          ),
        ),
        // 上游 99c0db9/50a879b：底栏随「控制栏显示 or 消息面板展开」存在（沉浸式自动收起）；
        // 末位新增折叠按钮（F11 同效）。我方保留中缝居中标题。
        Obx(
          () => AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            alignment: Alignment.topCenter,
            child: (controller.showControlsState.value || controller.showMessagePanel.value)
                ? Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardColor,
                      border: Border(
                        top: BorderSide(
                          color: Colors.grey.withAlpha(25),
                        ),
                      ),
                    ),
                    padding: AppStyle.edgeInsetsV4.copyWith(
                      bottom: AppStyle.bottomBarHeight + 4,
                    ),
                    child: Row(
                      children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  textStyle: const TextStyle(fontSize: 14),
                ),
                onPressed: controller.refreshRoom,
                icon: const Icon(Remix.refresh_line),
                label: const Text("刷新"),
              ),
              Obx(
                () => controller.followed.value
                    ? TextButton.icon(
                        style: TextButton.styleFrom(
                          textStyle: const TextStyle(fontSize: 14),
                        ),
                      ),
              ),
              // 标题居中显示（Howe 2026-10-31）：顶栏标题保留，底栏中缝再放一份居中的标题
              Expanded(
                child: Obx(
                  () => Center(
                    child: Text(
                      controller.detail.value?.title ?? "直播间",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  textStyle: const TextStyle(fontSize: 14),
                ),
                onPressed: controller.share,
                icon: const Icon(Remix.share_line),
                label: const Text("分享"),
              ),
              (Platform.isWindows || Platform.isLinux)
                  ? TextButton.icon(
                      style: TextButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 14),
                      ),
                      onPressed: controller.visitWebLive,
                      icon: const Icon(Remix.chrome_fill),
                      label: const Text("浏览器打开"),
                    )
                  : TextButton.icon(
                      style: TextButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 14),
                      ),
                      onPressed: controller.copyUrl,
                      icon: const Icon(Remix.file_copy_line),
                      label: const Text("复制链接"),
                    ),
                        // 折叠/展开：桌面 = 窗口全屏 toggle（与 F11 / 底部「窗口全屏」统一）；移动端 = 折叠消息面板
                        Obx(
                          () => IconButton(
                            tooltip: (!Platform.isAndroid && !Platform.isIOS)
                                ? (controller.windowFillState.value ? "退出窗口全屏" : "收起面板（窗口全屏）")
                                : (controller.showMessagePanel.value ? "收起面板" : "展开面板"),
                            icon: (Platform.isAndroid || Platform.isIOS)
                                ? (controller.showMessagePanel.value
                                    ? const Icon(Icons.chevron_right)
                                    : const Icon(Icons.chevron_left))
                                : (controller.windowFillState.value
                                    ? const Icon(Icons.close_fullscreen)
                                    : const Icon(Icons.open_in_full)),
                            onPressed: () => (!Platform.isAndroid && !Platform.isIOS)
                                ? controller.toggleWindowFill()
                                : controller.setShowMessagePanel(),
                          ),
                        ),
            ],
          ),
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ),
        //buildBottomActions(context),
      ],
    );
  }

  Widget buildMediaPlayer() {
    var boxFit = BoxFit.contain;
    double? aspectRatio;
    if (AppSettingsController.instance.scaleMode.value == 0) {
      boxFit = BoxFit.contain;
    } else if (AppSettingsController.instance.scaleMode.value == 1) {
      boxFit = BoxFit.fill;
    } else if (AppSettingsController.instance.scaleMode.value == 2) {
      boxFit = BoxFit.cover;
    } else if (AppSettingsController.instance.scaleMode.value == 3) {
      boxFit = BoxFit.contain;
      aspectRatio = 16 / 9;
    } else if (AppSettingsController.instance.scaleMode.value == 4) {
      boxFit = BoxFit.contain;
      aspectRatio = 4 / 3;
    } else if (AppSettingsController.instance.scaleMode.value == 5) {
      boxFit = BoxFit.contain;
      double aspectByUser = AppSettingsController.instance.aspectByUser.value;
      aspectRatio = aspectByUser;
    }
    // 视频区统一黑底：贴底后上方留黑边、居中/满屏模式的留白也都是黑（不再露页面背景）
    return Container(
      color: Colors.black,
      child: Stack(
        children: [
          _buildAlignedVideo(boxFit: boxFit, aspectRatio: aspectRatio),
          Obx(
            () => Visibility(
              visible: !controller.liveStatus.value,
              child: const Center(
                child: Text(
                  "未开播",
                  style: TextStyle(fontSize: 16, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 视频控件（media_kit）。安卓 + contain 类模式：上下黑边时画面**贴底**——
  /// 用实际比例夹出视频框 + Align(bottomCenter) 沉底，上面留黑边、下部不留（Howe 2026-10-21）。
  /// fill/cover 无黑边、桌面保持原“居中”行为不变。
  Widget _buildAlignedVideo({required BoxFit boxFit, double? aspectRatio}) {
    // 安卓且 contain：视频比例夹框后再沉底；取不到尺寸（未就绪）或强制满铺模式不夹
    // 2026-10-22：**全屏/窗口全屏不夹**——edgeToEdge 下贴底会把画面贴到屏幕最底、被系统导航栏遮住一截（上方留大黑块）
    double? bottomAlignAspect;
    if (Platform.isAndroid &&
        boxFit == BoxFit.contain &&
        !controller.fullScreenState.value &&
        !controller.windowFillState.value) {
      if (aspectRatio != null && aspectRatio > 0) {
        bottomAlignAspect = aspectRatio; // 3/4/5 强制比例
      } else {
        final vw = controller.videoWidthRx.value.toDouble();
        final vh = controller.videoHeightRx.value.toDouble();
        if (vw > 0 && vh > 0) bottomAlignAspect = vw / vh;
      }
    }
    Widget video = Video(
      key: controller.globalPlayerKey,
      controller: controller.videoController,
      pauseUponEnteringBackgroundMode: AppSettingsController.instance.playerAutoPause.value,
      resumeUponEnteringForegroundMode: AppSettingsController.instance.playerAutoPause.value,
      controls: (state) {
        // 就绪门遮罩放在「视频之上、控件之下」——既不遮住控制栏（用户仍可暂停/调音量），
        // 又能盖住「pause 首帧闪 / vf 重建黑」（阶段4 复核 F；方案 §三 B2）。
        return Stack(
          fit: StackFit.expand,
          children: [
            Obx(
              () => IgnorePointer(
                child: AnimatedOpacity(
                  opacity: (controller.showReadyMaskRx.value || controller.playerBufferingRx.value) ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 150),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    color: controller.showReadyMaskRx.value ? Colors.black : Colors.transparent,
                    alignment: Alignment.center,
                    child: const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            playerControls(state, controller),
          ],
        );
      },
      // 夹框时由 AspectRatio 外层强制比例，Video 内部不再设（避免双重处理）
      aspectRatio: bottomAlignAspect != null ? null : aspectRatio,
      fit: boxFit,
      // 自己实现
      wakelock: false,
    );
    if (bottomAlignAspect != null) {
      video = Align(
        alignment: Alignment.bottomCenter,
        child: AspectRatio(aspectRatio: bottomAlignAspect, child: video),
      );
    }
    // 播放区尺寸变化（窗口缩放/面板拖动/进退全屏）→ 防抖重算 VSR 自适应倍数。
    video = NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        controller.scheduleRtxVsrSync();
        return false;
      },
      child: SizeChangedLayoutNotifier(child: video),
    );
    return video;
  }

  Widget buildUserProfile(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          top: BorderSide(
            color: Colors.grey.withAlpha(25),
          ),
          bottom: BorderSide(
            color: Colors.grey.withAlpha(25),
          ),
        ),
      ),
      padding: AppStyle.edgeInsetsA8.copyWith(
        left: 12,
        right: 12,
      ),
      child: Obx(
        () => Row(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.withAlpha(50)),
                borderRadius: AppStyle.radius24,
              ),
              child: NetImage(
                controller.detail.value?.userAvatar ?? "",
                width: 48,
                height: 48,
                borderRadius: 24,
              ),
            ),
            AppStyle.hGap12,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    controller.detail.value?.userName ?? "",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  AppStyle.vGap4,
                  // 平台一行
                  Row(
                    children: [
                      Image.asset(
                        controller.site.logo,
                        width: 20,
                      ),
                      AppStyle.hGap4,
                      Text(
                        controller.site.name,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ),
                  // 直播时间另起一行（对齐到平台名）
                  Obx(
                    () => controller.liveDurationText.value.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 2, left: 24),
                            child: Text(
                              controller.liveDurationText.value,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildBottomActions(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        border: Border(
          top: BorderSide(
            color: Colors.grey.withAlpha(25),
          ),
        ),
      ),
      padding: EdgeInsets.only(bottom: AppStyle.bottomBarHeight),
      child: Row(
        children: [
          Expanded(
            child: Obx(
              () => controller.followed.value
                  ? TextButton.icon(
                      style: TextButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 14),
                      ),
                      onPressed: controller.removeFollowUser,
                      icon: const Icon(Remix.heart_fill),
                      label: const Text("取消关注"),
                    )
                  : TextButton.icon(
                      style: TextButton.styleFrom(
                        textStyle: const TextStyle(fontSize: 14),
                      ),
                      onPressed: controller.followUser,
                      icon: const Icon(Remix.heart_line),
                      label: const Text("关注"),
                    ),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontSize: 14),
              ),
              onPressed: controller.refreshRoom,
              icon: const Icon(Remix.refresh_line),
              label: const Text("刷新"),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontSize: 14),
              ),
              onPressed: controller.share,
              icon: const Icon(Remix.share_line),
              label: const Text("分享"),
            ),
          ),
        ],
      ),
    );
  }

  Widget buildMessageArea() {
    return Expanded(
      child: DefaultTabController(
        length: 4,
        child: Column(
          children: [
            TabBar(
              indicatorSize: TabBarIndicatorSize.tab,
              labelPadding: EdgeInsets.zero,
              indicatorWeight: 1.0,
              // 点开「关注」页时刷新关注列表（镜像进房时的快照跳过行为）
              onTap: (index) {
                if (index == 2 && !FollowService.instance.updating.value) {
                  FollowService.instance.loadData();
                }
              },
              tabs: [
                const Tab(
                  text: "聊天",
                ),
                Tab(
                  child: Obx(
                    () => Text(
                      controller.superChats.isNotEmpty ? "SC(${controller.superChats.length})" : "SC",
                    ),
                  ),
                ),
                const Tab(
                  text: "关注",
                ),
                const Tab(
                  text: "设置",
                ),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  Obx(
                    () => Stack(
                      children: [
                        ListView.separated(
                          controller: controller.scrollController,
                          separatorBuilder: (_, i) => Obx(
                            () => SizedBox(
                              // *2与原来的EdgeInsets.symmetric(vertical: )做兼容
                              height: AppSettingsController.instance.chatTextGap.value * 2,
                            ),
                          ),
                          padding: AppStyle.edgeInsetsA12,
                          itemCount: controller.messages.length,
                          itemBuilder: (context, i) {
                            var item = controller.messages[i];
                            return buildMessageItem(item, context);
                          },
                        ),
                        Visibility(
                          visible: controller.disableAutoScroll.value,
                          child: Positioned(
                            right: 12,
                            bottom: 12,
                            child: ElevatedButton.icon(
                              onPressed: () {
                                controller.disableAutoScroll.value = false;
                                controller.chatScrollToBottom();
                              },
                              icon: const Icon(Icons.expand_more),
                              label: const Text("最新"),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  buildSuperChats(),
                  buildFollowList(),
                  buildSettings(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildMessageItem(LiveMessage message, BuildContext context) {
    if (message.userName == "LiveSysMessage") {
      return Obx(
        () => SelectableText(
          message.message,
          style: TextStyle(
            color: Colors.grey,
            fontSize: AppSettingsController.instance.chatTextSize.value,
          ),
        ),
      );
    }

    return Obx(
      () => AppSettingsController.instance.chatBubbleStyle.value
          ? Row(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.blueGrey.withAlpha(25),
                      //borderRadius: AppStyle.radius8,
                      borderRadius: const BorderRadius.only(
                        topRight: Radius.circular(12),
                        bottomLeft: Radius.circular(12),
                        bottomRight: Radius.circular(12),
                      ),
                    ),
                    padding: AppStyle.edgeInsetsA4.copyWith(left: 12, right: 12),
                    child: SelectableText.rich(
                      TextSpan(
                        text: "${message.userName}：",
                        style: TextStyle(
                          color: Colors.grey,
                          fontSize: AppSettingsController.instance.chatTextSize.value,
                        ),
                        children: buildChatMessageSpans(
                          context,
                          message,
                          TextStyle(
                            color: Get.isDarkMode ? Colors.white : AppColors.black333,
                            // 行内表情的高度按这份 style 的字号推算，必须与正文同源，
                            // 否则用户调「聊天字号」后文字与表情尺寸脱节
                            fontSize: AppSettingsController.instance.chatTextSize.value,
                          ),
                          emoticonsEnabled: AppSettingsController.instance.danmuEmoticonEnable.value,
                        ),
                      ),
                      contextMenuBuilder: _contextMenuBuilderFor(
                        message,
                        fallback: _defaultContextMenu,
                      ),
                    ),
                  ),
                ),
              ],
            )
          : SelectableText.rich(
              TextSpan(
                text: "${message.userName}：",
                style: TextStyle(
                  color: Colors.grey,
                  fontSize: AppSettingsController.instance.chatTextSize.value,
                ),
                children: buildChatMessageSpans(
                  context,
                  message,
                  TextStyle(
                    color: Get.isDarkMode ? Colors.white : AppColors.black333,
                    fontSize: AppSettingsController.instance.chatTextSize.value,
                  ),
                  emoticonsEnabled: AppSettingsController.instance.danmuEmoticonEnable.value,
                ),
              ),
              contextMenuBuilder: _contextMenuBuilderFor(
                message,
                fallback: _contextMenuBuilder,
              ),
            ),
    );
  }

  /// 会渲染出表情的消息，只在**选区里没有真实文字**时不建上下文菜单。
  ///
  /// `SelectableText.rich` 里的 `WidgetSpan` 在文本里是一个占位字符（`\uFFFC`）。
  /// 右键落在图片上时会把这个占位符当成一个"词"选中：selection 是**有效的**，
  /// 但 `customContextMenuBuilder` 拿它去 `textInside` 时又可能越界抛
  /// `RangeError (start)`；系统默认菜单则干脆给出「复制」，复制出来的是一个
  /// 看不见的占位符——两者都不是可用状态。
  /// 判据因此不能只看 `selection.isValid`，要看剥掉占位符与空白之后还剩不剩
  /// 真实文字：混排消息（`白花300块[热]`）右键点在正文上仍应保留屏蔽/复制能力。
  Widget Function(BuildContext, EditableTextState) _contextMenuBuilderFor(
    LiveMessage message, {
    required Widget Function(BuildContext, EditableTextState) fallback,
  }) {
    final rendersEmoticon =
        AppSettingsController.instance.danmuEmoticonEnable.value && (message.emoticons?.isNotEmpty ?? false);
    if (!rendersEmoticon) {
      return fallback;
    }
    return (context, state) {
      final value = state.textEditingValue;
      if (!shouldShowContextMenu(value.text, value.selection)) {
        return _noContextMenu(context, state);
      }
      return fallback(context, state);
    };
  }

  Widget _noContextMenu(BuildContext context, EditableTextState state) {
    return const SizedBox.shrink();
  }

  /// 与 `SelectableText` 的默认菜单等价（框架里那份 `_defaultContextMenuBuilder`
  /// 是私有的，这里照抄它唯一的一行），保证气泡样式下普通消息的菜单不变。
  Widget _defaultContextMenu(BuildContext context, EditableTextState state) {
    return AdaptiveTextSelectionToolbar.editableText(editableTextState: state);
  }

  Widget _contextMenuBuilder(BuildContext context, EditableTextState editableTextState) {
    // 入参要先剥掉表情占位符：拖选跨过 `白花300块[热]` 时选中文本里带着 \uFFFC，
    // 原样写进屏蔽表就与弹幕原文 `[热]` 永远匹配不上，屏蔽词静默失效
    return customContextMenuBuilder(
      context,
      editableTextState,
      {
        '屏蔽用户': (s) => controller.addCurBlockAccount(stripEmoticonPlaceholder(s)),
        '屏蔽关键词': (s) => controller.addCurBlockWord(stripEmoticonPlaceholder(s)),
      },
    );
  }

  Widget buildSuperChats() {
    return KeepAliveWrapper(
      child: Obx(
        () => ListView.separated(
          padding: AppStyle.edgeInsetsA12,
          itemCount: controller.superChats.length,
          separatorBuilder: (_, i) => AppStyle.vGap12,
          itemBuilder: (_, i) {
            var item = controller.superChats[i];
            return SuperChatCard(
              item,
            );
          },
        ),
      ),
    );
  }

  Widget buildSettings() {
    return ListView(
      padding: AppStyle.edgeInsetsA12,
      children: [
        Obx(
          () => Visibility(
            visible: controller.autoExitEnable.value,
            child: ListTile(
              leading: const Icon(Icons.timer_outlined),
              visualDensity: VisualDensity.compact,
              title: Text("${parseDuration(controller.countdown.value)}后自动关闭"),
            ),
          ),
        ),
        Padding(
          padding: AppStyle.edgeInsetsA12,
          child: Text(
            "聊天区",
            style: Get.textTheme.titleSmall,
          ),
        ),
        SettingsCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Obx(
                () => SettingsNumber(
                  title: "文字大小",
                  value: AppSettingsController.instance.chatTextSize.value.toInt(),
                  min: 8,
                  max: 36,
                  onChanged: (e) {
                    AppSettingsController.instance.setChatTextSize(e.toDouble());
                  },
                ),
              ),
              AppStyle.divider,
              Obx(
                () => SettingsNumber(
                  title: "上下间隔",
                  value: AppSettingsController.instance.chatTextGap.value.toInt(),
                  min: 0,
                  max: 12,
                  onChanged: (e) {
                    AppSettingsController.instance.setChatTextGap(e.toDouble());
                  },
                ),
              ),
              AppStyle.divider,
              Obx(
                () => SettingsSwitch(
                  title: "气泡样式",
                  value: AppSettingsController.instance.chatBubbleStyle.value,
                  onChanged: (e) {
                    AppSettingsController.instance.setChatBubbleStyle(e);
                  },
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: AppStyle.edgeInsetsA12,
          child: Text(
            "更多设置",
            style: Get.textTheme.titleSmall,
          ),
        ),
        SettingsCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsAction(
                title: "关键词屏蔽",
                onTap: controller.showFollowBlockShield,
              ),
              SettingsAction(
                title: "用户屏蔽",
                onTap: () => controller.showFollowBlockShield(blockWords: false),
              ),
              AppStyle.divider,
              SettingsAction(
                title: "弹幕设置",
                onTap: controller.showDanmuSettingsSheet,
              ),
              AppStyle.divider,
              SettingsAction(
                title: "定时关闭",
                onTap: controller.showAutoExitSheet,
              ),
              AppStyle.divider,
              SettingsAction(
                title: "画面尺寸",
                onTap: controller.showPlayerSettingsSheet,
              ),
              AppStyle.divider,
              SettingsAction(
                title: "自定义画面尺寸",
                onTap: controller.showAspectRatioSheet,
              ),
              Visibility(
                visible: !Platform.isAndroid && !Platform.isIOS,
                child: SettingsAction(
                  title: "AB流(实验性)",
                  subtitle: '开启双缓使用, 虎牙B流断流不可用',
                  onTap: () async {
                    await controller.setABStream();
                  },
                ),
              ),

              AppStyle.divider,
              Obx(
                () => SettingsSwitch(
                  title: "按分辨率自适应",
                  subtitle: "进入直播间后保持窗口不变、按直播流分辨率调整右侧弹幕栏宽度（最大化时同样生效）",
                  value: AppSettingsController.instance.autoFitWindowWidth.value,
                  onChanged: (e) => AppSettingsController.instance.setAutoFitWindowWidth(e),
                ),
              ),
              AppStyle.divider,
              Obx(
                () => IgnorePointer(
                  // 能力不支持时真正禁用（不可点击），而非仅仅视觉弱化
                  ignoring: AppSettingsController.instance.volumeNormSupported.value == false,
                  child: Opacity(
                    opacity: AppSettingsController.instance.volumeNormSupported.value == false ? 0.5 : 1.0,
                    child: SettingsSwitch(
                      title: "音量均衡",
                      subtitle: AppSettingsController.instance.volumeNormSupported.value == false
                          ? "当前播放核心不支持（需定制 libmpv 构建）"
                          : "自动抬升小音量/压低大音量（EBU R128）",
                      value: AppSettingsController.instance.volumeNorm.value,
                      onChanged: (e) => AppSettingsController.instance.setVolumeNorm(e),
                    ),
                  ),
                ),
              ),
              if (Platform.isWindows) AppStyle.divider,
              if (Platform.isWindows)
                Obx(
                  () => SettingsSwitch(
                    title: "NVIDIA RTX VSR",
                    subtitle: "N卡视频超分增强，切换立即生效（可能闪一帧）",
                    value: AppSettingsController.instance.enableRtxVsr.value,
                    onChanged: (e) async {
                      if (e) {
                        // 须知弹窗与设置页共用（避免文案漂移）
                        final confirm = await showRtxVsrConfirmDialog();
                        if (!confirm) return;
                      }
                      // 点即生效：只改设置；播放器侧 ever worker 会立即重挂/摘链
                      AppSettingsController.instance.setEnableRtxVsr(e);
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget buildFollowList() {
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

  List<Widget> buildAppbarActions(BuildContext context) {
    return [
      IconButton(
        onPressed: () {
          showMore();
        },
        icon: const Icon(Icons.more_horiz),
      ),
    ];
  }

  void showMore() {
    showModalBottomSheet(
      context: Get.context!,
      constraints: const BoxConstraints(
        maxWidth: 600,
      ),
      isScrollControlled: true,
      builder: (_) => Container(
        padding: EdgeInsets.only(
          bottom: AppStyle.bottomBarHeight,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text("刷新"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                controller.refreshRoom();
              },
            ),
            ListTile(
              leading: const Icon(Icons.play_circle_outline),
              trailing: const Icon(Icons.chevron_right),
              title: const Text("切换清晰度"),
              onTap: () {
                Get.back();
                controller.showQualitySheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.switch_video_outlined),
              title: const Text("切换线路"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showPlayUrlsSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.aspect_ratio_outlined),
              title: const Text("画面尺寸"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showPlayerSettingsSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text("截图"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                controller.saveScreenshot();
              },
            ),
            Visibility(
              visible: Platform.isAndroid,
              child: ListTile(
                leading: const Icon(Icons.picture_in_picture),
                title: const Text("小窗播放"),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Get.back();
                  controller.enablePIP();
                },
              ),
            ),
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: const Text("定时关闭"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showAutoExitSheet();
              },
            ),
            ListTile(
              leading: const Icon(Icons.share_sharp),
              title: const Text("分享直播间"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.share();
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text("复制链接"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.copyUrl();
              },
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text("APP 中打开"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.openNativeAPP();
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text("播放信息"),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                Get.back();
                controller.showDebugInfo();
              },
            ),
          ],
        ),
      ),
    );
  }

  String parseDuration(int sec) {
    // 转为时分秒
    var h = sec ~/ 3600;
    var m = (sec % 3600) ~/ 60;
    var s = sec % 60;
    if (h > 0) {
      return "${h.toString().padLeft(2, '0')}小时${m.toString().padLeft(2, '0')}分钟${s.toString().padLeft(2, '0')}秒";
    }
    if (m > 0) {
      return "${m.toString().padLeft(2, '0')}分钟${s.toString().padLeft(2, '0')}秒";
    }
    return "${s.toString().padLeft(2, '0')}秒";
  }
}
