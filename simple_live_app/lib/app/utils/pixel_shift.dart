/// 防烧屏位移（OLED）：周期性、幅度极小的确定性微移，让常驻 UI 的像素轮换，
/// 摊薄 OLED 烧痕。参照康途 `pixel_shift.dart`（业界 AOD/常亮界面的通用做法：
/// 常驻内容周期性微移几像素，幅度小到肉眼几乎不可见）。
///
/// 设计要点（本仓库适配）：
/// - **纯函数 + 可测**：`pixelShiftOffset` 确定性、有界、取整像素（不引随机源）。
/// - **单一时间源**：全 app 共用一个 [PixelShiftTicker]（稳态 1 个周期 Timer + 1 个
///   对齐 Timer，共用 1 个 ValueNotifier），避免多个 `PixelShift` 实例各自起 Timer 导致跨周期错位。
/// - **默认关闭**：由设置项 `kPixelShiftEnable` 控制；关闭时 `PixelShift` 原样返回 child。
/// - **减弱动效**：读系统 `MediaQuery.disableAnimations`，开启时直接跳变（不做过渡）。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 圆周位点数（8 个方向，一圈回到起点）。
const int kPixelShiftSteps = 8;

/// 默认位移半径（px）与轮换周期（分钟）。幅度刻意很小：既摊薄老化，又不被察觉。
const int kPixelShiftAmplitude = 3;
const int kPixelShiftPeriodMinutes = 4;

/// 纯函数：给定时刻，返回该时刻应施加的位移（确定性、有界、整数像素）。
///
/// - `amplitude <= 0` → 恒为 [Offset.zero]；
/// - 幅度硬夹在 [kPixelShiftAmplitude]（避免「防烧屏把界面挪歪」）。
Offset pixelShiftOffset(
  DateTime now, {
  int amplitude = kPixelShiftAmplitude,
  int periodMinutes = kPixelShiftPeriodMinutes,
}) {
  final amp = amplitude.clamp(0, kPixelShiftAmplitude);
  if (amp == 0) return Offset.zero;
  final period = (periodMinutes <= 0 ? 1 : periodMinutes) * 60 * 1000;
  final slot = now.millisecondsSinceEpoch ~/ period;
  final angle = 2 * math.pi * (slot % kPixelShiftSteps) / kPixelShiftSteps;
  return Offset(
    (amp * math.cos(angle)).roundToDouble(),
    (amp * math.sin(angle)).roundToDouble(),
  );
}

/// 全局单一位移源：1 个 Timer 驱动，所有 [PixelShift] 共享同一个偏移。
///
/// 全 app 只有这一处计时器 —— 多实例不会因为各自起表而在跨周期瞬间错位（~60s 级）。
class PixelShiftTicker with WidgetsBindingObserver {
  PixelShiftTicker._();

  static final PixelShiftTicker instance = PixelShiftTicker._();

  /// 当前位移（关闭时为 [Offset.zero]）。监听它即可随周期重建。
  final ValueNotifier<Offset> offset = ValueNotifier<Offset>(Offset.zero);

  bool _enabled = false;
  bool _started = false;
  Timer? _periodic;
  Timer? _align;

  bool get enabled => _enabled;
  bool get isZero => offset.value == Offset.zero;

  /// 启动（幂等）：注册生命周期监听 + 对齐到下一个 slot 边界再起每分钟 Timer。
  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _alignToSlot();
  }

  /// 开关（由设置项驱动）。关闭时立刻归零。
  void setEnabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    _recompute();
    if (_enabled) {
      _alignToSlot();
    } else {
      _periodic?.cancel();
      _periodic = null;
      _align?.cancel();
      _align = null;
    }
  }

  /// 对齐：先等「到下一个 slot 边界」的时长，再起每分钟 Timer。
  /// 这样各周期起点与 `pixelShiftOffset` 的 epoch 划分一致，不会多/少走一格。
  void _alignToSlot() {
    _align?.cancel();
    if (!_enabled) return;
    final periodMs = kPixelShiftPeriodMinutes * 60 * 1000;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final toNext = periodMs - (nowMs % periodMs);
    _align = Timer(Duration(milliseconds: toNext), () {
      _recompute();
      _periodic?.cancel();
      _periodic = Timer.periodic(const Duration(minutes: 1), (_) {
        // 每分钟只做一次极轻量的「是否跨周期」检查；实际偏移由纯函数决定。
        final next = pixelShiftOffset(DateTime.now());
        if (next != offset.value) offset.value = next;
      });
    });
    _recompute();
  }

  void _recompute() {
    final next = _enabled ? pixelShiftOffset(DateTime.now()) : Offset.zero;
    if (next != offset.value) offset.value = next;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台按当前时间基对齐，避免「回来还停在旧位置」。
    if (state == AppLifecycleState.resumed && _enabled) _alignToSlot();
  }

  /// 供测试/重置用。
  void dispose() {
    _periodic?.cancel();
    _align?.cancel();
    _periodic = null;
    _align = null;
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _started = false;
    }
  }
}

/// 把 [child] 包进「按全局偏移微移」的容器。
///
/// 关闭（且偏移为零）时**原样返回 child**，不引入额外 Transform/动画开销。
class PixelShift extends StatelessWidget {
  const PixelShift({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Offset>(
      valueListenable: PixelShiftTicker.instance.offset,
      builder: (context, value, _) {
        if (value == Offset.zero) return child;
        final reduceMotion = MediaQuery.of(context).disableAnimations;
        return TweenAnimationBuilder<Offset>(
          tween: Tween<Offset>(end: value),
          duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 900),
          curve: Curves.easeInOut,
          builder: (context, v, c) => Transform.translate(offset: v, child: c),
          child: child,
        );
      },
    );
  }
}

/// 包 `AppBar` 等 `PreferredSizeWidget`：尺寸沿用内部 widget，外观做位移。
///
/// 用它替换 `appBar: AppBar(...)` → `appBar: PixelShiftBar(child: AppBar(...))`。
class PixelShiftBar extends StatelessWidget implements PreferredSizeWidget {
  const PixelShiftBar({super.key, required this.child});

  final PreferredSizeWidget child;

  @override
  Size get preferredSize => child.preferredSize;

  @override
  Widget build(BuildContext context) {
    // 同底色背衬：AppBar 位移时不露出与 AppBar 不同色的 3px 缝。
    // AppBar 底色在 app_style 里显式钉为 colorScheme.surface；此处解析同一来源。
    final bg = Theme.of(context).appBarTheme.backgroundColor ??
        Theme.of(context).colorScheme.surface;
    return ColoredBox(color: bg, child: PixelShift(child: child));
  }
}
