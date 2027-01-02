# Slive 上游同步 · 逐项执行方案（基线 v1.08.136）

> **只写方案，不执行。** Howe 2027-01-02 要求：20+ 项改动一项一项做，每项写清楚怎么做，写完发我。

> **脚本路径注意**：`sync_media_kit.py` / `divergence_report.py` 硬编码 Linux 路径 `/home/admin/.openclaw/workspace`，在 Windows 上需先修改 `WS` 变量或运行于 WSL/原沙箱。

## 0.1 审查修正（Muse Ember 1.1 子 Agent 2027-01-02）

1. **策略自相矛盾**：文档头称 `git merge -X ours upstream/dev`，但 `状态/upstream_sync.json` 明载 fork 无共同祖先、禁直接 merge、既定法为以 `972e6b71` 为基线的三方合并。应改为 merge-tree/merge-file 基线法。
2. **已完成项**：D1 `2c4f59c2`、D2 `fc85c6ae`、D3 `972e6b71` 已于 12-17/12-20/12-24 合入；E2 的 AGP 9.3.1/Gradle 9.5/Kotlin 2.4.20 已在 `settings.gradle.kts`+wrapper 中；E1 起点写错——现为 Flutter `3.50.3` 而非 3.47.8，仅差补丁 `.3→.4`；F1 目标状态已达成（JSON 已有 `last_synced=3d2764cb`）。
3. **既往分支**：`sync/upstream-20270101`、`-theirs` 两支已存在。开工前先 `git fetch --all` 并清理旧分支。
4. **脚本不可运行**：硬编码 Linux 路径；`REPO` 指向无 `.git` 的旧 plain 拷贝；`divergence` 依赖不存在的 `gh-cred`。需重建 media-kit 镜像 clone 或回原 Linux 沙箱。
5. **A1 步骤冲突**：`native_bundles.json` 中 windows_x64 条目 url/sha 须配对；上游新二进制未必含 loudnorm，保留自建等于要基于新 mpv 重编自建包，此决策点未解决。
6. **C1 范围不全**：D1 实际改 11 文件，文档只列 4 个，漏 `mine_page`、`home_controller`、`sync_page` 等 7 个页面文件。C1 第 4 步与 D4 是同一提交 `386e8d32`，重复计数。
7. **D9 陷阱**：上游 pubspec 把 media_kit 钉为 git ref `d69029aa`，我方是 path 内嵌；E1「更新 pubspec」若整取上游行会恢复外部依赖与 force-push 风险，必须明确保留 path 只取版本行（lock 同理）。
8. **验证环境**：本机 `flutter`/`dart` 不在 PATH，每项的 `pub get`/`dart analyze` 均无法本地执行，只能走 CI 或原沙箱。

