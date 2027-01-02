import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/utils/pixel_shift.dart';

import 'indexed_controller.dart';

class IndexedPage extends GetView<IndexedController> {
  const IndexedPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return OrientationBuilder(
      builder: (context, orientation) {
        return Scaffold(
          body: Row(
            children: [
              Visibility(
                visible: orientation == Orientation.landscape && !AppSettingsController.instance.isLive.value,
                // 防烧屏位移：常驻侧栏包 PixelShift；外层同底色容器防 3px 露缝
                child: Container(
                  color: cs.surface,
                  child: PixelShift(
                    child: Obx(
                      () => NavigationRail(
                        selectedIndex: controller.index.value,
                        onDestinationSelected: controller.setIndex,
                        labelType: NavigationRailLabelType.none,
                        destinations: controller.items
                            .map(
                              (item) => NavigationRailDestination(
                                icon: Icon(item.iconData),
                                label: Text(item.title),
                                padding: AppStyle.edgeInsetsV8,
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Obx(
                  () => Container(
                    decoration: BoxDecoration(
                      border: Border(
                        left: orientation == Orientation.landscape
                            ? BorderSide(
                                color: Colors.grey.withAlpha(50),
                                width: 1,
                              )
                            : BorderSide.none,
                      ),
                    ),
                    child: IndexedStack(
                      index: controller.index.value,
                      children: controller.pages,
                    ),
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: Visibility(
            visible: orientation == Orientation.portrait && !AppSettingsController.instance.isLive.value,
            // 防烧屏位移：常驻底栏包 PixelShift；外层同底色容器（NavigationBar 默认背景
            // 为 surfaceContainer）防 3px 位移露缝。
            child: Container(
              color: cs.surfaceContainer,
              child: PixelShift(
                child: Obx(
                  () => NavigationBar(
                    selectedIndex: controller.index.value,
                    onDestinationSelected: controller.setIndex,
                    height: 56,
                    labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
                    destinations: controller.items
                        .map(
                          (item) => NavigationDestination(
                            icon: Icon(item.iconData),
                            label: item.title,
                          ),
                        )
                        .toList(),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
