# Slive 上游同步 · ours-first 执行方案（2027-01-02）

## 策略
- 基底：ours-first 合并（`git merge -X ours upstream/dev`，base = `972e6b71af`），冲突全部保留我方，保证构建稳定。
- 上游新特性（chrome_multi_tab、window_manager 0.7.2、media-kit 更新等）按功能**单独移植**，每完成一个验证一个，避免大合并破坏构建。

## 已完成
- [x] ours-first 合并（无冲突），分支 `sync/upstream-20270101`（HEAD 待提交）
- [x] 保留我方 pubspec 内嵌依赖
- [x] 保留我方 Douyu/OLED/音量均衡/AB 等非冲突定制

## 移植清单（按优先级）
1. **窗口管理升级**：把 window_manager 0.7.2 native API（upstream 已迁）与我方全屏/标题栏逻辑对齐（已完成于 upstream-first，可 cherry-pick）
2. **chrome_multi_tab UI**：拆分横屏桌面路由为 panel + 自定义标题栏（upstream `re(multi)` 系列）
3. **media-kit 更新**：13 个新提交（gpu-next/d3d11、libmpv 二进制更新）
4. **indexed 页**：上游新布局 + 我方 PixelShift/面板拖拽/宽度规则
5. **platform_service**：网页登录 Cookie 定向清理（已移植，可 cherry-pick）
6. **SafeService/AppSettings**：decodeAccounts、windowMax/pixelShift 字段（已移植，可 cherry-pick）

## 验证方式
- 本地：dart format 解析、YAML 解析、git diff stat
- CI：push 后 check.yml/test.yml + app-build-action-dev dispatch
- 真机：窗口/全屏/音量均衡/弹幕

## 当前进度
- [x] ours-first 合并
- [ ] 1 窗口管理升级
- [ ] 2 chrome_multi_tab UI
- [ ] 3 media-kit 更新
- [ ] 4 indexed 页
- [ ] 5 platform_service
- [ ] 6 SafeService/AppSettings

## 备注
- 每完成一项提交并更新本文件进度。
- push 前需 Howe 确认。