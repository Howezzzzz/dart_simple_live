# Slive 上游同步方案（基线 v1.08.136 → 目标 v1.08.139+）

> **只写方案，不执行同步。** Howe 2027-01-02 要求：先列出更新内容，再给执行方案，确认后开工。

## 0. 基线与目标

| 项 | 值 |
|----|----|
| 当前基线 | `v1.08.136`（commit `f30bcf3b`） |
| 上游 base sha | `972e6b71af`（2026-12-22，已同步） |
| 上游 dev HEAD | `3d2764cb03`（2027-01-01，+9 提交） |
| 上游 media-kit HEAD | `d69029aa47`（2027-01-01，+13 提交） |
| 目标版本 | `v1.08.139`（patch +3，含 media-kit + window_manager + chrome_multi_tab） |
| 策略 | **ours-first**：`git merge -X ours upstream/dev`，冲突全部保留我方，保证构建稳定；上游新特性按功能单独移植 |

## 1. 上游更新清单（已确认）

### ① SlotSun/dart_simple_live (dev) — 9 个新提交
| SHA | 标题 | 影响范围 | 风险 |
|-----|------|----------|------|
| `9ed107bc` | re(multi): 拆分横屏桌面路由为 panel | `app_navigation.dart`, `route_nested.dart`, `indexed_controller.dart` | 中（路由结构） |
| `00b49133` | re(multi): 实现自定义标题栏，为 chrome_multi_tab ui 做准备 | `window_header_controller.dart`, `window_header_custom.dart`, `main.dart` | 中（窗口管理） |
| `7994e02e` | re(multi): 动画调整 | `indexed_page.dart`, `app_style.dart` | 低 |
| `d60598cd` | chore: migrate window_manager from v0.5.0 to v0.7.2 | `window_service.dart`, `pubspec.yaml`, 多处调用点 | **高**（API 迁移） |
| `dc82e7dc` | fix: 从全屏退出一直显示在前台 | `player_controller.dart` | 低 |
| `0683dba4` | fix: 暂时仅 windows 使用新 ui | `main.dart`, `indexed_page.dart` | 低 |
| `386e8d32` | fix: route_id 绑定 page_id 替代硬编码 id #223 | `app_navigation.dart`, `route_path.dart` | 中 |
| `35c17a12` | re: 移除启动最大化功能，nativeapi 窗口异步不兼容 | `window_service.dart`, `app_settings_controller.dart` | 中 |
| `3d2764cb` | chore: sync media_kit & flutter v3.50.4 | `pubspec.yaml`, `pubspec.lock`, media-kit vendored | 中 |

