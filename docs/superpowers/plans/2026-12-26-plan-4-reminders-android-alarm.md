# 提醒策略与 Android 强闹钟包（Plan 4）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 落地可编辑并持久化的提醒策略、晚间汇总调度、5 秒试响、多阶段提醒与强闹钟三态选择，以及 Android 原生锁屏强闹钟（`setAlarmClock` + 重启重排）与国产 ROM 保活/权限诊断引导。

**Architecture:** `ReminderPolicy` 扩展 `digestEnabled`/`strongAlarmForImportant`/`shiftPastQuiet`；`ReminderCoordinator` 在无 `policyLoader` 注入时默认 `digestEnabled = false` 保持全部旧测试零回归，在 `SeqApp` 中注入 `ReminderPolicyStore` 后按用户偏好默认开启晚间汇总；Android 强闹钟走独立 `MethodChannel('seqpoint/android_alarm')` 并跳过同 ID 的 `flutter_local_notifications` 调度以防双响。

**Tech Stack:** Dart 3.13、Flutter、`shared_preferences`、`flutter_local_notifications`、Kotlin / Android `AlarmManager`

**Spec:** `docs/superpowers/specs/2026-12-26-remind-suite-design.md`（第 4.4、4.5、5.4 节）

## Global Constraints

- `ReminderCoordinator` 默认构造（未传 `policyLoader`）必须保持 `digestEnabled == false`，保护 `reminder_coordinator_test` / `reminder_snooze_test` / `reminder_settings_test` / `reminder_app_test` 等既有测试断言。
- `offsetMinutes == 0, enabled == false` 是显式抑制「准时」提醒的唯一标记；旧库仅含 `relative(-15m)` 时仍保留 `dueAt` 准时提醒。
- `ItemEditorPage` 严禁新增额外的 `SwitchListTile` 或 `TextFormField`（使用 `FilterChip` / `SegmentedButton` / `Wrap` 实现多阶段与强闹钟三态）。
- Android `AlarmRingingActivity` 点击「我已处理」只能拉起 `MainActivity` 交由 Dart 端处理，严禁 Kotlin 直写 SQLite 绕过 `SyncOutbox`。
- Windows PowerShell 5.1 禁止 `&&`/`||`；严禁自动 `git commit`。

## Review Focus

- `shiftPastQuiet` 面对跨午夜勿扰（`22:00–08:00`）时，输入 `23:30` 必须顺延至**次日** `08:00`，输入 `02:00` 必须顺延至**当日** `08:00`，输入 `14:00` 原样返回（Task 1 测试）。
- 晚间汇总 `digest|YYYY-MM-DD` 昨晚过期时不得被 `_prepareCatchUp` 当成漏期事项补报；当 `capacity: 2` 且已有 2 条近期业务提醒时，`digest` 不得挤占业务提醒槽位（Task 2 测试）。
- 用户在 `ItemEditorPage` 新建一个 40 分钟后到期的事项并点击「按重要度推荐」后保存，已过去的 `提前 1 天` 与 `提前 2 小时` 阶段必须自动跳过，不得在保存后立刻补响过期通知（Task 3 测试）。
- Android 强闹钟判定为 true 时，`ReminderCoordinator` 必须跳过 `flutter_local_notifications.schedule`（防止同一提醒双响），取消/改期时同步向两边发出幂等取消（Task 2、Task 4 测试）。
- 用户取消勾选「准时」仅保留「提前 30 分钟」时，数据库写入 `offsetMinutes: 0, enabled: false`，调度器不得再在 `dueAt` 触发准时提醒（Task 2、Task 3 测试）。

---

### Task 1: `ReminderPolicy` 扩展与 `ReminderPolicyStore` 持久化

**Files:**
- Modify: `packages/seqpoint_core/lib/src/reminder/reminder_policy.dart`
- Create: `apps/seqpoint_app/lib/settings/reminder_policy_store.dart`
- Test: `packages/seqpoint_core/test/reminder/reminder_policy_shift_test.dart`
- Test: `apps/seqpoint_app/test/reminder_policy_store_test.dart`

**Interfaces:**
- Consumes: `ReminderPolicy`、`TimeOfDayValue`、`SharedPreferences`
- Produces:
  - `ReminderPolicy`: 新增 `final bool digestEnabled;`（默认 `true`）、`final bool strongAlarmForImportant;`（默认 `true`）、`DateTime shiftPastQuiet(DateTime t)`、`ReminderPolicy copyWith(...)`
  - `ReminderPolicyStore`: `static Future<ReminderPolicyStore> open()`、`ReminderPolicy read()`、`Future<void> save(ReminderPolicy policy)`

- [ ] **Step 1: 编写失败测试**

