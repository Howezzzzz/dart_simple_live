import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:share_plus/share_plus.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/app/utils/extensions/duration_2_str_utils.dart';
import 'package:simple_live_app/app/utils/sandbox.dart';
import 'package:simple_live_app/app/utils/url_parse.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_block.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/live_room/danmaku/danmaku_emoticon.dart';
import 'package:simple_live_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/modules/settings/danmu_settings_page.dart';
import 'package:simple_live_app/rust/api/danmaku_mask.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_block_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/history_service.dart';
import 'package:simple_live_app/services/hot_key_service.dart';
import 'package:simple_live_app/widgets/desktop_refresh_button.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/superchat_card.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// ② 批次 B（1.08.84 / ISS-291）：每源「自动刷新播放地址」预算初值（=1）。
/// 语义见 `LiveRoomController._playUrlRefreshBudget` 字段注释（初值必须在声明处，§11.6 A-1）。
const int kPlayUrlRefreshBudgetPerSource = 1;

class LiveRoomController extends PlayerController with WidgetsBindingObserver {
  StreamSubscription<dynamic>? subscription;

  /// F5 刷新当前直播间的事件订阅（仅 Windows 端会收到）
  StreamSubscription<dynamic>? _refreshSubscription;
  final Site pSite;
  final String pRoomId;
  late LiveDanmaku liveDanmaku;
  late DanmakuMask rustDanmakuMask;

  List<LiveMessage> danmakuBuffer = [];
  Timer? danmakuTimer;
  bool _isProcessingBuffer = false;

  LiveRoomController({
    required this.pSite,
    required this.pRoomId,
  }) {
    rxSite = pSite.obs;
    rxRoomId = pRoomId.obs;
    liveDanmaku = site.liveSite.getDanmaku();
    // 抖音应该默认是竖屏的
    if (site.id == "douyin") {
      isVertical.value = true;
    }
  }

  late Rx<Site> rxSite;

  Site get site => rxSite.value;
  late Rx<String> rxRoomId;

  String get roomId => rxRoomId.value;

  Rx<LiveRoomDetail?> detail = Rx<LiveRoomDetail?>(null);
  var online = 0.obs;
  var followed = false.obs;
  var liveStatus = false.obs;

  /// 极窄窗口下的**覆盖式弹幕面板是否展开**（RISK-17 方案 B，2026-10-21 Howe 定）。
  /// 仅当分栏放不下时使用：默认收起，点右缘按钮以覆盖层展开。
  var panelOverlayOpen = false.obs;

  /// 覆盖式判定的**滞回记忆**（普通字段，**不要**用 Rx：页面在 build 期写入，Rx 会触发无限重建）。
  /// 由 `buildTabletUI` 的单帧派生写入（见 app/utils/panel_width.dart:computePanelLayout）。
  bool panelOverlayActive = false;

  /// 面板分隔条**正在被拖拽**（普通字段）：拖拽期间挂起滞回判定，
  /// 让「拖到可用空间上限即 dock 成 分栏」精确可期（见 buildPanelResizeHandle）。
  bool panelDragActive = false;

  /// 本房间**手动宽度覆盖**（普通字段，切房重置）：拖分隔条时置位，让 auto 派生让位于
  /// 用户拖的宽度；**不触碰「按分辨率自适应」开关**（2026-10-21 Howe：拖一下开关就被
  /// 关掉并持久化、之后进房都不自适应，属意外行为）。切房/双击恢复后自动清除。
  bool panelManualOverride = false;

  /// 面板布局「重算信号」：布局 Obx 读它——用户动作后自增一次即**强制单帧重算**。
  /// 原因：`panelOverlayActive` / `panelManualOverride` 是普通字段，改它们**不会**触发重建；
  /// 若此时 `messagePanelWidth` / `autoFitWindowWidth` 恰好已是目标值（Rx 无变化），
  /// 点「分栏」就会「状态清了但界面不重建」→ 看着没反应（2026-10-25 Howe 真机）。
  var panelLayoutEpoch = 0.obs;

  /// [panelLayoutOverride] 取值。
  static const int kPanelOverrideAuto = 0;
  static const int kPanelOverrideSplit = 1;
  static const int kPanelOverrideOverlay = 2;

  /// 面板形态的**用户显式覆盖**（普通字段，切房重置）：自动 / 强制分栏 / 强制悬浮（覆盖式）。
  /// 由「覆盖式头部→分栏按钮」与「分栏头部→悬浮弹幕栏按钮」互切（Howe 2026-10-25）：
  /// 点后不再看余量——分栏时画面让位/留黑边，悬浮时面板收成右缘按钮。
  int panelLayoutOverride = kPanelOverrideAuto;
  RxList<LiveSuperChatMessage> superChats = RxList<LiveSuperChatMessage>();

  /// 直播已开播时长文本（HH:mm:ss，每秒刷新；未激活为空串）
  var liveDurationText = "".obs;

  Timer? liveDurationTimer;

  /// 监听「时长显示」设置变化，实时起/停直播间计时器
  Worker? _followTimeModeWorker;
  Worker? _douyuDanmakuWorker;
  Worker? _douyuDanmakuMinLevelWorker;

  /// 滚动控制
  final ScrollController scrollController = ScrollController();

  /// 聊天信息
  RxList<LiveMessage> messages = RxList<LiveMessage>();

  /// 当前直播间屏蔽项
  Rx<FollowUserBlock?> followUserBlock = Rx<FollowUserBlock?>(null);

  /// 清晰度数据
  RxList<LivePlayQuality> qualities = RxList<LivePlayQuality>();

  /// 当前清晰度
  var currentQuality = -1;
  var currentQualityInfo = "".obs;

  /// 线路数据
  RxList<String> playUrls = RxList<String>();

  Map<String, String>? playHeaders;

  /// 当前线路
  var currentLineIndex = -1;
  var currentLineInfo = "".obs;

  /// 退出倒计时
  var countdown = 60.obs;

  Timer? autoExitTimer;

  /// 设置的自动关闭时间（分钟）
  var autoExitMinutes = 60.obs;

  ///是否延迟自动关闭
  var delayAutoExit = false.obs;

  /// 是否启用自动关闭
  var autoExitEnable = false.obs;

  /// 是否禁用自动滚动聊天栏
  /// - 当用户向上滚动聊天栏时，不再自动滚动
  var disableAutoScroll = false.obs;

  /// 是否处于后台
  var isBackground = false;

  /// 直播间加载失败
  var loadError = false.obs;
  Error? error;

  int _count = 0;

  final int _kMaxChatMessageCount = 150;

  // hotkey
  VoidCallback? _hotkeyShowFollowFull;
  VoidCallback? _hotkeyShowSCListFull;
  VoidCallback? _hotkeyShowSettingFull;
  VoidCallback? _hotkeyShowMessagePanel;

  // ui control
  RxBool showMessagePanel = true.obs;

  /// 长按弹窗上次停留的页签：true=关注列表，false=观看历史（上游 ce76de69 的行为）
  RxBool showFollowList = true.obs;

  @override
  void onReady() {
    super.onReady();
    AppSettingsController.instance.isLive.value = true;
  }
    WidgetsBinding.instance.addObserver(this);
    if (FollowService.instance.followList.isEmpty) {
      FollowService.instance.loadData();
    }
    _initHotKey();
    initAutoExit();
    showDanmakuState.value = AppSettingsController.instance.danmuEnable.value;
    followed.value = FollowService.instance.getFollowExist("${site.id}_$roomId");
    // 解冻：更新 lastWatchTime 并从休眠列表移除
    FollowService.instance.resumeUser("${site.id}_$roomId");
    loadData();

    // 「时长显示」设置切换时即时起/停开播时长计时器（无需重进房间）
    _followTimeModeWorker = ever(AppSettingsController.instance.followTimeMode, (_) => startLiveDurationTimer());