### ② SlotSun/media-kit (main) — 13 个新提交
| SHA | 标题 | 影响范围 | 风险 |
|-----|------|----------|------|
| `2f46c554` | feat(windows): render through upstream mpv d3d11 render api | `media_kit` vendored, `native_bundles.json` | **高**（渲染路径） |
| `c87c9292` | chore(windows): update libmpv video binaries to 202611120335 | `native_bundles.json` | 中 |
| `8cef4dc4` | fix(linux): initialize the libmpv numeric locale | `media_kit` vendored | 低 |
| `dbcc6ebb` | build(mpv): sync bundled headers with client api 2.7 | `media_kit` vendored | 中 |
| `ff8f9e78` | feat(linux): render through gpu-next with gles 3 context | `media_kit` vendored | 低（Linux） |
| `76c245f6` | chore(linux): update libmpv video binaries to 20261122 | `native_bundles.json` | 中 |
| `93211d14` | feat(windows): render through gpu-next on d3d11 render api | `media_kit` vendored | **高**（Windows 渲染） |
| `cf1a2d38` | chore(windows): update libmpv video binaries to 202611230430 | `native_bundles.json` | 中 |
| `cdca91eb` | feat(linux): desktop gl (#47) | `media_kit` vendored | 低（Linux） |
| `9c7d74f0` | chore: update libmpv video binaries to latest releases | `native_bundles.json` | 中 |
| `1ab7a4a0` | fix(ci): install unzip on Windows before flutter-action | `.github/workflows` | 低 |
| `c65dd4e4` | chore(darwin): update libmpv video binaries to 0.7.0 (#49) | `native_bundles.json` | 低（macOS） |
| `d69029aa` | chore(linux): update libmpv video binaries to 20261224 | `native_bundles.json` | 中 |

### ③~⑥ 无更新
- SlotSun/get、guide-inc-org/inappwebview、xiaoyaocz/master 均无新提交。

## 2. 同步策略（ours-first）

```
git fetch upstream dev
git checkout -b sync/upstream-20270102 master
git merge -X ours upstream/dev --no-edit   # 冲突全部保留我方
```

- **原则**：我方改动必须全保留（窗口全屏/自定义画面尺寸、右侧消息面板拖拽、竖滑调音量、音量均衡内嵌 media_kit、get 依赖、C3/VSR 全部修复等）。
- **冲突解法**：按 ISSUES.md 台账逐条解；语义不清停下汇报 Howe。
- **校验**：`dart format` 解析、YAML 解析、`git diff --stat` 核范围；无 dart 环境时跳过 format，改走 CI。
- **push 策略**：未经 Howe 确认不 push；push 不自动触发构建，需 dispatch workflow 374412608。

## 3. 逐项执行方案

### 阶段 A：media-kit 同步（风险：高，优先做）

**目标**：把 upstream media-kit 13 个提交合并进内嵌 `packages/media_kit` / `packages/media_kit_video`，保留我方 loudnorm catalog 定制。

**步骤**：
1. `cd simple_live_app/packages/media_kit`，`git fetch` upstream main
2. `python3 文件/Slive/脚本/同步/sync_media_kit.py --dry-run`（预判冲突）
3. 有更新 → `python3 文件/Slive/脚本/同步/sync_media_kit.py`（三方合并；我方定制自动保留）
4. 退出码 2 = 冲突 → 停下汇报 Howe，勿自行取舍
5. 校验：`flutter pub get` → `dart analyze`（定向 media_kit）
6. 汇报 Howe（标题带「[media-kit 更新]」）；确认后才 push

**验证**：Windows 渲染路径（d3d11 render api）、Linux desktop gl 是否正常；音量均衡 loudnorm 滤镜仍生效。

**回退**：恢复 `packages/media_kit` / `packages/media_kit_video` 的 git bundle 快照。

### 阶段 B：window_manager 0.7.2 迁移（风险：高）

**目标**：把 window_manager 从 0.5.0 升到 0.7.2，采用 native API（`WindowManager.instance.getCurrent()`、`Window` 类、监听器），保留我方全屏/标题栏/PIP 逻辑。

**步骤**：
1. 更新 `pubspec.yaml`：`window_manager: ^0.7.2`
2. 更新 `pubspec.lock`：window_manager 0.7.2（sha256 `e4e36bbe...`）
3. 迁移 `window_service.dart`：
   - 移除 `implements WindowListener`
   - 用 `mainWindow.addListener((event) {...})` 替换 `onWindow*` override
   - `windowManager.isMaximized()` → `mainWindow.isMaximized`
   - `windowManager.setFullScreen()` → `mainWindow.isFullScreen = ...`
   - `windowManager.maximize()` → `mainWindow.maximize()`
   - `windowManager.getSize()/getPosition()` → `mainWindow.size.toSize()` / `mainWindow.position.toOffset()`
   - `danmakuFontClamped()` 适配 native API
4. 迁移调用点：`main.dart`、`player_controller.dart`、`player_controls.dart`、`custom_title_bar.dart`、`other_settings_controller.dart`
5. 校验：`flutter analyze`（定向 window_service + player）

**验证**：窗口拖拽/缩放/最大化/全屏进出/小窗 PIP 均正常；自绘标题栏显隐正确。

**回退**：恢复 v1.08.136 的 window_service.dart + 调用点。

### 阶段 C：chrome_multi_tab UI（风险：中）

**目标**：把上游的横屏桌面路由拆分（panel）与自定义标题栏（WindowHeaderCustom）合并进我方 UI，保留 PixelShift/面板拖拽/宽度规则。

**步骤**：
1. 合并 `app_navigation.dart`：加入 `_go()` 中继（nested navigator）与 `toSearch`/`toCategoryDetail`
2. 合并 `indexed_controller.dart`：页面用 `RouteNested` 包装
3. 合并 `indexed_page.dart`：加入 `WindowHeaderCustom` 包装 + `PixelShift` + 接缝防护容器
4. 合并 `window_header_controller.dart` / `window_header_custom.dart`（新增文件）
5. 校验：`flutter analyze`（indexed + navigation）

**验证**：桌面横屏下面板可拖拽、宽度自适应；全屏/小窗切换正常；PixelShift 不露缝。

**回退**：恢复 v1.08.136 的 indexed/navigation 文件。

### 阶段 D：斗鱼搜索/风控规避（风险：低）

**目标**：同步上游斗鱼搜索修复与 B站/抖音风控规避 (#219)。

**步骤**：
1. cherry-pick upstream commits：`fc85c6ae`（抖音风控）、`2c4f59c2`（B站风控）、`972e6b71`（douyin search）
2. 解决冲突：`douyu_site.dart`、`douyu_utils.dart`、`bilibili_site.dart`、`douyin_site.dart`
3. 保留我方：`getFollowedAnchors` + `getAccountLiveFollows` 双方法、Cookie 自愈逻辑
4. 校验：`dart analyze`（core 平台层）

**验证**：斗鱼/B站/抖音直播列表、搜索、弹幕正常。

**回退**：恢复对应平台文件。

### 阶段 E：Flutter 3.50.4 升级（风险：中）

**目标**：把 Flutter 从 3.47.8 升到 3.50.4，AGP/Gradle/Kotlin/java 升级。

**步骤**：
1. 更新 `pubspec.yaml`：`flutter: 3.50.4`、AGP/Gradle/Kotlin 版本
2. 更新 `flatpak-manifest.yaml`、`.fvmrc`
3. 更新 `pubspec.lock`
4. 校验：`flutter pub get` → `dart analyze`（lib）

**验证**：CI check/test 全绿；真机运行无异常。

**回退**：恢复 pubspec/lock/flatpak 版本。

### 阶段 F：收尾

1. 更新 `upstream_sync.json`：`last_synced_upstream_sha` = `3d2764cb`，清 pending
2. 更新 `文档/上游项目清单.md` 本轮状态
3. `divergence_report.py --predict --save` 刷新 `状态/divergence.json`
4. 汇报 Howe：上游提交清单、冲突及解决、影响面、校验结果
5. **未经 Howe 确认不 push**；确认后 push + dispatch workflow 374412608

## 4. 风险与回退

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