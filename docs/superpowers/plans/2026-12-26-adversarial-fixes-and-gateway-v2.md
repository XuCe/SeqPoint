# 序点 SeqPoint 全项目对抗缺陷修复与同步网关全链路强化实施计划（方案 A）

- **日期**：2026-12-26
- **状态**：已批准（方案 A）
- **适用范围**：`node/`（Go 同步网关服务端）、`packages/seqpoint_core`、`apps/seqpoint_app`（Windows 桌面端 + Android/iOS 移动端 + 原生层）

## 全局红线与约束
1. 始终使用**简体中文**编写注释、文档与用户可见文案（注释写 Why 不写 What，禁留废弃注释代码）。
2. 原地修改 `d:\app\SeqPoint` 工作区，**严禁**执行 `git commit`、`git push`、`git reset`、`git checkout --` 或新建 worktree。
3. **严禁**触碰 `%APPDATA%\com.seqpoint\seqpoint_app` 与 `%LOCALAPPDATA%\Programs\SeqPoint`。
4. **严禁**开启 SQLite WAL 模式；**严禁**修改 `Operation.syncFields`、`operation_validation.dart`、`sync_projector.dart` 的 E2EE 同步字段白名单。
5. PowerShell 5.1 中禁止使用 `&&` 或 `||`，统一用 `;` 并检查 `$LASTEXITCODE`。

## 任务清单

### Task 1：Go 网关跨平台修复、并发安全与运维接口扩充
- 新建 `node/fsync_unix.go`、`node/fsync_windows.go`、`node/gateway_disk_windows.go`
- 修改 `node/gateway_disk_other.go`、`node/atomic.go`、`node/config.go`、`node/hosted/state.go`、`node/server.go`、`node/auth.go`、`node/gateway.go`、`node/gateway_devices.go`、`node/gateway_http.go`、`node/gateway_pair.go`、`node/gateway_claim.go`、`node/gateway_manage.go`
- 修复 Windows 下 `gatewayHasRoom` 恒为 `false`（507）与目录句柄 `Sync()` 失败（`Access is denied`）
- 封装线程安全 `replayCache`（容量 16384），消除 `saveVault` 并发 Map 崩溃并缩短 `g.mu.RLock()` 持锁时间；旧 `Node` 引用安全延迟关闭
- `gateway_pair.go` 补充 `DELETE /v1/pair/{id}`（签名释放）、前置槽位顺序校验、`GET /v1/pair/{id}/status` 探活
- `GET /healthz` 探针、`usage` 返回 `quota_bytes`、`gateway_claim.go` 活跃设备数校验、`gateway_manage.go` 支持 `days`/`clean_invites`/`revoke_device`/`unrevoke_device`/`delete_vault`/`reload_registry`

### Task 2：Go 网关内嵌 SVG 二维码与 Web 双界面重构（暖纸编辑风 V2）
- 新建 `node/gateway_qr.go`、`node/gateway_qr_test.go`、`node/gateway_ui.go`
- 修改 `node/gateway_admin.go`、`node/gateway_http.go`
- 零外部依赖纯 Go ISO/IEC 18004 Byte 模式纠错等级 L QR SVG 编码器（Versions 1..12）
- 管理后台 Web：保留 HTTP `200` 响应契约与 `Referrer-Policy: same-origin`，前端 `history.replaceState` 防刷新重复 POST；按 IP BasicAuth 失败限流；总览栏、SVG 二维码邀请生成、过期邀请清理、资料库配额进度条、设备明细展开与撤销/解封、二次确认删库、注册表异常修复入口
- `/invite` 与 `/join` 落地页：区分 7 天邀请与 10 分钟加入；前端自包含 JS QR SVG 与纯 JS SHA-256 兜底探活 `/v1/pair/{mailbox}/status`；修复 HTTP 剪贴板失败阻断唤起，解耦复制与打开客户端，Android `intent://` 增加 `S.browser_fallback_url`

### Task 3：客户端同步服务加固与「设备与同步 / 添加设备」全链路强化
- `RelayTransport.quotaUsage()` 与 `probeGateway()`；`sync_content_transfer.dart` 下载分块 256 批量 `inventory`
- `GatewayMailbox.closeBox()`；`AddDeviceSession` 真实回执状态与三步进度条、退出取消释放信箱
- `SyncIdentityStore` 长度校验统一按 `runes.length`；`_reportPresence` 失败不冷却 5 分钟；清理旧版「对端 IP 和端口」文案
- `SyncSettingsPage` 暖纸强化（严格保留 `_retired` 禁用词、无独立「已同步」、恢复期间全禁用、`_networkLabel` 无 `seen` 格式、`已连接同步服务器` 顶部不跳动）
- `MePage` 同步状态与勿扰副标题动态对齐