- `reminder_policy_shift_test.dart`：断言 `22:00–08:00` 跨午夜下 `shiftPastQuiet` 处理 `23:30`（次日 08:00）、`02:00`（当日 08:00）、`14:00`（不变），以及同日勿扰 `13:00–14:00` 处理 `13:20`（当日 14:00）。
- `reminder_policy_store_test.dart`：断言默认值、保存重载一致、损坏 JSON 回退安全默认值。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/reminder/reminder_policy_shift_test.dart; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/reminder_policy_store_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `ReminderPolicy` 扩展与 `ReminderPolicyStore`**

`ReminderPolicyStore` 使用键名 `'seqpoint.reminder.policy'` 读写 JSON，读取异常安全回落默认值。

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/reminder/ -r compact }; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/reminder_policy_store_test.dart -r compact }`
Expected: 两边均 `No issues found!` 且测试全通过。

---

### Task 2: `ReminderCoordinator` 接入策略、晚间汇总、5 秒试响与强闹钟通道抽象

**Files:**
- Create: `apps/seqpoint_app/lib/platform/android_alarm_bridge.dart`
- Modify: `apps/seqpoint_app/lib/app/reminder_coordinator.dart`
- Modify: `apps/seqpoint_app/lib/app/seq_app.dart`（为 `ReminderCoordinator` 注入 `policyLoader`）
- Test: `apps/seqpoint_app/test/reminder_policy_coordinator_test.dart`

**Interfaces:**
- Consumes: `ReminderPolicy`、`ReminderPolicyStore`、`Item.isSuspendedAt`、`AlarmOverride`（Plan 1 & Task 1）
- Produces:
  - `typedef AlarmBridge = ({Future<void> Function(int id, String itemId, String title, DateTime fireAt) schedule, Future<void> Function(int id) cancel});`
  - `ReminderCoordinator`: 新增可选参数 `Future<ReminderPolicy> Function()? policyLoader`、`AlarmBridge? alarmBridge`；新增 `Future<void> scheduleTestReminder({Duration delay = const Duration(seconds: 5)})`
  - `AndroidAlarmBridge`: 封装 `MethodChannel('seqpoint/android_alarm')` 的调度、取消、ROM 诊断与跳转方法

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/reminder_policy_coordinator_test.dart`**

断言：
- 无 `policyLoader` 默认构造不生成 `digest|` 计划；注入 `digestEnabled: true` 后按自然日生成 `digest|YYYY-MM-DD`，`_prepareCatchUp` 跳过过期 `digest|`，`capacity: 2` 时业务事项优先于 `digest`。
- 存在 `offsetMinutes: 0, enabled: false` 记录时不生成 `dueAt` 准时通知；仅存在 `offsetMinutes: -15, enabled: true`（无 `0` 禁用标记）时仍同时触发 `-15m` 与 `dueAt`。
- 挂起事项不生成任何提醒；非强提醒命中勿扰时段且未开 P0 穿透时顺延至 `shiftPastQuiet`；`scheduleTestReminder()` 排定 5 秒后 `'序点测试提醒'`。
- 传入 `alarmBridge` 且判定强闹钟时仅调用 `alarmBridge.schedule`，不调用 `notifications.schedule`；取消时两边均调用 `cancel`。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/reminder_policy_coordinator_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `AndroidAlarmBridge` 与 `ReminderCoordinator` 增强并在 `SeqApp` 接线**

`SeqApp` 在 Android 端注入 `AndroidAlarmBridge`，各端均注入 `ReminderPolicyStore.open().then((s) => s.read())`（注意测试中如未 mock `SharedPreferences` 应优雅降级至默认策略 `digestEnabled: false` 或通过 `try/catch` 回退，确保既有 `reminder_app_test.dart` 零回归）。

- [ ] **Step 4: 运行分析与全部提醒测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/reminder_coordinator_test.dart test/reminder_snooze_test.dart test/reminder_settings_test.dart test/reminder_app_test.dart test/reminder_policy_coordinator_test.dart -r compact }`
Expected: `No issues found!` 且全部新旧提醒测试通过。

---

### Task 3: 可编辑 `ReminderSettingsPage`、动态汇总提示卡与 `ItemEditorPage` 多阶段/强闹钟 UI

**Files:**
- Modify: `apps/seqpoint_app/lib/settings/reminder_settings_page.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/today_view.dart`（晚间汇总卡动态读取策略）
- Modify: `apps/seqpoint_app/lib/mobile/today_page.dart`（晚间汇总卡动态读取策略）
- Modify: `apps/seqpoint_app/lib/shared/item_editor_page.dart`
- Test: `apps/seqpoint_app/test/reminder_editor_and_settings_test.dart`

**Interfaces:**
- Consumes: `ReminderPolicyStore`、`ReminderCoordinator.scheduleTestReminder`、`AndroidAlarmBridge`（Task 1–2）
- Produces:
  - `ReminderSettingsPage`: 新增可选 `loadPolicy`、`romDiagnostics` 注入参数（便于跨平台 widget test），全部策略项可交互保存 + `'测试提醒（5 秒后试响）'` 按钮 + Android 专属诊断卡
  - `ItemEditorPage`: 在 `_due != null` 时渲染多阶段 `FilterChip`（`准时/10分钟/30分钟/1小时/2小时/1天` + `'按重要度推荐'`）与强闹钟三态 `SegmentedButton<AlarmOverride>`

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/reminder_editor_and_settings_test.dart`**

