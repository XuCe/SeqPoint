# 自动滚动备份、合并恢复与桌面小组件包（Plan 5）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 实现每日首次启动自动滚动快照（`auto-backups/` 保留 7 天）与无损合并恢复，就地升级 `MobileWidgetService` 接入 Android 暖纸桌面便签墙小组件，并完成全量回归测试、桌面截图目检与 Windows Release 重编译验收。

**Architecture:** `SnapshotMergeService` 在临时副本迁移旧快照后单事务合并入活动库（`notes`/`items`/`tags`/`item_tags` 走正常 `SyncOutbox` 捕获，`reminders` 与 `v14` 三列仅本机生效）；自动备份目录 `<appSupportDir>/auto-backups/` 与手动快照 `<appSupportDir>/snapshots/` 物理隔离；复用已有 `MobileWidgetService` 与 `platform_registry.dart:78` 注册点避免重复实现。

**Tech Stack:** Dart 3.13、`sqlite3`、Flutter、`home_widget: ^0.9.4`、Kotlin / Android `AppWidgetProvider`、Windows Release 构建

**Spec:** `docs/superpowers/specs/2026-12-26-remind-suite-design.md`（第 4.5、5.5、6.2 节）

## Global Constraints

- 严禁开启 SQLite WAL 模式；严禁触碰 `%APPDATA%\com.seqpoint\seqpoint_app` 与 `%LOCALAPPDATA%\Programs\SeqPoint`。
- `BackupSettingsPage` 替换恢复按钮必须保留文案 `'确认恢复'`（直接兼容 `apps/seqpoint_app/test/restore_app_test.dart:334`）。
- 合并恢复弹窗必须如实告知：找回的便签与事项会经 `SyncOutbox` 同步至已配对设备，而 `reminders` 与本机周期/挂起/强闹钟设置仅保留在本机。
- 运行 `flutter build windows --release` 前必须先停止正在运行的 `seqpoint_app.exe`（避免文件锁），编译后通过 `Win32_Process.Create` 独立拉起验证。
- Windows PowerShell 5.1 禁止 `&&`/`||`；严禁自动 `git commit`。

## Review Focus

- 合并恢复一个 `v1..v13` 旧快照到 `v14` 库时，必须在临时副本上先执行 `migrate()` 且不得修改源快照字节（Task 1 测试）。
- 本地已存在未删除的便签（保留本地正文）时，该便签下从快照找回的缺失事项必须强制置 `lineIndex = null` 防止错位绑定（Task 1 测试）。
- 合并恢复对齐标签时必须读取本地全部标签按 `builtin` 角色与 `(kind, logical_name ?? name)` 对齐，不能只查 `TagRepository.byName`（Task 1 测试）。
- `SeqApp` 首帧后 2 秒的自动快照 `Timer` 在 `dispose()`、`_restoring`、`_quitting` 期间必须取消/守护，确保 `restore_app_test.dart` 与临时目录清理零竞态（Task 2 测试）。
- 点击桌面小组件深链 `seqpoint://open/capture` 时，若当前已打开未保存编辑页/弹窗，必须仅提示先保存关闭而不强行覆盖压栈（Task 3 测试）。

---

### Task 1: `SnapshotMergeService` 无损合并恢复

**Files:**
- Create: `packages/seqpoint_core/lib/src/backup/snapshot_merge_service.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Test: `packages/seqpoint_core/test/backup/snapshot_merge_service_test.dart`

**Interfaces:**
- Consumes: `SnapshotService.validate`、`SeqDatabase.open`/`migrate`、`NoteRepository`、`ItemRepository`、`TagRepository`、`ReminderRepository`
- Produces:
  - `class SnapshotMergeResult`（`tagsAdded`, `notesAdded`, `notesRestored`, `itemsAdded`, `itemsRestored`）
  - `SnapshotMergeService(SeqDatabase targetDb, {Clock clock = const SystemClock()})`
  - `Future<SnapshotMergeResult> mergeFrom(File snapshot)`

- [ ] **Step 1: 编写失败测试 `packages/seqpoint_core/test/backup/snapshot_merge_service_test.dart`**

断言：
- 合并 `v13` 旧快照至 `v14` 库成功，且源快照字节未被改动。
- 缺失便签与缺失事项被插入（含 `v14` `recurrence`/`suspendedUntil`/`alarmOverride` 及 `reminders`）。
- 本地未删除便签保留本地新正文；该便签下找回的缺失事项 `lineIndex` 为 `null`。
- 本地软删但快照未删的便签/事项被恢复（清除 `deletedAt`）；标签按 `builtin` 角色与 `(kind, logical_name ?? name)` 对齐不重复创建。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/backup/snapshot_merge_service_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `SnapshotMergeService` 并在 `seqpoint_core.dart` 导出**

- [ ] **Step 4: 运行分析与备份测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/backup/ -r compact }`
Expected: `No issues found!` 且 `test/backup/` 全部通过。