    // 斗鱼弹幕过滤：按其设置决定是否只显示粉丝发言（默认显示全部，对齐网页端）；并按等级精确过滤
    _applyDouyuDanmakuConfig();
    _douyuDanmakuWorker = ever(AppSettingsController.instance.douyuShowAllDanmaku, (v) {
      final danmaku = liveDanmaku;
      if (danmaku is DouyuDanmaku) danmaku.showAll = v;
    });
    _douyuDanmakuMinLevelWorker = ever(AppSettingsController.instance.douyuDanmakuMinLevel, (v) {
      final danmaku = liveDanmaku;
      if (danmaku is DouyuDanmaku) danmaku.minLevel = v;
    });

    scrollController.addListener(scrollListener);
    subscription = EventBus.instance.listen(Constant.kUpdateDanmaku, (data) {
      if (danmakuController?.option.fontSize != data as double) {
        updateDanmuOption(danmakuController?.option.copyWith(fontSize: data));
      }
    });
    _refreshSubscription = EventBus.instance.listen(EventBus.kRefreshPressed, (data) {
      refreshRoom();
    });
    _initDanmakuMask();
    super.onInit();
  }

  void _initHotKey() {
    // 热键仅 PC 端初始化（上游 ab86ddcc fix）
    if (Platform.isAndroid || Platform.isIOS) {
      return;
    }
    // P0-1（ISS-237）兜底：HotKeyService 仅桌面端注册（main.dart 非 Android/iOS 分支），
    // 未注册时 Get.find 会抛异常导致进房崩溃（上游 31f40ed 带入）
    if (!Get.isRegistered<HotKeyService>()) {
      return;
    }
    _hotkeyShowFollowFull = HotKeyService.instance.register(
      HotKeyService.instance.hotKeyShowFollowFull,
      _buildFullHotKeyRegister(() => showFollowUser(this)),
    );
    _hotkeyShowSCListFull = HotKeyService.instance.register(
      HotKeyService.instance.hotkeyShowSCListFull,
      _buildFullHotKeyRegister(() => showSuperChatSheet()),
    );
    _hotkeyShowSettingFull = HotKeyService.instance.register(
      HotKeyService.instance.hotkeyShowSettingFull,
      _buildFullHotKeyRegister(() => showPlayerSettings(this)),
    );
    _hotkeyShowMessagePanel = HotKeyService.instance.register(
      HotKeyService.instance.hotkeyShowMessagePanel,
      () => toggleWindowFill(),
    );
  }

  VoidCallback _buildFullHotKeyRegister(VoidCallback fun) {
    return () {
      if (fullScreenState.value || showMessagePanel.value == false) {
        if (SmartDialog.checkExist()) {
          SmartDialog.dismiss(status: SmartStatus.allCustom);
        } else {
          fun(); // call()
        }
      }
    };
  }

  // dispose need use
  void _unregisterHotkey() {
    _hotkeyShowFollowFull?.call();
    _hotkeyShowFollowFull = null;
    _hotkeyShowSCListFull?.call();
    _hotkeyShowSCListFull = null;
    _hotkeyShowSettingFull?.call();
    _hotkeyShowSettingFull = null;
    _hotkeyShowMessagePanel?.call();
    _hotkeyShowMessagePanel = null;
  }

  void setShowMessagePanel() {
    showMessagePanel.value = !showMessagePanel.value;
  }

  /// 进入窗口全屏前的面板显隐（退出复原用；null = 当前不在「窗口全屏」）。
  bool? _panelBeforeWindowFill;

  /// 三触发统一（F11 / 收起面板 / 底部「窗口全屏」）：窗口全屏 toggle。
  /// 进入 = 收面板 + 窗口全屏（父类置 titleBarHidden → 画面顶到最上）；
  /// 退出 = 复原进入前面板态。
  void toggleWindowFill() {
    // 门控：仅「系统全屏 / 小窗」时忽略（不含 windowFillState 本身，便于 toggle 退出）
    if (fullScreenState.value || smallWindowState.value) {
      return;
    }
    if (windowFillState.value) {
      exitWindowFill();
    } else {
      _panelBeforeWindowFill = showMessagePanel.value;
      showMessagePanel.value = false;
      enterWindowFill();
    }
  }

  /// 收口：各旁路（fill 态 ESC / PopScope / 顶栏退出 / 返回箭头 / 双击进系统全屏）直调 exitWindowFill 时也能复原面板。
  @override
  void exitWindowFill() {
    super.exitWindowFill();
    if (_panelBeforeWindowFill != null) {
      showMessagePanel.value = _panelBeforeWindowFill!;
      _panelBeforeWindowFill = null;
    }
  }

  void _initDanmakuMask() async {
    rustDanmakuMask = DanmakuMask(
      baseWindowMs: AppSettingsController.instance.danmuWindowMs.value * 1000,
      bucketCount: AppSettingsController.instance.danmuWindowMs.value,
      useNormalization: AppSettingsController.instance.danmuTextNormalization.value,
      useFrequencyControl: AppSettingsController.instance.danmuFrequencyControl.value,
      maxFrequency: AppSettingsController.instance.danmuMaxFrequency.value,
    );
    danmakuTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (timer) {
        _processDanmakuBuffer();
        // sc同步计时调用 先刷后删
        _count = (_count + 1) % 2;
        if (_count == 0) {
          superChats.refresh();
          removeSuperChats();
        }
      },
    );
  }

  // 缓存降低跨线程消息开销 估算弹幕延迟在800ms左右
  void _processDanmakuBuffer() async {
    if (_isProcessingBuffer) return;
    if (danmakuBuffer.isEmpty) return;

    _isProcessingBuffer = true;
    try {
      final batch = List<LiveMessage>.from(danmakuBuffer);
      danmakuBuffer.clear();

      final batchMessages = batch.map((e) => e.message).toList();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final allowedResults = await rustDanmakuMask.allowListBatch(texts: batchMessages, nowMs: BigInt.from(nowMs));

      final filteredBatch = <LiveMessage>[];
      for (int i = 0; i < batch.length; i++) {
        if (allowedResults[i] == 1) {
          filteredBatch.add(batch[i]);
        }
      }

      if (filteredBatch.isEmpty) return;

      messages.addAll(filteredBatch);
      if (messages.length > _kMaxChatMessageCount && !disableAutoScroll.value) {
        messages.removeRange(0, messages.length - _kMaxChatMessageCount);
      }

      WidgetsBinding.instance.addPostFrameCallback(
        (_) => chatScrollToBottom(),
      );
      if (!liveStatus.value || isBackground) {
        return;
      }

      addDanmaku(filteredBatch
          .map((msg) => DanmakuContentItem(
                msg.message,
                color: Color.fromARGB(
                  255,
                  msg.color.r,
                  msg.color.g,
                  msg.color.b,
                ),
                // 表情包（目前仅 B 站下发）：交给渲染层把 [占位符] 换成图片
                extra: msg.emoticons,
              ))
          .toList());
    } finally {
      _isProcessingBuffer = false;
    }
  }

  void scrollListener() {
    if (scrollController.position.userScrollDirection == ScrollDirection.forward) {
      disableAutoScroll.value = true;
    }
  }

  /// 初始化自动关闭倒计时
  void initAutoExit() {
    if (AppSettingsController.instance.autoExitEnable.value) {
      autoExitEnable.value = true;
      autoExitMinutes.value = AppSettingsController.instance.autoExitDuration.value;
      setAutoExit();
    } else {
      autoExitMinutes.value = AppSettingsController.instance.roomAutoExitDuration.value;
    }
  }

  void setAutoExit() {
    if (!autoExitEnable.value) {
      autoExitTimer?.cancel();
      return;
    }
    autoExitTimer?.cancel();
    countdown.value = autoExitMinutes.value * 60;
    autoExitTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      countdown.value -= 1;
      if (countdown.value <= 0) {
        timer = Timer(const Duration(seconds: 10), () async {
          await WakelockPlus.disable();
          exit(0);
        });
        autoExitTimer?.cancel();
        var delay = await Utils.showAlertDialog("定时关闭已到时,是否延迟关闭?",
            title: "延迟关闭", confirm: "延迟", cancel: "关闭", selectable: true);
        if (delay) {
          timer.cancel();
          delayAutoExit.value = true;
          showAutoExitSheet();
          setAutoExit();
        } else {
          delayAutoExit.value = false;
          await WakelockPlus.disable();
          exit(0);
        }
      }
    });
  }

  // 弹窗逻辑

  void refreshRoom() {
    //messages.clear();
    superChats.clear();
    liveDanmaku.stop();
    // ② 批次 B（ISS-291 / R3-1）：手动刷新房间 = 新错误周期起点，复位每源刷新预算。
    _playUrlRefreshBudget = kPlayUrlRefreshBudgetPerSource;

    loadData();
    // 刷新后恢复弹幕（上游 21242de6）：受弹幕开关约束，关着就不要自作主张打开
    if (showDanmakuState.value) {
      danmakuController?.resume();
    }
  }

  /// 聊天栏始终滚动到底部
  void chatScrollToBottom() {
    if (scrollController.hasClients) {
      // 如果手动上拉过，就不自动滚动到底部
      if (disableAutoScroll.value) {
        return;
      }
      scrollController.jumpTo(scrollController.position.maxScrollExtent);
    }
  }

  /// 初始化弹幕接收事件
  void initDanmau() {
    liveDanmaku.onMessage = onWSMessage;
    liveDanmaku.onClose = onWSClose;
    liveDanmaku.onReady = onWSReady;
  }

  /// 接收到WebSocket信息
  void onWSMessage(LiveMessage msg) async {
    if (msg.type == LiveMessageType.chat) {
      // 关键词屏蔽检查
      for (var keyword in AppSettingsController.instance.shieldList) {
        Pattern? pattern;
        if (Utils.isRegexFormat(keyword)) {
          String removedSlash = Utils.removeRegexFormat(keyword);
          try {
            pattern = RegExp(removedSlash);
          } catch (e) {
            // should avoid this during add keyword
            Log.d("关键词：$keyword 正则格式错误");
          }
        } else {
          pattern = keyword;
        }
        if (pattern != null && msg.message.contains(pattern)) {
          Log.d("关键词：$keyword\n已屏蔽消息内容：${msg.message}");
          return;
        }
      }

      // 当前直播间关键词屏蔽检查
      for (var keyword in followUserBlock.value!.blockWords) {
        Pattern? pattern;
        if (Utils.isRegexFormat(keyword)) {
          String removedSlash = Utils.removeRegexFormat(keyword);
          try {
            pattern = RegExp(removedSlash);
          } catch (e) {
            Log.d("关键词：$keyword 正则格式错误");
          }
        } else {
          pattern = keyword;
        }
        if (pattern != null && msg.message.contains(pattern)) {
          Log.d("关键词：$keyword\n已屏蔽${site.id}_$roomId消息内容：${msg.message}");
          return;
        }
      }
      // 当前直播间发言用户屏蔽
      // todo: 更精细化的uid匹配
      var accountInBlock = followUserBlock.value!.blockAccounts.any((item) => item.name == msg.userName);
      if (accountInBlock) {
        return;
      }

      //  messages.length>n 预加载部分弹幕后启用去重功能
      if (AppSettingsController.instance.danmakuMaskEnable.value && messages.length > 50) {
        danmakuBuffer.add(msg);
      } else {
        if (messages.length > _kMaxChatMessageCount && !disableAutoScroll.value) {
          messages.removeAt(0);
        }
        messages.add(msg);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => chatScrollToBottom(),
        );
        if (!liveStatus.value || isBackground) {
          return;
        }

        addDanmaku([
          DanmakuContentItem(
            msg.message,
            color: Color.fromARGB(
              255,
              msg.color.r,
              msg.color.g,
              msg.color.b,
            ),
            // 表情包（目前仅 B 站下发）：交给渲染层把 [占位符] 换成图片
            extra: msg.emoticons,
          ),
        ]);
      }
    } else if (msg.type == LiveMessageType.online) {
      online.value = msg.data;
    } else if (msg.type == LiveMessageType.superChat) {
      // set newest sc at the top， limit 20 better I think
      // unique ensures from front
      // 没想到 huya-data居然会有时间戳不准的问题
      LiveSuperChatMessage scData = msg.data;
      bool contain = superChats.any(
        (s) => s.price == scData.price && s.userName == scData.userName && s.message == scData.message,
      );
      if (!contain) {
        superChats.insert(0, msg.data);
        if (superChats.length > 20) {
          superChats.removeRange(20, superChats.length);
        }
        // 全屏下显示15s
        if (AppSettingsController.instance.autoShowFullSCEnable.value) {
          showSuperChatSheet(duration: 15);
        }
      }
    }
  }

  /// 添加当前房间屏蔽词
  void addCurBlockWord(String word) {
    // 为剥离getx做准备
    if (!followUserBlock.value!.blockWords.contains(word) && word != "") {
      followUserBlock.value!.blockWords.add(word);
      FollowBlockService.instance.addBlockWord(siteId: site.id, roomId: roomId, word: word);
      followUserBlock.refresh();
    }
    SmartDialog.showToast("已屏蔽词:$word");
  }

  void delCurBlockWord(String word) {
    if (followUserBlock.value!.blockWords.contains(word)) {
      followUserBlock.value!.blockWords.remove(word);
      FollowBlockService.instance.removeBlockWord(siteId: site.id, roomId: roomId, word: word);
      followUserBlock.refresh();
    }
  }

  /// 添加当前房间屏蔽用户
  void addCurBlockAccount(String accName) {
    bool exists = followUserBlock.value!.blockAccounts.any((acc) => acc.name == accName);
    if (!exists && accName != "") {
      //todo: temp use uid == 0
      var accInMessage = messages.firstWhereOrNull((e) => e.userName == accName);
      var accId = accInMessage?.userId ?? "0";
      var acc = FollowUserBlockAccount(uid: accId, name: accName);
      followUserBlock.value!.blockAccounts.add(acc);
      FollowBlockService.instance.addBlockAccount(siteId: site.id, roomId: roomId, account: acc);
      followUserBlock.refresh();
    }
    SmartDialog.showToast("已屏蔽用户:$accName");
  }

  void delCurBlockAccount(String accName) {
    bool exists = followUserBlock.value!.blockAccounts.any((acc) => acc.name == accName);
    if (exists) {
      followUserBlock.value!.blockAccounts.removeWhere((e) => e.name == accName);
      FollowBlockService.instance.removeBlockAccount(siteId: site.id, roomId: roomId, name: accName);
      followUserBlock.refresh();
    }
  }

  /// 添加一条系统消息
  void addSysMsg(String msg) {
    messages.add(
      LiveMessage(
        type: LiveMessageType.chat,
        userName: "LiveSysMessage",
        message: msg,
        color: LiveMessageColor.white,
      ),
    );
  }

  /// 接收到WebSocket关闭信息
  void onWSClose(String msg) {
    addSysMsg(msg);
  }

  /// WebSocket准备就绪
  void onWSReady() {
    addSysMsg("弹幕服务器连接正常");
  }

  /// 启动开播时长计时器：仅当设置=开播时长、真实直播中且拿到开播时间戳时生效。
  void startLiveDurationTimer() {
    liveDurationTimer?.cancel();
    liveDurationTimer = null;
    liveDurationText.value = "";
    if (AppSettingsController.instance.followTimeMode.value != FollowTimeMode.liveStartTime) {
      return;
    }
    final detail = this.detail.value;
    if (detail == null || !detail.status || detail.startTime == null) {
      return;
    }
    final startTime = detail.startTime!;
    void update() {
      final diff = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(startTime * 1000),
      );
      // 时钟回拨/服务端时间戳异常时 diff 可能为负，避免显示 -xx:xx:xx
      liveDurationText.value = diff.isNegative ? "00:00:00" : diff.toHHMMSS();
    }

    update();
    liveDurationTimer = Timer.periodic(const Duration(seconds: 1), (_) => update());
  }

  /// 加载直播间信息
  void loadData() async {
    try {
      SmartDialog.showLoading(msg: "");
      loadError.value = false;
      addSysMsg("正在读取直播间信息");
      detail.value = await site.liveSite.getRoomDetail(roomId: roomId);

      if (site.id == Constant.kDouyin) {
        // 1.6.0之前收藏的WebRid
        // 1.6.0收藏的RoomID
        // 1.6.0之后改回WebRid
        if (detail.value!.roomId != roomId) {
          var oldId = roomId;
          rxRoomId.value = detail.value!.roomId;
          if (followed.value) {
            // 更新关注列表
            DBService.instance.deleteFollow("${site.id}_$oldId");
            DBService.instance.addFollow(
              FollowUser(
                id: "${site.id}_$roomId",
                roomId: roomId,
                siteId: site.id,
                userName: detail.value!.userName,
                face: detail.value!.userAvatar,
                addTime: DateTime.now(),
              ),
            );
          } else {
            followed.value = DBService.instance.getFollowExist("${site.id}_$roomId");
          }
        }
      }

      addHistory();
      // 确认房间关注状态
      followed.value = FollowService.instance.getFollowExist("${site.id}_$roomId");
      online.value = detail.value!.online;
      liveStatus.value = detail.value!.status || detail.value!.isRecord;
      followUserBlock.value = FollowBlockService.instance.getBlock(siteId: site.id, roomId: roomId);
      if (liveStatus.value) {
        getSuperChatMessage();
        getPlayQualities();
        addSysMsg("开始连接弹幕服务器");
        initDanmau();
        liveDanmaku.start(detail.value?.danmakuData);
      }
      if (detail.value!.isRecord) {
        addSysMsg("当前主播未开播，正在轮播录像");
      }
      startLiveDurationTimer();
    } catch (e) {
      Log.logPrint(e);
      //SmartDialog.showToast(e.toString());
      loadError.value = true;
      if (e is Error) {
        error = e;
      }
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
    }
  }

  /// 初始化播放器
  void getPlayQualities() async {
    currentQuality = -1;

    try {
      var playQualities = await site.liveSite.getPlayQualities(detail: detail.value!);

      if (playQualities.isEmpty) {
        SmartDialog.showToast("无法读取播放清晰度");
        return;
      }
      qualities.assignAll(playQualities);
      var qualityLevel = await getQualityLevel();
      if (qualityLevel == 2) {
        //最高
        currentQuality = 0;
      } else if (qualityLevel == 0) {
        //最低
        currentQuality = playQualities.length - 1;
      } else {
        //中间值
        int middle = (playQualities.length / 2).floor();
        currentQuality = middle;
      }
      await getPlayUrl();
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("无法读取播放清晰度");
    }
  }

  Future<int> getQualityLevel() async {
    var qualityLevel = AppSettingsController.instance.qualityLevel.value;
    try {
      var connectivityResult = await (Connectivity().checkConnectivity());
      if (connectivityResult.first == ConnectivityResult.mobile) {
        qualityLevel = AppSettingsController.instance.qualityLevelCellular.value;
      }
    } catch (e) {
      Log.logPrint(e);
    }
    return qualityLevel;
  }

  /// ② 批次 B（1.08.84 / ISS-291）：错误周期内「自动刷新播放地址」的**每源预算**。
  ///
  /// 缺陷：`mediaEnd` / `mediaError` 的重试只 `setPlayer()` **复用旧地址**——源站换址
  /// （token 过期 / 调度变化）时会一直重试死链，直到遍历完线路才判「播放失败」。
  /// 修复：每个源在错误周期内**至多一次**真刷新 `getPlayUrl()`。
  ///
  /// 为何「每源预算 = 1」而非 flag + playing 复位（N1）：`playing` 在 `play()` 发出即真
  /// （pc L2697-2698），叠加 `getPlayUrl` 内 `mediaErrorRetryCount = 0` ⇒ flag 形会无限
  /// 刷新循环；预算形天然有界。
  /// 初值必须写在**声明处**（§11.6 A-1）：冷启动走 `getPlayQualities → getPlayUrl`（L702），
  /// 不经任何复位点；**禁**在 `initializePlayer` / `getPlayUrl` / `initPlaylist` 内复位
  /// （自复位 = 无界，C-1 有 grep 反例断言钉住）。
  /// 复位点仅 4 类（R3-1 / R4-1）：用户主动换线路（`changePlayLine(userInitiated: true)`）、
  /// `refreshRoom`、切清晰度（`switchQuality`，两 UI 入口共用）、`onClose`。
  int _playUrlRefreshBudget = kPlayUrlRefreshBudgetPerSource;

  /// 拉取当前清晰度的播放地址并走既有起播路径（进房 / 切清晰度 / ② ISS-291 错误周期刷新共用）。
  ///
  /// 返回 `true` = 已拿到地址并已走既有 open 路径（`initPlaylist`）；
  /// 返回 `false` = 失败（含**空址早退**——原实现只 toast 不抛，S5-1 要求可判失败，
  /// 便于调用方回落既有重试/换线，不得静默死端）。
  /// ⚠️ 本函数**仍会抛**（`qualities[currentQuality]` 越界——`currentQuality=-1` 可达
  /// L680/L685-688、`detail.value!`、站点网络异常）：抛出语义保持基线不变
  /// （`getPlayQualities` L703 的 catch 依赖它弹「无法读取播放清晰度」），
  /// 故 ② 的新调用点（mediaEnd / mediaError）必须自带 try-catch（S5-2 强制项）。
  Future<bool> getPlayUrl() async {
    currentQualityInfo.value = qualities[currentQuality].quality;
    currentLineInfo.value = "";
    currentLineIndex = -1;
    var playUrl = await site.liveSite.getPlayUrls(detail: detail.value!, quality: qualities[currentQuality]);
    if (playUrl.urls.isEmpty) {
      SmartDialog.showToast("无法读取播放地址");
      return false;
    }
    playUrls.assignAll(playUrl.urls); // 深拷贝
    playHeaders = playUrl.headers;
    currentLineIndex = 0;
    currentLineInfo.value = "线路${currentLineIndex + 1}";
    //重置错误次数
    mediaErrorRetryCount = 0;
    initPlaylist();
    return true;
  }

  /// 换线路（自动 / 用户共用入口）。
  ///
  /// [userInitiated]：② 批次 B（ISS-291 / R3-1）——**仅用户主动换线路**才复位每源刷新预算。
  /// 自动换线（`mediaEnd` / `mediaError` 遍历线路）**必须不传**：`getPlayUrl` 会把
  /// `currentLineIndex = 0`（L733），若自动换线也复位，≥3 线路全失败的源会在
  /// 「刷新 → 2 次重试 → 自动换线(复位预算) → 刷新…」间摆动，**永不触末线判据
  /// （L820/L846）= 无界循环**（R3-1 P0）；不复位时 index 单调递增 ⇒ 有界（§11.5 A）。
  void changePlayLine(int index, {bool userInitiated = false}) {
    currentLineIndex = index;
    //重置错误次数
    mediaErrorRetryCount = 0;
    if (userInitiated) {
      // 用户换了线路 = 新错误周期起点，重新给一次真刷新机会。
      _playUrlRefreshBudget = kPlayUrlRefreshBudgetPerSource;
    }
    setPlayer();
  }

  /// 构造当前线路的播放列表（进房 / 换线路共用，保证两处口径一致）。
  List<Media> buildPlayerMediaList() {
    return playUrls.map((url) {
      var finalUrl = url;
      if (AppSettingsController.instance.playerForceHttps.value) {
        finalUrl = finalUrl.replaceAll("http://", "https://");
      }
      return Media(finalUrl, httpHeaders: playHeaders);
    }).toList();
  }

  void initPlaylist() async {
    currentLineInfo.value = "线路${currentLineIndex + 1}";
    errorMsg.value = "";

    final mediaList = buildPlayerMediaList();

    // 初始化播放器并设置 ao 参数
    await initializePlayer();

    tlMarkOpen();
    // VSR 起播门控（方案 20261111）：Windows + VSR 开启时先不自动起播，
    // 待 player_controller 按自适应倍数把 vf 挂好后再 play()——避免起播后重挂 vf 触发 playback restart。
    await player.open(Playlist(mediaList), play: !vsrDeferPlayPending);
  }

  void setPlayer() async {
    currentLineInfo.value = "线路${currentLineIndex + 1}";
    errorMsg.value = "";

    // 换线路 / 出错重试同样走「挂好链再起播」（阶段4 复核发现的既有缺口）：
    // 新线路分辨率与当前不同时，jump 会在**播放中**改 vf → 一次可见重载。
    // 门控适用时由 player_controller 的 openSourceGated 接管：改用 open(play:false)
    // （不能只靠 jump——media_kit 的 stream.width/height 带 distinct，同分辨率不发尺寸
    // 事件 → 门控只能等超时，切线路会白卡几秒），链挂好后再自动起播。
    // 就绪门（阶段4 定向复验 G）：换线路/出错重试也武装遮罩/声音门——
    // 下面 openSourceGated（VSR 路径）与 jump（非 VSR 路径）都会触发一次重载；
    // _tlMark 按 key 去重，重复调用无害。
    // 1.08.87（ISS-317）：传 `switchLine: true`——换线路路径的 jump 不重发 playing，
    // 允许就绪门以「restart 完成 ∧ 在播」补位（进房/首开路径不传，行为零变）。
    tlMarkOpen(switchLine: true);
    // [APPLY] 覆盖「换线路 + 出错重试」两路（openSourceGated 与非 VSR 的 jump 都走这里，
    // 阶段4 复核：原来打在 openSourceGated 内、非 VSR 路径会漏）。
    // R4 4a-2：换源留痕收拢到中枢（原为散点 raw log；trace-only，零 I/O）。
    applyPipelineChange('switch-line/retry', norm: false, vsr: false);
    if (await openSourceGated(buildPlayerMediaList(), index: currentLineIndex)) {
      return;
    }
    try {
      await player.jump(currentLineIndex);
    } catch (e) {
      // media_kit 对已 dispose 的 player 会在入口断言；setPlayer 是 void async，
      // 未捕获会变成异步异常（复核建议包一层）。
      Log.w('换线路失败: $e');
      // 复验 P2：非退房场景的真实失败不能静默（否则 UI 停在「线路N」+ 无提示 + 不重试）。
      errorMsg.value = "换线路失败";
    }
  }

  @override
  void mediaEnd() async {
    super.mediaEnd();
    // ② 批次 B（ISS-291 / R4-4）：既有「setPlayer 复用旧地址」重试**之前**，先花每源预算
    // 做一次真刷新——位置写死在 `count < 2` 分支**之前**（写进分支内 = 刷新永不生效的 no-op）。
    if (_playUrlRefreshBudget > 0) {
      _playUrlRefreshBudget -= 1;
      // 复核 P1（批次 B ②，实现复核轮1）：`getPlayUrl` 开头会把 `currentLineIndex` 置 -1
      // （既有行为，≈L756），**失败路径不恢复** ⇒ 若在此直接回落，`setPlayer()` 与**末线判据**
      // 都会以 index=-1 执行（Playlist(index:-1) → jump(-1) 抛 → 「换线路失败」；末线判据失配
      // ⇒ 单线路源错过 `liveStatus=false`）= 静默死端变体。故**消耗块内先快照、失败即回写**。
      final prevLineIndex = currentLineIndex;
      final prevLineInfo = currentLineInfo.value;
      bool refreshed = false;
      try {
        refreshed = await getPlayUrl();
      } catch (e) {
        // S5-2：call-site try-catch **强制**——`getPlayUrl` 内 `qualities[currentQuality]`
        // （currentQuality=-1 可达 → RangeError）与 `detail.value!` 都会抛；本方法是
        // `void … async`，未捕获即成**未捕获异步异常**，且后续重试/换线全丢。
        Log.w("播放结束：刷新播放地址异常 → 回落既有重试: $e");
      }
      if (refreshed) {
        // 成功 → return（getPlayUrl 自带 initPlaylist→open，**不得**再 setPlayer，
        // M2：否则双 open）；预算已耗 ⇒ 本周期后续不再刷新。
        Log.d("播放结束：已刷新播放地址（每源预算）");
        return;
      }
      // P1 修复：失败回落前**回写** index/lineInfo，令既有重试与末线判据回到刷新前状态。
      // P3（复核轮2）：`await` 窗口内用户若**并发**换线/切清晰度，其写入的 index 已被改变
      // （≥0）——此时**不得**回写覆盖用户意图；仅当仍为本函数置下的 -1 时回写。
      if (currentLineIndex < 0) {
        currentLineIndex = prevLineIndex;
        currentLineInfo.value = prevLineInfo;
      }
      Log.w("播放结束：刷新播放地址失败 → 回落既有重试/换线（S5-1）");
    }
    if (mediaErrorRetryCount < 2) {
      Log.d("播放结束，尝试第${mediaErrorRetryCount + 1}次刷新");
      if (mediaErrorRetryCount == 1) {
        //延迟一秒再刷新
        await Future.delayed(const Duration(seconds: 1));
      }
      mediaErrorRetryCount += 1;
      //刷新一次
      setPlayer();
      return;
    }

    Log.d("播放结束");
    // 遍历线路，如果全部链接都断开就是直播结束了
    if (playUrls.length - 1 == currentLineIndex) {
      liveStatus.value = false;
    } else {
      changePlayLine(currentLineIndex + 1);

      //setPlayer();
    }
  }

  int mediaErrorRetryCount = 0;

  @override
  void mediaError(String error) async {
    super.mediaEnd();
    // ② 批次 B（ISS-291 / R4-4）：同 mediaEnd——消耗点写死在 `count < 2` 分支**之前**。
    // 台账注：抑制窗内错误不进 mediaError ⇒ 不消耗预算（G12 × ② 交互，§11.6 S5-4）。
    if (_playUrlRefreshBudget > 0) {
      _playUrlRefreshBudget -= 1;
      // 复核 P1（同一修复，详见 mediaEnd 处注释）：失败回落前先快照、后回写 index/lineInfo。
      final prevLineIndex = currentLineIndex;
      final prevLineInfo = currentLineInfo.value;
      bool refreshed = false;
      try {
        refreshed = await getPlayUrl();
      } catch (e) {
        // S5-2：call-site try-catch 强制项（范围同 mediaEnd 的注释）。
        Log.w("播放失败：刷新播放地址异常 → 回落既有重试: $e");
      }
      if (refreshed) {
        Log.d("播放失败：已刷新播放地址（每源预算）");
        return;
      }
      // P3（复核轮2）：仅当 index 仍为本函数置下的 -1 时回写（勿覆盖并发用户换线/切清晰度）。
      if (currentLineIndex < 0) {
        currentLineIndex = prevLineIndex;
        currentLineInfo.value = prevLineInfo;
      }
      Log.w("播放失败：刷新播放地址失败 → 回落既有重试/换线（S5-1）");
    }
    if (mediaErrorRetryCount < 2) {
      Log.d("播放失败，尝试第${mediaErrorRetryCount + 1}次刷新");
      if (mediaErrorRetryCount == 1) {
        //延迟一秒再刷新
        await Future.delayed(const Duration(seconds: 1));
      }
      mediaErrorRetryCount += 1;
      //刷新一次
      setPlayer();
      return;
    }

    if (playUrls.length - 1 == currentLineIndex) {
      errorMsg.value = "播放失败";
      SmartDialog.showToast("播放失败:$error");
    } else {
      //currentLineIndex += 1;
      //setPlayer();
      changePlayLine(currentLineIndex + 1);
    }
  }

  /// 读取SC
  void getSuperChatMessage() async {
    try {
      var sc = await site.liveSite.getSuperChatMessage(roomId: detail.value!.roomId);
      superChats.addAll(sc);
    } catch (e) {
      Log.logPrint(e);
      addSysMsg("SC读取失败");
    }
  }

  /// 移除掉已到期的SC
  void removeSuperChats() async {
    var now = DateTime.now().millisecondsSinceEpoch;
    superChats.removeWhere((x) => x.endTime.millisecondsSinceEpoch <= now);
  }

  /// 添加历史记录
  void addHistory() {
    if (detail.value == null) {
      return;
    }
    var id = "${site.id}_$roomId";
    History history = History(
      id: id,
      roomId: roomId,
      siteId: site.id,
      userName: detail.value?.userName ?? "",
      face: detail.value?.userAvatar ?? "",
      updateTime: DateTime.now(),
    );
    HistoryService.instance.start(history);
  }

  /// 关注用户
  Future<void> followUser() async {
    if (detail.value == null) {
      return;
    }
    var id = "${site.id}_$roomId";
    var historyDurationSec = HistoryService.instance.getHistoryDurationSec(followUserId: id);
    await FollowService.instance.addFollow(
      FollowUser(
        id: id,
        roomId: roomId,
        siteId: site.id,
        userName: detail.value?.userName ?? "",
        face: detail.value?.userAvatar ?? "",
        addTime: DateTime.now(),
        lastWatchTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        watchDurationSec: historyDurationSec,
      )
        ..liveStatus.value = liveStatus.value ? 2 : 1
        ..cover.value = detail.value?.cover ?? "",
    );
    followed.value = true;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
  }

  /// 取消关注用户
  void removeFollowUser() async {
    if (detail.value == null) {
      return;
    }
    if (!await Utils.showAlertDialog("确定要取消关注该用户吗？", title: "取消关注")) {
      return;
    }

    var id = "${site.id}_$roomId";
    await FollowService.instance.removeFollowUser(id);
    followed.value = false;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
  }

  void share() {
    if (detail.value == null) {
      return;
    }
    SharePlus.instance.share(ShareParams(text: detail.value!.url));
  }

  void copyUrl() {
    if (detail.value == null) {
      return;
    }
    Utils.copyToClipboard(detail.value!.url);
    SmartDialog.showToast("已复制直播间链接");
  }

  Future<void> visitWebLive() async {
    Uri uri = Uri.parse(detail.value!.url);
    if (await canLaunchUrl(uri) || runningInSandbox()) {
      await launchUrl(uri);
    } else {
      throw '无法打开网页 $uri';
    }
  }

  /// 底部打开播放器设置
  void showDanmuSettingsSheet() {
    Utils.showBottomSheet(
      title: "弹幕设置",
      child: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          DanmuSettingsView(
            danmakuController: danmakuController,
            // 斗鱼专属项只在斗鱼直播间显示
            showDouyuOptions: site.id == "douyu",
            onTapDanmuShield: () {
              Get.back();
              showFollowBlockShield();
            },
          ),
        ],
      ),
    );
  }

  void showVolumeSlider(BuildContext targetContext) {
    SmartDialog.showAttach(
      targetContext: targetContext,
      alignment: Alignment.topCenter,
      displayTime: const Duration(seconds: 3),
      maskColor: const Color(0x00000000),
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            borderRadius: AppStyle.radius12,
            color: Theme.of(context).cardColor,
          ),
          padding: AppStyle.edgeInsetsA4,
          child: Obx(
            () => SizedBox(
              width: 200,
              child: Slider(
                min: 0,
                max: 100,
                value: AppSettingsController.instance.playerVolume.value,
                onChanged: (newValue) {
                  player.setVolume(newValue);
                  AppSettingsController.instance.setPlayerVolume(newValue);
                },
              ),
            ),
          ),
        );
      },
    );
  }

  /// 切清晰度（两个 UI 入口共用：`showQualitySheet`（竖屏，L1012-1015）与
  /// `player_controls.showQualitesInfo`（横屏右侧栏——R4-1 新发现的第二入口 L770-772，
  /// 不经本类 sheet））。
  ///
  /// ② 批次 B（ISS-291）：切清晰度 = 新源 ⇒ 复位每源刷新预算；两入口共用本方法，
  /// 既堵住桌面端漏复位（R4-1），又让「预算写点」保持 7 处（声明 + 2 消耗 + 4 复位）。
  Future<void> switchQuality(int index) async {
    currentQuality = index;
    _playUrlRefreshBudget = kPlayUrlRefreshBudgetPerSource;
    await getPlayUrl();
  }

  void showQualitySheet() {
    Utils.showBottomSheet(
      title: "切换清晰度",
      child: RadioGroup(
        groupValue: currentQuality,
        onChanged: (e) async {
          Get.back();
          // ② 批次 B：切清晰度入口统一走 switchQuality（内含每源预算复位，R4-1）。
          await switchQuality(e ?? 0);
        },
        child: ListView.builder(
          itemCount: qualities.length,
          itemBuilder: (_, i) {
            var item = qualities[i];
            return RadioListTile(
              value: i,
              title: Text(item.quality),
            );
          },
        ),
      ),
    );
  }

  void showPlayUrlsSheet() {
    Utils.showBottomSheet(
      title: "切换线路",
      child: RadioGroup(
        groupValue: currentLineIndex,
        onChanged: (e) {
          Get.back();
          //currentLineIndex = i;
          //setPlayer();
          // ② 批次 B（R3-1）：用户主动换线路 ⇒ 传 userInitiated 复位每源刷新预算。
          changePlayLine(e ?? 0, userInitiated: true);
        },
        child: ListView.builder(
          itemCount: playUrls.length,
          itemBuilder: (_, i) {
            return RadioListTile(
              value: i,
              title: Text("线路${i + 1}"),
              secondary: Text(
                playUrls[i].contains(".flv") ? "FLV" : "HLS",
              ),
            );
          },
        ),
      ),
    );
  }

  void showPlayerSettingsSheet() {
    Utils.showBottomSheet(
      title: "画面尺寸",
      child: Obx(
        () => ListView(
          padding: AppStyle.edgeInsetsV12,
          children: [
            RadioGroup(
              groupValue: AppSettingsController.instance.scaleMode.value,
              onChanged: (e) {
                AppSettingsController.instance.setScaleMode(e ?? 0);
                updateScaleMode();
              },
              child: Column(
                children: [
                  RadioListTile(
                    value: 0,
                    title: const Text("适应"),
                    visualDensity: VisualDensity.compact,
                  ),
                  RadioListTile(
                    value: 1,
                    title: const Text("拉伸"),
                    visualDensity: VisualDensity.compact,
                  ),
                  RadioListTile(
                    value: 2,
                    title: const Text("铺满"),
                    visualDensity: VisualDensity.compact,
                  ),
                  RadioListTile(
                    value: 3,
                    title: const Text("16:9"),
                    visualDensity: VisualDensity.compact,
                  ),
                  RadioListTile(
                    value: 4,
                    title: const Text("4:3"),
                    visualDensity: VisualDensity.compact,
                  ),
                  RadioListTile(
                    value: 5,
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

  void showAspectRatioSheet() {
    final widthController = TextEditingController(text: AppSettingsController.instance.aspectWidth.value.toString());
    final heightController = TextEditingController(text: AppSettingsController.instance.aspectHeight.value.toString());
    Utils.showBottomSheet(
      title: "自定义缩放比例",
      child: Padding(
        padding: AppStyle.edgeInsetsH16,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: widthController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: "宽",
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                AppStyle.hGap12,
                const Text("x", style: TextStyle(fontSize: 18)),
                AppStyle.hGap12,
                Expanded(
                  child: TextField(
                    controller: heightController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: "高",
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            AppStyle.vGap12,
            TextButton(
              onPressed: () {
                final w = int.tryParse(widthController.text) ?? 16;
                final h = int.tryParse(heightController.text) ?? 9;
                if (w <= 0 || h <= 0) return;
                AppSettingsController.instance.setAspectWidth(w);
                AppSettingsController.instance.setAspectHeight(h);
                AppSettingsController.instance.setAspectByUser(w / h);
                AppSettingsController.instance.setScaleMode(5);
                updateScaleMode();
                Get.back();
              },
              child: const Text("确定"),
            ),
          ],
        ),
      ),
    );
  }

  void showFollowBlockShield({bool blockWords = true}) {
    TextEditingController keywordController = TextEditingController();

    void addKeyword() {
      if (keywordController.text.isEmpty) {
        SmartDialog.showToast("请输入${blockWords ? "关键词" : "用户名"}");
        return;
      }
      addCurBlockWord(keywordController.text.trim());
      keywordController.text = "";
    }

    Utils.showBottomSheet(
      title: "当前主播${blockWords ? "弹幕" : "用户"}屏蔽",
      child: ListView(
        padding: AppStyle.edgeInsetsA12,
        children: [
          TextField(
            controller: keywordController,
            decoration: InputDecoration(
              contentPadding: AppStyle.edgeInsetsH12,
              border: const OutlineInputBorder(),
              hintText: "请输入${blockWords ? "关键词" : "用户名"}",
              suffixIcon: TextButton.icon(
                onPressed: addKeyword,
                icon: const Icon(Icons.add),
                label: const Text("添加"),
              ),
            ),
            onSubmitted: (e) {
              addKeyword();
            },
          ),
          AppStyle.vGap12,
          Obx(() {
            var len =
                blockWords ? followUserBlock.value!.blockWords.length : followUserBlock.value!.blockAccounts.length;
            return Text(
              "已添加$len个${blockWords ? "关键词" : "用户"}（点击移除）",
              style: Get.textTheme.titleSmall,
            );
          }),
          AppStyle.vGap12,
          Obx(() {
            final block = followUserBlock.value!;

            final List<({String label, VoidCallback onTap})> items = blockWords
                ? block.blockWords
                    .map(
                      (item) => (
                        label: item,
                        onTap: () => delCurBlockWord(item),
                      ),
                    )
                    .toList()
                : block.blockAccounts
                    .map(
                      (item) => (
                        label: item.name,
                        onTap: () => delCurBlockAccount(item.name),
                      ),
                    )
                    .toList();

            return Wrap(
              runSpacing: 12,
              spacing: 12,
              children: items
                  .map(
                    (item) => InkWell(
                      borderRadius: AppStyle.radius24,
                      onTap: item.onTap,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey),
                          borderRadius: AppStyle.radius24,
                        ),
                        padding: AppStyle.edgeInsetsH12.copyWith(top: 4, bottom: 4),
                        child: Text(item.label, style: Get.textTheme.bodyMedium),
                      ),
                    ),
                  )
                  .toList(),
            );
          })
        ],
      ),
    );
  }

  void showFollowUserSheet() {
    Utils.showBottomSheet(
      title: "关注列表",
      child: Obx(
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
                      playing: rxSite.value.id == item.siteId && rxRoomId.value == item.roomId,
                      onTap: () {
                        Get.back();
                        resetRoom(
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
      ),
    );
  }

  // 弹出sc列表
  void showSuperChatSheet({int? duration}) {
    if (fullScreenState.value || showMessagePanel.value == false) {
      if (isVertical.value && duration == null) {
        // 不适配竖屏直播间
        Utils.showBottomSheet(
          title: "SC列表",
          child: Obx(
            () => Stack(
              children: [
                ListView.separated(
                  padding: AppStyle.edgeInsetsA12,
                  itemCount: superChats.length,
                  separatorBuilder: (_, i) => AppStyle.vGap12,
                  itemBuilder: (_, i) {
                    var item = superChats[i];
                    return SuperChatCard(
                      item,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      } else {
        // 完全封装
        Utils.showScRightDialog(
          title: duration == null ? "SC列表" : null,
          duration: duration,
          child: Obx(
            () => Stack(
              children: [
                ListView.separated(
                  padding: AppStyle.edgeInsetsA12,
                  itemCount: duration == null ? superChats.length : math.min(superChats.length, 3),
                  separatorBuilder: (_, i) => AppStyle.vGap12,
                  itemBuilder: (_, i) {
                    var item = superChats[i];
                    return SuperChatCard(
                      item,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      }
    }
  }

  void showAutoExitSheet() {
    if (AppSettingsController.instance.autoExitEnable.value && !delayAutoExit.value) {
      SmartDialog.showToast("已设置了全局定时关闭");
      return;
    }
    Utils.showBottomSheet(
      title: "定时关闭",
      child: ListView(
        children: [
          Obx(
            () => SwitchListTile(
              title: Text(
                "启用定时关闭",
                style: Get.textTheme.titleMedium,
              ),
              value: autoExitEnable.value,
              onChanged: (e) {
                autoExitEnable.value = e;

                setAutoExit();
                //controller.setAutoExitEnable(e);
              },
            ),
          ),
          Obx(
            () => ListTile(
              enabled: autoExitEnable.value,
              title: Text(
                "自动关闭时间：${autoExitMinutes.value ~/ 60}小时${autoExitMinutes.value % 60}分钟",
                style: Get.textTheme.titleMedium,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                var value = await showTimePicker(
                  context: Get.context!,
                  initialTime: TimeOfDay(
                    hour: autoExitMinutes.value ~/ 60,
                    minute: autoExitMinutes.value % 60,
                  ),
                  initialEntryMode: TimePickerEntryMode.inputOnly,
                  builder: (_, child) {
                    return MediaQuery(
                      data: Get.mediaQuery.copyWith(
                        alwaysUse24HourFormat: true,
                      ),
                      child: child!,
                    );
                  },
                );
                if (value == null || (value.hour == 0 && value.minute == 0)) {
                  return;
                }
                var duration = Duration(hours: value.hour, minutes: value.minute);
                autoExitMinutes.value = duration.inMinutes;
                AppSettingsController.instance.setRoomAutoExitDuration(autoExitMinutes.value);
                //setAutoExitDuration(duration.inMinutes);
                setAutoExit();
              },
            ),
          ),
        ],
      ),
    );
  }

  void openNativeAPP() async {
    var naviteUrl = "";
    var webUrl = "";
    if (site.id == Constant.kBiliBili) {
      naviteUrl = "bilibili://live/${detail.value?.roomId}";
      webUrl = "https://live.bilibili.com/${detail.value?.roomId}";
    } else if (site.id == Constant.kDouyin) {
      var args = detail.value?.danmakuData as DouyinDanmakuArgs;
      naviteUrl = "snssdk1128://webcast_room?room_id=${args.roomId}";
      webUrl = "https://live.douyin.com/${args.webRid}";
    } else if (site.id == Constant.kHuya) {
      var args = detail.value?.danmakuData as HuyaDanmakuArgs;
      naviteUrl =
          "yykiwi://homepage/index.html?banneraction=https%3A%2F%2Fdiy-front.cdn.huya.com%2Fzt%2Ffrontpage%2Fcc%2Fupdate.html%3Fhyaction%3Dlive%26channelid%3D${args.subSid}%26subid%3D${args.subSid}%26liveuid%3D${args.subSid}%26screentype%3D1%26sourcetype%3D0%26fromapp%3Dhuya_wap%252Fclick%252Fopen_app_guide%26&fromapp=huya_wap/click/open_app_guide";
      webUrl = "https://www.huya.com/${detail.value?.roomId}";
    } else if (site.id == Constant.kDouyu) {
      naviteUrl =
          "douyulink://?type=90001&schemeUrl=douyuapp%3A%2F%2Froom%3FliveType%3D0%26rid%3D${detail.value?.roomId}";
      webUrl = "https://www.douyu.com/${detail.value?.roomId}";
    }
    try {
      await launchUrlString(naviteUrl, mode: LaunchMode.externalApplication);
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("无法打开APP，将使用浏览器打开");
      await launchUrlString(webUrl, mode: LaunchMode.externalApplication);
    }
  }

  /// 把斗鱼弹幕的过滤设置（显示全部 / 等级屏蔽）应用到当前弹幕客户端。
  /// 每次创建/重建 liveDanmaku 后都要调用（onInit 与 resetRoom），否则设置会丢。
  void _applyDouyuDanmakuConfig() {
    final danmaku = liveDanmaku;
    if (danmaku is DouyuDanmaku) {
      danmaku.showAll = AppSettingsController.instance.douyuShowAllDanmaku.value;
      danmaku.minLevel = AppSettingsController.instance.douyuDanmakuMinLevel.value;
    }
  }

  /// 长按画面时的处理器（由页面在 build 时按「当帧布局」设置）：
  /// 非全屏 + 右侧面板覆盖式收起态 → 划出弹幕栏；否则走关注列表。
  /// 为 null（如全屏）时由调用方直接走关注列表。
  void Function()? videoLongPressHandler;

  /// ab流融合
  // todo: fix huya stream issue and localStorage
  // 其他流融合软件(obs)的做法, ffmpeg融合, 对gpu要求很高
  // 或许其他办法...
  Future<void> setABStream() async {
    var res = await Utils.showEditTextDialog(
      '',
      title: '请输入B流直播间',
    );
    if (res != null) {
      var parseResult = await UrlParse.instance.parse(res);
      if (parseResult.isEmpty || parseResult.first == "") {
        SmartDialog.showToast("无法解析此链接");
        return;
      }
      Site site = parseResult[1];
      String roomId = parseResult.first;
      try {
        SmartDialog.showLoading(msg: "");
        var detail = await site.liveSite.getRoomDetail(roomId: roomId);
        var qualities = await site.liveSite.getPlayQualities(detail: detail);
        if (qualities.isEmpty) {
          SmartDialog.showToast("读取直链失败,无法读取清晰度");
          return;
        }
        SmartDialog.showLoading(msg: "");
        var playUrl = await site.liveSite.getPlayUrls(detail: detail, quality: qualities.first);
        SmartDialog.dismiss(status: SmartStatus.loading);
        if (playUrl.urls.isEmpty) {
          SmartDialog.showToast("读取直链失败");
          return;
        }
        var pp = player.platform as NativePlayer;
        // https://mpv.io/manual/stable/#options-user-agent huya_need but not useful
        if (playUrl.headers != null) {
          for (final entry in playUrl.headers!.entries) {
            await pp.command([
              'change-list',
              'http-header-fields',
              'append',
              '${entry.key}: ${entry.value}',
            ]);
          }
        }
        var tracks = player.state.tracks.audio;
        if (tracks.isNotEmpty) {
          // set audio_track needs audio list get to init
          await player.setAudioTrack(AudioTrack.uri(playUrl.urls.last));
        }
        // use danmaku of b's stream
        setABDanmaku(site: site, detail: detail);
        abStreamState.value = true;
        debugPrint('tracks: ${player.state.tracks.audio}');
        debugPrint('selected: ${player.state.track.audio}');
      } catch (e) {
        SmartDialog.dismiss(status: SmartStatus.loading);
        SmartDialog.showToast("读取直链失败");
        Log.e('b_stream_error: $e');
        return;
      }
    }
  }

  /// 使用b流的弹幕源
  void setABDanmaku({required Site site, required LiveRoomDetail detail}) {
    // 替换前先停止旧的，避免多个弹幕实例同时运行
    liveDanmaku.stop();
    liveDanmaku = site.liveSite.getDanmaku();
    rustDanmakuMask.reset();
    initDanmau();
    liveDanmaku.start(detail.danmakuData);
  }
  void resetRoom(Site site, String roomId) async {
    // 切房/重进：复位"视频分辨率 + 覆盖式滞回记忆"，避免沿用上一房的值（切房不走 onInit）
    panelOverlayActive = false;
    panelDragActive = false;
    panelManualOverride = false; // 手动宽度只作用于当前房间，换房恢复自适应
    panelLayoutOverride = kPanelOverrideAuto; // 形态覆盖（强制分栏/悬浮）也只作用于当前房间
    panelOverlayOpen.value = false; // 覆盖层展开中切房 → 新房不要带着展开态
    videoWidthRx.value = 0;
    videoHeightRx.value = 0;
    if (this.site == site && this.roomId == roomId) {
      return;
    }

    rxSite.value = site;
    rxRoomId.value = roomId;

    // 清除全部消息
    liveDanmaku.stop();
    messages.clear();
    superChats.clear();
    danmakuController?.clear();
    // 表情包是分房间下发的，换房间后上一个房间的合成位图没有复用价值
    DanmakuEmoticonRenderer.clearCache();

    // 重新设置LiveDanmaku
    liveDanmaku = site.liveSite.getDanmaku();
    // 重建后必须重套用斗鱼弹幕过滤设置（否则设置会丢、开关看似失效）
    _applyDouyuDanmakuConfig();
    rustDanmakuMask.reset();

    // 停止播放
    await player.stop();

    // 重置AB同步
    // 2026-12-14 Howe：仅在 AB 流启用过才重置（与 1.08.116 相同，保留）。
    if (abStreamState.value) {
      // 清掉 setABStream 时 append 的 http header（mpv change-list set 会替换整个列表）
      var pp = player.platform as NativePlayer;
      await pp.command(['change-list', 'http-header-fields', 'set', '']);
      await syncAudioDelay(reset: true);
      abStreamState.value = false;
    }

    // 刷新信息
    loadData();
    HistoryService.instance.reset("${site.id}_$roomId");
  }

  void copyErrorDetail() {
    Utils.copyToClipboard('''直播平台：${rxSite.value.name}
房间号：${rxRoomId.value}
错误信息：
${error?.toString()}
----------------
${error?.stackTrace}''');
    SmartDialog.showToast("已复制错误信息");
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.paused) {
      var height = MediaQuery.of(Get.context!).padding.top;
      Log.d("当前状态栏高度$height");
      Log.d("进入后台");
      //进入后台，关闭弹幕
      danmakuController?.clear();
      isBackground = true;
    } else
    //返回前台
    if (state == AppLifecycleState.resumed) {
      // update();
      var height = MediaQuery.of(Get.context!).padding.top;
      Log.d("当前状态栏高度$height");
      Log.d("返回前台");
      // 恢复弹幕（仅当用户开着弹幕；否则切后台回来会把弹幕强行打开）
      if (showDanmakuState.value) {
        danmakuController?.resume();
      }
      isBackground = false;
    }
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    // ② 批次 B（ISS-291 / R3-1）：退房复位每源刷新预算（兜底复位——防实例态残留/复用）。
    _playUrlRefreshBudget = kPlayUrlRefreshBudgetPerSource;
    scrollController.removeListener(scrollListener);
    _refreshSubscription?.cancel();
    autoExitTimer?.cancel();
    danmakuTimer?.cancel();
    liveDurationTimer?.cancel();
    _followTimeModeWorker?.dispose();
    _douyuDanmakuWorker?.dispose();
    _douyuDanmakuMinLevelWorker?.dispose();
    HistoryService.instance.stop();

    liveDanmaku.stop();
    danmakuController = null;
    // 直接退出直播间不经过 resetRoom，这里补一次：表情是分房间下发的，
    // 留在静态缓存里的源图句柄与合成位图出房间后就没有复用价值了。
    DanmakuEmoticonRenderer.clearCache();
    rustDanmakuMask.dispose();
    _unregisterHotkey();
    AppSettingsController.instance.isLive.value = false;
    super.onClose();
  }
}