断言：
- `ReminderSettingsPage` 可开关晚间汇总、切换紧急穿透勿扰、点击 `'测试提醒（5 秒后试响）'` 调用 `scheduleTestReminder`；注入 Android 诊断信息时展示 ROM 名称与三项权限状态按钮。
- `ItemEditorPage` 仍只有 1 个 `SwitchListTile` 与 1 个 `TextFormField`；设置 40 分钟后到期并选 `'按重要度推荐'` 保存后，`ReminderRepository` 仅写入仍在未来的 `[-30, 0]` 阶段；取消勾选 `'准时'` 保存后写入 `offsetMinutes: 0, enabled: false`。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/reminder_editor_and_settings_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `ReminderSettingsPage`、动态汇总提示卡与 `ItemEditorPage` 多阶段/强闹钟控件**

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/item_edit_test.dart test/reminder_settings_test.dart test/reminder_editor_and_settings_test.dart -r compact }`
Expected: `No issues found!` 且测试全部通过。

---

### Task 4: Android 原生锁屏强闹钟与国产 ROM 诊断模块

**Files:**
- Create: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/AlarmScheduler.kt`
- Create: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/AlarmReceiver.kt`
- Create: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/AlarmBootReceiver.kt`
- Create: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/AlarmRingingActivity.kt`
- Create: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/RomDiagnostics.kt`
- Modify: `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/MainActivity.kt`
- Modify: `apps/seqpoint_app/android/app/src/main/AndroidManifest.xml`

**Interfaces:**
- Consumes: `MethodChannel('seqpoint/android_alarm')`（Task 2）
- Produces:
  - 原生方法：`scheduleAlarm`, `cancelAlarm`, `getRomDiagnostics`, `openExactAlarmSettings`, `openFullScreenIntentSettings`, `openBatterySettings`, `openAutostartSettings`
  - 锁屏响铃页三按钮：`我已处理`（拉起 `MainActivity` 传 `itemId` extra）、`10 分钟后再响`（原生重排）、`关闭闹钟`

- [ ] **Step 1: 编写/核对清单权限与 Channel 契约**

在 `AndroidManifest.xml` 声明 `USE_FULL_SCREEN_INTENT`、`WAKE_LOCK`、`AlarmReceiver`、`AlarmBootReceiver`（`BOOT_COMPLETED` / `MY_PACKAGE_REPLACED`）及 `AlarmRingingActivity`（`showWhenLocked="true"`, `turnScreenOn="true"`, `launchMode="singleTop"`）。

- [ ] **Step 2: 实现 5 个 Kotlin 原生类并在 `MainActivity.kt` 注册通道**

`AlarmScheduler.kt` 使用 `AlarmManager.setAlarmClock` 调度，并在 Android `SharedPreferences` 持久化未触发闹钟供 `AlarmBootReceiver.kt` 重启重排；`AlarmRingingActivity.kt` 使用暖象牙纸高对比原生布局、`AudioAttributes.USAGE_ALARM` 铃声与震动；`MainActivity.kt` 同时在 `onCreate` 与 `onNewIntent` 处理来自「我已处理」的 `itemId` extra 并回传给 Dart 端；`RomDiagnostics.kt` 覆盖小米/华为/荣耀/OPPO/vivo/三星及通用 Android。

- [ ] **Step 3: 检查 XML 合法性与 Dart/Kotlin 一致性**

Run: `powershell -Command "[xml](Get-Content 'd:\app\SeqPoint\apps\seqpoint_app\android\app\src\main\AndroidManifest.xml') | Out-Null; Write-Output 'Manifest XML OK'"`
（若本机已配置 Android SDK，同步运行 `flutter build apk --debug` 验证 Kotlin 编译；若未配置则在交付时明确说明。）

- [ ] **Step 4: 回归校验 `apps/seqpoint_app` 分析**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos`
Expected: `No issues found!`。