### Task 4：`seqpoint_core` 核心业务、解析、AI Provider 与备份合并缺陷修复
- `Note.itemsByLine` 归一化语法剥离匹配；`_relinkItems` 换序/重复行保护与正文勾选 `[x]` 结转循环事项；`editContent` 标题并发校验修正；新增 `toggleItemWithRollover`
- `RecurrenceCalculator` O(1) 跨年推进与 `interval_days:1` 描述修复
- `OpenAiCompatibleProvider` / `AnthropicProvider` 字节上限、截断检测、`/v1/messages` 自动补全、独立重试预算
- `OrganizeService` 跳过 `[x]` 已完成行、忽略未知额外字段；`OrganizeApplier` 过滤已过期提醒、复用重命名内置类型标签
- `TimeParser`、`SyntaxParser`、`SmartQueryParser`、`SearchService._byLike`、`AnalyticsService`、`ReminderEngine`、`ScheduleConflict` 缺陷修复
- `SnapshotService`、`SnapshotMergeService`、`RestoreSession`、`MarkdownExporter`、`NoteRepository.purge`、`TagRepository.merge`、`SeqDatabase` 回滚安全修复

### Task 5：Android 构建修复、原生强闹钟防连坐、小组件与 `SeqApp` 根生命周期加固
- `android/settings.gradle.kts` 升级 AGP `9.1.1` / Kotlin `2.4.10`；移除冲突 `USE_EXACT_ALARM`；`values-night/styles.xml` 对齐暖纸浅色；iOS `Info.plist` 补充 `seqpoint` URL Scheme
- `AlarmScheduler.kt` `@Synchronized`、拆分 `scheduleAlarmOnly`、`SecurityException` 降级、新增 `cancelAll`；`AlarmRingingActivity.kt` 清除通知栏残留与独立延后 ID
- `ReminderCoordinator` 修复多阶段强闹钟连坐误删、确定性 FNV-1a 晚间汇总键、轮询权限缓存
- `BoardWidgetProvider.kt` 与 `widget_board.xml` 渲染最多 5 条并标记逾期/重要，清理无效 `TodayWidgetProvider`
- `SeqApp` 恢复前清强闹钟、恢复后刷新小组件、深链/未知路由防叠压壳、桌面深链剪贴板自动预填、接线移动端 `MobileShareIntake`
- `ReminderPolicyStore` 多播 `ValueNotifier`；`ReminderSettingsPage` 返回刷新诊断、`PlatformException` 捕获、测试强闹钟按钮；`FullUpdateInstaller` 下载取消代数 token 与跨平台错误文案

### Task 6：桌面端 Windows 单实例唤醒、退出回滚修复、独立便签窗与防丢草稿加固
- Windows `main.cpp` / `flutter_window.h` / `flutter_window.cpp` 单实例主窗唤醒与 `WM_FONTCHANGE` 空指针防护
- `MainPanel._prepareNativeExit` 异常回滚恢复托盘与主窗；`ItemsView` 移除随标签变化销毁状态的 `ValueKey`
- `NoteEditor` `catch` 判 `mounted`、底色合入事务、行内设提醒留在编辑器（核对现有测试契约）、脏草稿 `PopScope` 确认
- `MeetingRecordingPage` 桌面失焦/最小化不丢弃录音并加返回确认
- `VisionCaptureButton` 先检大小流式读取；识图/语音追加保护撤销栈与光标
- `ItemEditorPage` 判空防崩溃与清除截止时间时清理旧 `relative` 提醒
- `QuickComposer` 保存时锁定输入并尊重 `AiMode.off`
- `StickyWindow` 归档/删除只读提示、展示到期标签与重要标识、`NoteWindowGeometry` 防抖、多屏 `GetDpiForMonitor`、非 JSON 参数保护、`NoteFormatMenu`/`noteSlashActions` 二次边界校验

### Task 7：全端高频交互摩擦优化
- 全视图接入 `toggleItemWithRollover` 真实结转提示；删除/归档提供撤销 SnackBar
- `ItemEditorPage` 保持仅 1 个 `SwitchListTile` 与 1 个 `TextFormField`，补齐重复周期 `ChoiceChip`、来源便签跳转、挂起自定义时刻
- `CalendarView` 折叠后翻周、周程显示时刻与挂起标记、月历 `+N`、自然语言快速添加
- `ItemsView` 新建事项按钮与移动端 `bottomPadding: 104`；`NoteWallView` 搜索与新建；`NoteCard`/`ItemTile` 桌面右键菜单
- `CommandPalette` 匹配 `hint`、键盘自动滚动、扩充高频动作
- `MeetingAudioPage` 在不破坏默认导出名正则与后台暂停测试契约的前提下增加进度条与快进快退
- `AnalyticsView` 响应式双列指标卡与存为便签打开按钮；`ClosedView` 搜索、预览、彻底删除与清空回收站
- 移动端 `NoteDetailPage` 置顶菜单项、`QuickCapturePage` 保留真实底色与脏草稿确认、`TodayPage` 晚间汇总点击直达提醒设置
- `AiSettingsPage` 清除密钥清测速结果、测通状态准确提示、视觉模型 `hintText` 不固化默认值；`BackupSettingsPage` 刷新与真实备份时间

### Task 8：独立对抗审查（`deep-bug-review`）与全栈编译/测试/运行验收
- 派发独立只读 `research` 子代理审查全部改动
- 执行 Go `go vet`/`go test -race`、`seqpoint_core` `dart analyze`/`dart test`、`seqpoint_app` `flutter analyze`/`flutter test`、Android XML 校验与 `flutter build apk --debug`
- 运行 Windows 集成测试，重编译并启动 `build\windows\x64\runner\Release\seqpoint_app.exe`