---

### Task 2: 每日首启自动滚动快照与 `BackupSettingsPage` 双选恢复

**Files:**
- Modify: `apps/seqpoint_app/lib/app/seq_app.dart`
- Modify: `apps/seqpoint_app/lib/settings/backup_settings_page.dart`
- Modify: `apps/seqpoint_app/lib/app/app_scope.dart`（仅在需要时传递 `mergeSnapshot` 回调）
- Test: `apps/seqpoint_app/test/auto_backup_and_merge_ui_test.dart`

**Interfaces:**
- Consumes: `SnapshotService.createDaily`、`SnapshotMergeService`（Task 1）
- Produces:
  - `SeqApp`: 主窗口首帧后启动可取消的 2 秒 `Timer`，检查 `<appSupportDir>/auto-backups/` 是否含当日 `seqpoint-YYYY-MM-DD.snapshot.db`，无则调用 `createDaily(autoDir, keep: 7)`；`dispose`/`_restoring`/`_quitting` 安全取消
  - `BackupSettingsPage`: 卡片 1 展示「每日自动备份（保留最近 7 天）」，卡片 2 保留「手动本机快照」；统一恢复确认弹窗提供 `'合并恢复'` 与 `'确认恢复'`（替换恢复）双选并如实说明同步传播边界

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/auto_backup_and_merge_ui_test.dart`**

断言：
- `auto-backups/` 无当日快照时触发创建并仅留 7 份，不写入 `snapshots/` 目录。
- 在 2 秒触发前卸载 `SeqApp` 不会抛出异步异常或访问已关闭数据库。
- `BackupSettingsPage` 弹窗含 `'合并恢复'` 与 `'确认恢复'`，选择 `'合并恢复'` 后缺失便签恢复且现有便签保留。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/auto_backup_and_merge_ui_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现自动滚动备份 `Timer` 与 `BackupSettingsPage` 双选 UI**

- [ ] **Step 4: 运行分析与全部恢复相关测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/restore_app_test.dart test/auto_backup_and_merge_ui_test.dart -r compact }`
Expected: `No issues found!` 且 `restore_app_test.dart` 与新测试全部通过。

---

### Task 3: 就地升级 `MobileWidgetService`、接线 `seqpoint://open/capture` 与 Android `BoardWidgetProvider`

**Files:**
- Modify: `apps/seqpoint_app/lib/platform/mobile_capture.dart`
- Modify: `apps/seqpoint_app/lib/app/seq_app.dart`（`_hostedRoute` 接线 `seqpoint://open/capture` 与编辑页保护）
- Create: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/BoardWidgetProvider.kt`
- Create: `apps/seqpoint_app/android/app/src/main/res/xml/board_widget_info.xml`
- Create: `apps/seqpoint_app/android/app/src/main/res/layout/widget_board.xml`
- Create: `apps/seqpoint_app/android/app/src/main/res/drawable/widget_board_bg.xml`
- Modify: `apps/seqpoint_app/android/app/src/main/AndroidManifest.xml`
- Test: `apps/seqpoint_app/test/mobile_widget_and_deeplink_test.dart`

**Interfaces:**
- Consumes: `ItemRepository`、`NoteRepository`、`home_widget: ^0.9.4`
- Produces:
  - `MobileWidgetService`（就地升级）：保留 `updateTodayCount`，新增 `Future<void> syncBoardWidget(SeqDatabase db)` 写入 `{todayRemaining, overdueCount, updatedAt, items, pinnedNotes}` 并刷新 `BoardWidgetProvider`
  - `seqpoint://open/capture` 深链路由（已打开未保存编辑页时提示先保存关闭）

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/mobile_widget_and_deeplink_test.dart`**

断言：`syncBoardWidget` 序列化最多 5 条未挂起待办与 2 张置顶/活跃便签并调用 `HomeWidget.updateWidget(androidName: 'BoardWidgetProvider')`；`seqpoint://open/capture` 在空闲态推入 `QuickCapturePage`，在有未保存 `NoteEditor` 时提示不强行覆盖。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/mobile_widget_and_deeplink_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `MobileWidgetService` 升级、深链路由与 Android 小组件资源**

