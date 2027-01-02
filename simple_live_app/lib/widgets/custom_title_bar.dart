import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:simple_live_app/services/window_service.dart';

/// Windows 无边框自绘标题栏（窗口融合）。
///
/// - **仅 Windows** 使用（由调用方按平台条件注入）。
/// - 随主题配色（纯色，取 `ColorScheme.surface`）。
/// - 含：整条拖拽（双击=最大化/还原）、最小化 / 最大化(还原) / 关闭 按钮。
/// - 全屏 / 小窗（[WindowService.titleBarHidden]）时自动隐藏。
class CustomTitleBar extends StatelessWidget {
  const CustomTitleBar({super.key});

  /// 标题栏高度（拖拽 / 缩放热区共用）。
  static const double barHeight = 32;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (WindowService.instance.titleBarHidden.value) {
        return const SizedBox.shrink();
      }
      final scheme = Theme.of(context).colorScheme;
      return Material(
        color: scheme.surface,
        child: SizedBox(
          height: barHeight,
          child: GestureDetector(
            onPanStart: (_) => WindowService.mainWindow.startDragging(),
            onDoubleTap: () {
              if (WindowService.mainWindow.isMaximized) {
                WindowService.mainWindow.unmaximize();
              } else {
                WindowService.mainWindow.maximize();
              }
            },
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Slive',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                _WindowButton(
                  icon: Icons.remove,
                  onTap: () => WindowService.mainWindow.minimize(),
                ),
                Obx(
                  () => _WindowButton(
                    icon: WindowService.instance.isWindowMaximized.value
                        ? Icons.filter_none
                        : Icons.crop_square,
                    onTap: () async {
                      if (WindowService.mainWindow.isMaximized) {
                        WindowService.mainWindow.unmaximize();
                      } else {
                        WindowService.mainWindow.maximize();
                      }
                    },
                  ),
                ),
                _WindowButton(
                  icon: Icons.close,
                  isClose: true,
                  onTap: () => WindowService.mainWindow.close(),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class _WindowButton extends StatelessWidget {
  const _WindowButton({
    required this.icon,
    required this.onTap,
    this.isClose = false,
  });

  final IconData icon;
  final VoidCallback onTap;
  final bool isClose;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: CustomTitleBar.barHeight,
      child: InkWell(
        onTap: onTap,
        hoverColor: isClose ? const Color(0xFFE81123) : null,
        child: Icon(icon, size: 16),
      ),
    );
  }
}