### 路径简写修正
`pubspec.yaml`→`simple_live_app/` 下；`flatpak-manifest.yaml`→`flatpak/` 下；`状态/`、`文档/` 实际在 `E:\Howe\Slive\文件\Slive\` 下而非仓库内；`android/build.gradle`→`settings.gradle.kts`/`build.gradle.kts`。

## 0.2 同步策略（修正后）

```
git fetch upstream dev
git checkout -b sync/upstream-20270102 master
# 三方合并（基线 = 972e6b71af，禁直接 merge）
git merge-tree --write-tree --merge-base=972e6b71af master upstream/dev
# 冲突文件逐个 merge-file --diff3
```

- **原则**：我方改动必须全保留（窗口全屏/自定义画面尺寸、右侧消息面板拖拽、竖滑调音量、音量均衡内嵌 media_kit、get 依赖、C3/VSR 全部修复等）。
- **冲突解法**：按 ISSUES.md 台账逐条解；语义不清停下汇报 Howe。
- **校验**：`dart format` 解析、YAML 解析、`git diff --stat` 核范围；无 dart 环境时跳过 format，改走 CI。
- **push 策略**：未经 Howe 确认不 push；push 后 dispatch workflow 374412608。

## 1. 上游更新总览
|----|----|
| 基线 | `v1.08.136`（commit `f30bcf3b`） |
| 上游 base | `972e6b71af`（2026-12-22） |
| 上游 dev HEAD | `3d2764cb03`（+9 提交） |
| 上游 media-kit HEAD | `d69029aa47`（+13 提交） |
| 策略 | **ours-first**：`git merge -X ours upstream/dev`，冲突保留我方；上游新特性按 commit 单独 cherry-pick/移植，每完成一项验证一项 |
| 验证 | `dart format` 解析 / YAML 解析 / `git diff --stat` / CI check+test / 真机 |
| push 策略 | 未经 Howe 确认不 push；push 后 dispatch workflow 374412608 |

---

## 1. 上游更新总览

### ① SlotSun/dart_simple_live (dev) — 9 个新提交
| # | SHA | 标题 | 文件数 | 风险 |
|---|-----|------|--------|------|
| D1 | `9ed107bc` | re(multi): 拆分横屏桌面路由为 panel | 11 | 中 |
| D2 | `00b49133` | re(multi): 实现自定义标题栏，为 chrome_multi_tab ui 做准备 | 9 | 中 |
| D3 | `7994e02e` | re(multi): 动画调整 | 3 | 低 |
| D4 | `d60598cd` | chore: migrate window_manager from v0.5.0 to v0.7.2 | 13 | **高** |
| D5 | `dc82e7dc` | fix: 从全屏退出一直显示在前台 | 1 | 低 |
| D6 | `0683dba4` | fix: 暂时仅 windows 使用新 ui | 1 | 低 |
| D7 | `386e8d32` | fix: route_id 绑定 page_id 替代硬编码 id #223 | 2 | 中 |
| D8 | `35c17a12` | re: 移除启动最大化功能，nativeapi 窗口异步不兼容 | 7 | 中 |
| D9 | `3d2764cb` | chore: sync media_kit & flutter v3.50.4 | 4 | 中 |

### ② SlotSun/media-kit (main) — 13 个新提交
| # | SHA | 标题 | 风险 |
|---|-----|------|------|
| M1 | `2f46c554` | feat(windows): render through upstream mpv d3d11 render api | **高** |
| M2 | `c87c9292` | chore(windows): update libmpv video binaries to 202611120335 | 中 |
| M3 | `8cef4dc4` | fix(linux): initialize the libmpv numeric locale | 低 |
| M4 | `dbcc6ebb` | build(mpv): sync bundled headers with client api 2.7 | 中 |
| M5 | `ff8f9e78` | feat(linux): render through gpu-next with gles 3 context | 低 |
| M6 | `76c245f6` | chore(linux): update libmpv video binaries to 20261122 | 中 |
| M7 | `93211d14` | feat(windows): render through gpu-next on d3d11 render api | **高** |
| M8 | `cf1a2d38` | chore(windows): update libmpv video binaries to 202611230430 | 中 |
| M9 | `cdca91eb` | feat(linux): desktop gl (#47) | 低 |
| M10 | `9c7d74f0` | chore: update libmpv video binaries to latest releases | 中 |
| M11 | `1ab7a4a0` | fix(ci): install unzip on Windows before flutter-action | 低 |
| M12 | `c65dd4e4` | chore(darwin): update libmpv video binaries to 0.7.0 (#49) | 低 |
| M13 | `d69029aa` | chore(linux): update libmpv video binaries to 20261224 | 中 |

### ③~⑥ 无更新
- SlotSun/get、guide-inc-org/inappwebview、xiaoyaocz/master 均无新提交。

### 已完成项（无需再做）
- D1 `2c4f59c2` B站风控规避 — 12-17 已合入
- D2 `fc85c6ae` 抖音风控规避 — 12-20 已合入
- D3 `972e6b71` 斗鱼搜索修复 — 12-24 已合入
- E1 Flutter 3.47.8→3.50.4 — 现为 3.50.3，仅差补丁 .3→.4
- E2 AGP/Gradle/Kotlin 升级 — 已在 settings.gradle.kts+wrapper
- F1 状态文件 — JSON 已有 last_synced=3d2764cb

---

## 2. 逐项执行方案（22 项）

> 每项独立执行、验证、提交。不批量。

### A. media-kit 同步（13 项，风险高，优先）

#### A1. 更新 libmpv Windows 二进制（M1+M2+M7+M8+M10）
- **目标**：把 Windows 渲染从 custom dxgi 扩展切换到 upstream mpv d3d11 render api，更新 libmpv 二进制。
- **文件**：`packages/media_kit/hook/native_bundles.json`（android×4 + windows_x64 条目）
- **步骤**：
  1. `cd simple_live_app/packages/media_kit`
  2. `git fetch upstream main`
  3. 对比 `native_bundles.json`：仅 android×4 + windows_x64 与上游不同（我方自建含 loudnorm），其余条目应与上游一致
  4. **决策点**：上游新二进制未必含 loudnorm。若保留自建，需基于新 mpv 重编自建包（含 loudnorm）；若用上游二进制，则音量均衡功能失效。** Howe 确认后再执行。**
  5. 更新 windows_x64 条目的 url/sha256 为选定版本
  6. 保留我方自建 libmpv（含 loudnorm）的 sha256（若选择自建）
- **验证**：`flutter pub get` → Windows 构建 → 音量均衡 loudnorm 滤镜仍生效
- **回退**：恢复 `native_bundles.json` 的 git 版本

#### A2. 更新 libmpv Linux 二进制（M3+M6+M9+M13）
- **目标**：更新 Linux libmpv 二进制，初始化 numeric locale。
- **文件**：`packages/media_kit/hook/native_bundles.json`（linux 条目）
- **步骤**：同 A1，更新 linux 条目 url/sha256
- **验证**：Linux 构建（如有）→ 播放正常
- **回退**：恢复 native_bundles.json

#### A3. 更新 libmpv macOS 二进制（M12）
- **目标**：更新 macOS libmpv 到 0.7.0
- **文件**：`native_bundles.json`（macos 条目）
- **步骤**：更新 macos 条目
- **验证**：macOS 构建（如有）
- **回退**：恢复 native_bundles.json

#### A4. media-kit vendored 代码同步（M1+M4+M5+M7+M9）
- **目标**：把 upstream media-kit 的 vendored 代码（media_kit + media_kit_video）同步到内嵌副本
- **文件**：`packages/media_kit/lib/`、`packages/media_kit_video/lib/`
- **步骤**：
  1. `python3 文件/Slive/脚本/同步/sync_media_kit.py --dry-run`
  2. 有更新 → `python3 文件/Slive/脚本/同步/sync_media_kit.py`
  3. 退出码 2 = 冲突 → 停下汇报 Howe
- **验证**：`dart analyze`（media_kit 定向）
- **回退**：恢复 git bundle 快照

#### A5. media-kit CI 修复（M11）
- **目标**：在 Windows 构建前安装 unzip
- **文件**：`.github/workflows/publish_app_dev.yaml`（build-windows job）
- **步骤**：在 Setup Flutter 前加 `choco install unzip` 或 PATH 添加 Git usr/bin
- **验证**：Windows 构建不再报 unzip 缺失
- **回退**：移除该 step

---

### B. window_manager 迁移（7 项，风险高）

#### B1. 更新 pubspec 依赖版本
- **目标**：window_manager 0.5.0 → 0.7.2
- **文件**：`pubspec.yaml`（`window_manager: ^0.7.2`）、`pubspec.lock`
- **步骤**：修改 pubspec.yaml 版本约束，更新 lock 文件 sha256
- **验证**：`flutter pub get` 成功
- **回退**：恢复 pubspec/lock

#### B2. 迁移 window_service.dart（D4+D8+0683dba4）
- **目标**：用 native API 替换 WindowListener，保留我方全屏/标题栏/PIP 逻辑
- **文件**：`simple_live_app/lib/services/window_service.dart`
- **步骤**：
  1. 移除 `implements WindowListener`
  2. 用 `mainWindow.addListener((event) {...})` 替换 `onWindow*` override
  3. `windowManager.isMaximized()` → `mainWindow.isMaximized`
  4. `windowManager.setFullScreen()` → `mainWindow.isFullScreen = ...`
  5. `windowManager.maximize()` → `mainWindow.maximize()`
  6. `windowManager.getSize()/getPosition()` → `mainWindow.size.toSize()` / `mainWindow.position.toOffset()`
  7. `danmakuFontClamped()` 适配 native API
  8. 删除启动最大化（D8）：移除 `wasMaximized || (isMaxAuto && isMaxState)` 的 maximize 调用
- **验证**：`dart analyze`（window_service 定向）
- **回退**：恢复 v1.08.136 的 window_service.dart

#### B3. 迁移 main.dart（D4+D2+D6）
- **目标**：用 WindowService.mainWindow 替换 windowManager 调用；仅 Windows 使用新 UI
- **文件**：`simple_live_app/lib/main.dart`
- **步骤**：
  1. `await windowManager.isFullScreen()` → `WindowService.mainWindow.isFullScreen`
  2. `await windowManager.setFullScreen(false)` → `WindowService.mainWindow.isFullScreen = false`
  3. 仅 Windows 使用 WindowHeaderCustom（D6）
- **验证**：`dart analyze`（main.dart）
- **回退**：恢复 main.dart

#### B4. 迁移 player_controller.dart（D4+D5+D8）
- **目标**：用 native API 替换 window_manager 调用，修复全屏退出置顶
- **文件**：`simple_live_app/lib/modules/live_room/player/player_controller.dart`
- **步骤**：
  1. `await windowManager.isMaximized()` → `WindowService.mainWindow.isMaximized`
  2. `await windowManager.setFullScreen(true)` → `WindowService.mainWindow.isFullScreen = true`
  3. `await windowManager.setAlwaysOnTop(false)` → `WindowService.mainWindow.isAlwaysOnTop = false`
  4. `windowManager.maximize()` → `WindowService.mainWindow.maximize()`
  5. `windowManager.setSize()/setPosition()` → `mainWindow.setSize(...)/position = ...`
  6. 退出全屏时解除置顶（D5）：`WindowService.mainWindow.isAlwaysOnTop = false`
- **验证**：`dart analyze`（player_controller 定向）
- **回退**：恢复 player_controller.dart

#### B5. 迁移 player_controls.dart
- **目标**：窗口按钮（最小化/最大化/关闭）用 native API
- **文件**：`simple_live_app/lib/modules/live_room/player/player_controls.dart`
- **步骤**：
  1. `windowManager.minimize()` → `WindowService.mainWindow.minimize()`
  2. `windowManager.isMaximized()` → `WindowService.mainWindow.isMaximized`
  3. `windowManager.maximize()/unmaximize()` → `mainWindow.maximize()/unmaximize()`
  4. `windowManager.close()` → `mainWindow.close()`
- **验证**：`dart analyze`
- **回退**：恢复 player_controls.dart

#### B6. 迁移 custom_title_bar.dart
- **目标**：自绘标题栏窗口按钮用 native API
- **文件**：`simple_live_app/lib/widgets/custom_title_bar.dart`
- **步骤**：同 B5
- **验证**：`dart analyze`
- **回退**：恢复 custom_title_bar.dart

#### B7. 迁移 other_settings_controller.dart（D8）
- **目标**：窗口最大化设置用 native API
- **文件**：`simple_live_app/lib/modules/settings/other/other_settings_controller.dart`
- **步骤**：`await windowManager.isMaximized()` → `WindowService.mainWindow.isMaximized`
- **验证**：`dart analyze`
- **回退**：恢复 other_settings_controller.dart

---

### C. chrome_multi_tab UI（4 项，风险中）

#### C1. 路由拆分（D1+D7）
- **目标**：拆分横屏桌面路由为 panel，route_id 绑定 page_id
- **文件**：`app_navigation.dart`、`indexed_controller.dart`、`route_nested.dart`、`base_controller.dart`、`follow_user_page.dart`、`home_controller.dart`、`mine_page.dart`、`search_page.dart`、`danmu_settings_page.dart`、`local_sync_controller.dart`、`remote_sync_webdav_page.dart`、`sync_page.dart`
- **步骤**：
  1. 合并 `app_navigation.dart`：加入 `_go()` 中继（nested navigator）与 `toSearch`/`toCategoryDetail`
  2. 合并 `indexed_controller.dart`：页面用 `RouteNested` 包装
  3. 新增 `route_nested.dart`
  4. `base_controller.dart`：route_id 绑定 page_id
  5. 其余 7 个页面文件：按 D1 diff 逐个合并（mine_page、home_controller、sync_page 等）
- **验证**：`dart analyze`（navigation + indexed）
- **回退**：恢复这些文件

#### C2. 自定义标题栏（D2+D3）
- **目标**：实现 WindowHeaderCustom，为 chrome_multi_tab ui 做准备
- **文件**：`window_header_controller.dart`、`window_header_custom.dart`、`indexed_page.dart`、`main.dart`
- **步骤**：
  1. 新增 `window_header_controller.dart`、`window_header_custom.dart`
  2. `indexed_page.dart`：用 `WindowHeaderCustom` 包装 indexPage
  3. `main.dart`：仅 Windows 使用新 UI
  4. `window_service.dart`：配合新标题栏
- **验证**：`dart analyze`（indexed + shell）
- **回退**：移除新增文件，恢复 indexed_page/main

#### C3. 动画调整（D3）
- **目标**：调整动画参数
- **文件**：`window_header_controller.dart`、`indexed_page.dart`、`window_service.dart`
- **步骤**：合并动画相关改动
- **验证**：`dart analyze`
- **回退**：恢复这些文件

#### C4. PixelShift 保留
- **目标**：确保 PixelShift 在 indexed 页保留
- **文件**：`indexed_page.dart`
- **步骤**：在 `WindowHeaderCustom` 内部保留 PixelShift + 接缝防护容器
- **验证**：`dart analyze` + 真机检查露缝
- **回退**：移除 PixelShift 包装

---

### D. 斗鱼/风控/搜索（4 项，风险低）

> **D9 陷阱**：上游 pubspec 把 media_kit 钉为 git ref `d69029aa`，我方是 path 内嵌；更新 pubspec 时若整取上游行会恢复外部依赖与 force-push 风险，必须明确保留 path 只取版本行（lock 同理）。

#### D1. B站风控规避 (#219)
- **目标**：同步上游 B站风控规避策略
- **文件**：`bilibili_site.dart`
- **步骤**：cherry-pick `2c4f59c2`，解决冲突，保留我方 `getFollowedAnchors`
- **验证**：`dart analyze`（core bilibili）
- **回退**：恢复 bilibili_site.dart

#### D2. 抖音风控规避 (#219)
- **目标**：同步上游抖音风控规避策略
- **文件**：`douyin_site.dart`、`douyin_user_info.dart`、`follow_service.dart`
- **步骤**：cherry-pick `fc85c6ae`，解决冲突
- **验证**：`dart analyze`（core douyin + app follow_service）
- **回退**：恢复这些文件

#### D3. 斗鱼搜索修复
- **目标**：同步上游 douyin search 修复
- **文件**：`douyin_site.dart`（webid 动态获取 + 搜索参数对齐）
- **步骤**：cherry-pick `972e6b71`
- **验证**：`dart analyze`（core douyin）
- **回退**：恢复 douyin_site.dart

#### D4. route_id 绑定 page_id (#223)
- **目标**：route_id 绑定 page_id 替代硬编码 id
- **文件**：`base_controller.dart`、`indexed_controller.dart`
- **步骤**：合并 upstream `386e8d32`
- **验证**：`dart analyze`
- **回退**：恢复这些文件

---

### E. Flutter 升级（2 项，风险中）

#### E1. Flutter 3.47.8 → 3.50.4（实际现为 3.50.3，仅差补丁 .3→.4）
- **目标**：升级 Flutter 版本
- **现状**：`.fvmrc` 与 pubspec 已为 3.50.3，仅需补丁升级到 3.50.4
- **文件**：`pubspec.yaml`、`pubspec.lock`、`flatpak-manifest.yaml`、`.fvmrc`
- **步骤**：
  1. 更新 pubspec.yaml：`flutter: 3.50.4`
  2. 更新 flatpak-manifest.yaml、.fvmrc
  3. 更新 pubspec.lock
- **验证**：`flutter pub get` → `dart analyze`（lib）
- **回退**：恢复版本文件

#### E2. AGP/Gradle/Kotlin 升级（实际已升级，仅需确认）
- **目标**：升级 Android 构建工具链
- **现状**：`settings.gradle.kts`+wrapper 已为 AGP 9.3.1/Gradle 9.5/Kotlin 2.4.20/java21（`android/build.gradle` 不存在，实际为 `.kts`）
- **文件**：`settings.gradle.kts`、`build.gradle.kts`、`gradle/wrapper/gradle-wrapper.properties`
- **步骤**：确认版本一致，无需修改
- **验证**：CI android build
- **回退**：恢复 gradle 配置

---

### F. 收尾（3 项）

#### F1. 更新状态文件
- **目标**：记录同步完成
- **文件**：`状态/upstream_sync.json`
- **步骤**：更新 `last_synced_upstream_sha` = `3d2764cb`，清 pending
- **验证**：JSON 有效
- **回退**：恢复原文件

#### F2. 更新上游清单
- **目标**：更新本轮同步状态
- **文件**：`文档/上游项目清单.md`
- **步骤**：更新「本轮状态」
- **验证**：文件可读
- **回退**：恢复原文件

#### F3. 刷新 divergence 快照
- **目标**：更新冲突预判
- **文件**：`状态/divergence.json`
- **步骤**：`divergence_report.py --predict --save`
- **验证**：JSON 有效
- **回退**：恢复原文件

---

## 3. 执行顺序建议

```
A1 → A2 → A3 → A4 → A5 → B1 → B2 → B3 → B4 → B5 → B6 → B7 → C1 → C2 → C3 → C4 → D1 → D2 → D3 → D4 → E1 → E2 → F1 → F2 → F3
```

每项完成后：
1. `git add` + `git commit`（单 commit）
2. 本地 `dart analyze`（如环境可用）
3. 汇报 Howe：改动摘要 + 验证结果
4. Howe 确认后继续下一项

## 4. 风险与回退

> **验证环境**：本机 `flutter`/`dart` 不在 PATH，每项的 `pub get`/`dart analyze` 均无法本地执行，只能走 CI 或原沙箱，文档未声明此替代。

| 风险 | 规避 |
|------|------|
| window_manager 0.7.2 API 不兼容 | 先在分支上编译验证，失败回退 0.5.x |
| media-kit force-push 导致 CI 拉不到 | 内嵌副本已斩断外部依赖，不受影响 |
| chrome_multi_tab 路由拆分破坏导航 | 保留 `_go` 中继，回退到单路由 |
| 斗鱼 Cookie 自愈未验证 | 保留现有逻辑，真机验证 |
| Flutter 3.50.4 升级导致构建失败 | 先在 CI 验证，失败回退 3.47.8 |

## 5. 预计工作量

| 阶段 | 预计 | 说明 |
|------|------|------|
| A media-kit | 1-2 天 | 脚本自动合并，需真机验证渲染 |
| B window_manager | 2-3 天 | API 迁移 + 调用点修改 |
| C chrome_multi_tab | 1-2 天 | UI 合并，需真机验证面板 |
| D 斗鱼/风控 | 0.5 天 | cherry-pick + 冲突解 |
| E Flutter 升级 | 1 天 | 版本更新 + CI 验证 |
| F 收尾 | 0.5 天 | 状态更新 + 汇报 |

**总计：6-9 天**

## 6. 当前状态

- 基线：v1.08.136（已回退）
- 无 pending sync
- 等待 Howe 确认开工顺序（建议 A → B → C → D → E → F）

---
*方案仅写不执行。 Howe 确认后按阶段串行推进。*