小组件 XML 使用暖象牙纸背景 `#FAF7F0`、细边框 `#E6DEC8`、琥珀金角标 `#F3C64F`、墨色标题 `#221E17`；`board_widget_info.xml` 设 `updatePeriodMillis="1800000"` 并支持水平/垂直缩放。

- [ ] **Step 4: 运行分析、测试并校验 Manifest/XML**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/mobile_widget_and_deeplink_test.dart -r compact }; powershell -Command "foreach ($f in @('AndroidManifest.xml','res\xml\board_widget_info.xml','res\layout\widget_board.xml','res\drawable\widget_board_bg.xml')) { [xml](Get-Content (Join-Path 'd:\app\SeqPoint\apps\seqpoint_app\android\app\src\main' $f)) | Out-Null }; Write-Output 'All Android XML OK'"`
Expected: `No issues found!`、测试通过、`All Android XML OK`。

---

### Task 4: 全量回归验证、截图视觉目检与 Windows Release 重编译拉起

**Files:**
- Modify: `apps/seqpoint_app/integration_test/ui_screenshots_test.dart`（补充 `CalendarView`、`AnalyticsView`、`AiSettingsPage`、`ReminderSettingsPage`、`BackupSettingsPage` 截图）

**Interfaces:**
- Consumes: Plan 1–5 全部完成代码
- Produces: 可直接运行的最新 `build\windows\x64\runner\Release\seqpoint_app.exe` 与 V3 视觉验收截图

- [ ] **Step 1: 跑通 `seqpoint_core` 与 `seqpoint_app` 全量分析与单元测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test -r compact }; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test -r compact }`
Expected: 两边均 `0 errors / 0 warnings`，全部既有及新增用例通过。

- [ ] **Step 2: 运行 Windows 集成测试与新页面截图采集，并通过 `read_file` 目检**

Run: `$env:SEQ_SHOTS='C:\Users\qingm\.gemini\antigravity\brain\c4171bae-16e0-4bce-984f-4c708c6fe244\scratch\shots_v3'; New-Item -ItemType Directory -Force $env:SEQ_SHOTS | Out-Null; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test integration_test/ui_screenshots_test.dart -d windows; if ($LASTEXITCODE -eq 0) { flutter test integration_test/windows_note_editor_test.dart -d windows }`
Expected: 全部通过；使用 `read_file` 检查新增的日历、复盘、AI 预设、提醒与备份截图符合暖纸编辑风 V2、无截断/溢出/乱码/Emoji 图标。

- [ ] **Step 3: 停止旧进程并重新编译 Windows Release**

Run: `Get-Process -Name seqpoint_app -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 500; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter build windows --release`
Expected: 成功生成 `build\windows\x64\runner\Release\seqpoint_app.exe`。

- [ ] **Step 4: 通过 `Win32_Process.Create` 独立拉起 Release 程序并核验进程存活**

Run: `Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = 'd:\app\SeqPoint\apps\seqpoint_app\build\windows\x64\runner\Release\seqpoint_app.exe'; CurrentDirectory = 'd:\app\SeqPoint\apps\seqpoint_app\build\windows\x64\runner\Release' }; Start-Sleep -Seconds 2; Get-Process -Name seqpoint_app | Select-Object Id,Responding,MainWindowTitle`
Expected: 新 PID 存活且 `Responding: True`。若本机未安装 Android SDK，向用户如实报告 Android 原生 Kotlin 代码已完成 XML 合法性校验但未打包 APK。
