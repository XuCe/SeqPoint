# 解析与周期增强包（Plan 1）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 完成 SQLite `v14` 增量迁移与 `Item` 字段扩展，升级中文时间/语法解析与残词清理，实现周期编码计算与勾选完成时自动滚出下一期，并在 `QuickComposer` 中开放周期预览与徽标。

**Architecture:** 仅在 `items` 表追加 3 个可空列（`recurrence`、`suspended_until`、`alarm_override`），不改动 `Operation.syncFields`，使 E2EE 同步投影器与历史快照校验 100% 向后兼容；核心解析与周期滚动规则全部沉淀在 `packages/seqpoint_core` 纯 Dart 层，`apps/seqpoint_app` 仅复用核心层结果做预览与提示。

**Tech Stack:** Dart 3.13、`sqlite3`、Flutter、`package:test`、`flutter_test`

**Spec:** `docs/superpowers/specs/2026-12-26-remind-suite-design.md`（第 4.1–4.3、5.1 节）

## Global Constraints

- 严禁开启 SQLite WAL 模式（`RestoreSession` 拒绝 `-wal`/`-shm` 辅助文件）。
- 严禁修改 `packages/seqpoint_core/lib/src/sync/operation.dart` 中的 `Operation.syncFields`、`operation_validation.dart` 与 `sync_projector.dart`。
- 严禁触碰 `%APPDATA%\com.seqpoint\seqpoint_app` 与 `%LOCALAPPDATA%\Programs\SeqPoint`。
- 严禁破坏 `SeqTokens.noteYellow`、`SeqTokens.noteInk` 与 `StickyWindow`/`NoteDetailPage` 既有契约；UI 严格遵守方案 A 暖纸编辑风 V2（零 Emoji 图标）。
- Windows PowerShell 5.1 环境禁止使用 `&&` 或 `||`，使用 `;` 并检查 `$LASTEXITCODE`。
- 严禁未经用户明确确认执行 `git add` / `git commit` / `git push` / `git reset` / `git checkout --`。
- 严格遵循仓库 lint：`always_declare_return_types`、`prefer_final_locals`、`prefer_single_quotes`、`avoid_print`、`unawaited_futures`。

## Review Focus

- `'8:59 0号会议室'` 等含 `0号` / `32号` 非法日期数字的文本必须忽略非法日期片段而不吞掉有效时刻 `'8:59'`（Task 2 测试）。
- `'买两箱牛奶'` 等正文中文数字不得被中文数字转写误改，`'快点!!'` 句尾感叹号不得被识别为 `p1` 优先级（Task 2 测试）。
- 周期规则 `monthly:31` 在 2 月应钳位为 `2/28`（闰年 `2/29`），`yearly:2-29` 在平年应钳位为 `2/28`（Task 3 测试）。
- `polishTaskTitle` 遇到剥离残词后有效字符 `< 2` 的短标题（如 `'交'`）必须回退保留原文，不得返回空串或单字（Task 2 测试）。
- 重复触发或同事务内已存在相同 `(title, recurrence, dueAt)` 的未完成实例时，`NoteService.toggleItem` 不得重复生成下一期；撤销完成（`done -> todo`）不得删除已生成的下一期（Task 3 测试）。

---

### Task 1: SQLite `v14` 迁移、`AlarmOverride` 与 `Item` 仓储扩展

**Files:**
- Modify: `packages/seqpoint_core/lib/src/db/migrations.dart`
- Modify: `packages/seqpoint_core/lib/src/model/enums.dart`
- Modify: `packages/seqpoint_core/lib/src/model/item.dart`
- Modify: `packages/seqpoint_core/lib/src/repo/mappers.dart`
- Modify: `packages/seqpoint_core/lib/src/repo/item_repository.dart`
- Modify: `packages/seqpoint_core/lib/src/service/note_service.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Test: `packages/seqpoint_core/test/db/item_v14_migration_test.dart`

**Interfaces:**
- Consumes: `migrations`、`SeqDatabase`、`RowMappers`、`SyncOutbox`
- Produces:
  - `latestSchemaVersion = 14`
  - `enum AlarmOverride { inherit, on, off }`（从 `seqpoint_core.dart` 导出）
  - `Item`: 新增 `final String? recurrence;`、`final DateTime? suspendedUntil;`、`final AlarmOverride alarmOverride;`（默认 `AlarmOverride.inherit`）、`static final DateTime indefiniteSuspendUtc = DateTime.utc(9999, 12, 31, 23, 59, 59);`、`bool get isRecurring`、`bool isSuspendedAt(DateTime now)`、`bool get isIndefinitelySuspended`；`isOverdue(DateTime now)` 更新为排除挂起；`copyWith` 新增 `recurrence`、`clearRecurrence`、`suspendedUntil`、`clearSuspendedUntil`、`alarmOverride`
  - `ItemRepository`:
    - `List<Item> listItems({String titleKeyword = '', ItemStatus? status = ItemStatus.todo, int limit = 500, bool withTriggerOnly = false, bool includeSuspended = true, bool suspendedOnly = false, DateTime? now})`
    - `List<Item> remindable({bool withTriggerOnly = false, DateTime? now})`
    - `List<Item> dueOn(DateTime day, {DateTime? asOf})`
    - `int dueThroughTodayCount(DateTime day)`
    - `List<Item> overdue(DateTime now)`
    - `bool saveEdits(Item original, {required String title, required Priority priority, required DateTime? dueAt, String? recurrence, bool updateRecurrence = false, DateTime? suspendedUntil, bool updateSuspendedUntil = false, AlarmOverride? alarmOverride})`
  - `NoteService.saveItemEdits(Item original, {required String title, required Priority priority, required DateTime? dueAt, String? recurrence, bool updateRecurrence = false, DateTime? suspendedUntil, bool updateSuspendedUntil = false, AlarmOverride? alarmOverride})`

- [ ] **Step 1: 编写失败测试 `packages/seqpoint_core/test/db/item_v14_migration_test.dart`**

```dart
test('v13 迁移到 v14 保留旧数据并支持周期/挂起/强闹钟读写与约束', () {
  // 构造 v13 库写入一条 item -> migrate() -> expect(db.schemaVersion, 14)
  // 插入 alarm_override='bad' 应抛出 SqliteException
  // 写入 recurrence='weekly:1'、suspendedUntil=futureUtc、alarmOverride=AlarmOverride.on
  // 验证 isRecurring==true、isSuspendedAt(now)==true、isOverdue(now)==false
  // 验证 overdue(now)/remindable(now: now)/dueOn(now)/dueThroughTodayCount(now) 排除挂起项
  // 验证 dueOn(wakeDay) 当 asOf 默认取 wakeDay 时可看到已唤醒项
  // 验证 listItems(suspendedOnly: true, now: now) 仅返回挂起项
});

test('SyncProjector 更新同一 Item 时保留本机 v14 三列', () {
  // 本地写入 recurrence='daily'、suspendedUntil=futureUtc、alarmOverride=AlarmOverride.on
  // 模拟远端更高 HLC 更新 title 后执行 SyncProjector(db).project()
  // 验证 title 更新，但三列原样保留
});

test('saveEdits 对 recurrence/suspendedUntil/alarmOverride 执行乐观并发冲突检测', () {
  // 另一连接/直接 update 修改 recurrence 后，用旧 original 调 saveEdits(updateRecurrence: true) 返回 false
  // 修改未冲突字段时合并保留对方改动并返回 true
});
```

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/db/item_v14_migration_test.dart`
Expected: FAIL（`AlarmOverride` 未定义、`latestSchemaVersion` 仍为 13）。

- [ ] **Step 3: 实现 `v14` 迁移与 `Item`/`ItemRepository`/`NoteService` 扩展**

按 Spec 4.1–4.2 实现：`migrations[14]` 追加 3 列与 `idx_items_suspended`；`ItemRepository.insert`/`update` 写入 `recurrence`、`suspended_until`、`alarm_override`；`dueOn(day, {DateTime? asOf})` 以 `asOf ?? DateTime(day.year, day.month, day.day)` 判定挂起；`saveEdits` 对三字段加入与 `dueAt` 相同的乐观锁比较；在 `seqpoint_core.dart` 导出。

- [ ] **Step 4: 运行测试与静态分析确认通过**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/db/ test/backup/snapshot_validation_test.dart test/sync/ -r compact }`
Expected: `No issues found!` 且全部测试通过。

---

### Task 2: `TimeParser`、`SyntaxParser` 增强与 `polishTaskTitle`

**Files:**
- Modify: `packages/seqpoint_core/lib/src/ai/rules/time_parser.dart`
- Modify: `packages/seqpoint_core/lib/src/ai/rules/syntax_parser.dart`
- Test: `packages/seqpoint_core/test/ai/time_parser_enhanced_test.dart`
- Test: `packages/seqpoint_core/test/ai/syntax_parser_enhanced_test.dart`

**Interfaces:**
- Consumes: `AlarmOverride`（Task 1）
- Produces:
  - `ParsedTime`（签名不变，`recurrence` 输出对齐 Spec 4.3：`daily`、`weekdays`、`interval_days:<N>`、`weekly:<d1,...>`、`biweekly:<1..7>`、`monthly:<1..31>`、`monthly_last`、`yearly:<M>-<D>`）
  - `ParsedSyntax({required this.cleanTitle, this.tagNames = const [], this.priorityName, this.stageOffsetsMinutes = const [], this.alarmOverride = AlarmOverride.inherit})`
  - `String polishTaskTitle(String cleanTitle, {String? matchedTimeText})`（从 `syntax_parser.dart` 并经 `seqpoint_core.dart` 导出）

- [ ] **Step 1: 编写失败测试**

在 `time_parser_enhanced_test.dart` 与 `syntax_parser_enhanced_test.dart` 覆盖：
- 相对与复合时长：`半小时后`（+30m，`hasExplicitClock: true`）、`1个半小时后`（+90m）、`2小时15分钟后`（+135m）、`2天3小时后`、`+30m`、`+2h`、`+3d`。
- 局部中文数字：`十五分钟后`、`两小时后`、`一刻`（15 分）、`三刻`（45 分）；`买两箱牛奶` 返回 `null`（不误改正文数字）。
- 日期与非法值：`15号`、`月底` / `月末`、`2026-12-30`、`12-30`；`'8:59 0号会议室'` 仍匹配 `'8:59'`；`32号开会` 忽略非法日期。
- 时间段：`10-12点`、`9:00-11:00`、`下午2点到4点`、`14:00~16:00` 均取起始时刻且 `matchedText` 覆盖整个区间。
- 周期扩展与时刻合并：`每个工作日早上9点`（`weekdays` + 09:00）、`每两周周五下午5点半`（`biweekly:5` + 17:30）、`每月底`（`monthly_last`）、`每隔3天`（`interval_days:3`）、`每隔1天`（归一为 `daily`）、`每年6月1日`（`yearly:6-1`）、`每周一三五`（`weekly:1,3,5`）。
- 语法标记：`@0 @30m @1h @2h @1d` 解析出 `[0, -30, -60, -120, -1440]`；`!alarm`/`!闹钟`/`要加闹钟` → `AlarmOverride.on`；`!noalarm`/`!静音`/`不要闹钟` → `AlarmOverride.off`；`!紧急`/`!!!`（独立边界）→ `'p0'`，`!重要`/`!!`（独立边界）→ `'p1'`；`'快点!!'` 的 `priorityName` 为 `null`。
- `polishTaskTitle`：`'提醒我明天交报表'` + `'明天'` → `'交报表'`；`'周五前提交方案'` + `'周五'` → `'提交方案'`；`'明天交前'` + `'明天'`（剥离 `'前'` 后仅 1 字 `< 2`）→ 回退保留剥离残词前的 `'交前'`；`'别忘了周五之前发邮件'` + `'周五'` → `'发邮件'`。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/ai/time_parser_enhanced_test.dart test/ai/syntax_parser_enhanced_test.dart`
Expected: FAIL（新字段与 `polishTaskTitle` 未定义、新时间语法返回 `null`）。

- [ ] **Step 3: 实现 `TimeParser`、`SyntaxParser` 与 `polishTaskTitle`**

注意匹配优先级：周期（含可选尾随时刻）→ 相对/复合时长 → 日期时段合一词（`今晚`/`明早`）→ 时间段 → 绝对/相对日期 + 时刻；`N号/N日` 仅接受 `1..31`，越界时继续尝试其他分支而不返回整句 `null`。

- [ ] **Step 4: 运行全部解析与回归测试确认通过**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/ai/time_parser_test.dart test/ai/time_parser_regression_test.dart test/ai/time_parser_enhanced_test.dart test/ai/syntax_parser_test.dart test/ai/syntax_parser_enhanced_test.dart -r compact }`
Expected: `No issues found!` 且含既有 `time_parser_regression_test.dart` 在内全部通过。

---

### Task 3: `RecurrenceCalculator`、`OrganizeService`/`OrganizeApplier` 周期放开与完成时自动滚出下一期

**Files:**
- Create: `packages/seqpoint_core/lib/src/reminder/recurrence_calculator.dart`
- Modify: `packages/seqpoint_core/lib/src/ai/organize_proposal.dart`
- Modify: `packages/seqpoint_core/lib/src/ai/organize_service.dart`
- Modify: `packages/seqpoint_core/lib/src/ai/organize_applier.dart`
- Modify: `packages/seqpoint_core/lib/src/service/note_service.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Modify: `packages/seqpoint_core/test/ai/organize_service_test.dart`（更新第 92–103 行旧断言）
- Test: `packages/seqpoint_core/test/reminder/recurrence_calculator_test.dart`
- Test: `packages/seqpoint_core/test/service/recurring_rollover_test.dart`

**Interfaces:**
- Consumes: `Item` v14 字段、`TimeParser`、`SyntaxParser`、`polishTaskTitle`（Task 1–2）
- Produces:
  - `RecurrenceCalculator.nextOccurrence(String recurrence, DateTime anchorLocal, {DateTime? afterLocal}) -> DateTime?`
  - `RecurrenceCalculator.describe(String recurrence) -> String`
  - `ProposedItem`: 新增 `final List<int> stageOffsetsMinutes;`（默认 `const []`）、`final AlarmOverride alarmOverride;`（默认 `AlarmOverride.inherit`）
  - `OrganizeApplier.apply(OrganizeProposal)`: 写入 `recurrence`、`alarmOverride` 及仍在未来的 `ReminderMode.relative` 阶段记录
  - `NoteService.toggleItem(String itemId)`: `todo -> done` 且 `isRecurring` 时幂等生成下一期

- [ ] **Step 1: 编写失败测试并更新 `organize_service_test.dart:92-103`**

- `recurrence_calculator_test.dart` 覆盖：`daily`、`weekdays`（周五→下周一）、`interval_days:3`、`weekly:1,3,5`、`biweekly:5`、`monthly:31`（2026-01-31→2026-02-28，2028-01-31→2028-02-29）、`monthly_last`、`yearly:2-29`（2024→2025-02-28）、无效编码返回 `null`、`describe` 简体中文文案。
- `recurring_rollover_test.dart` 覆盖：
  - 勾选完成周期事项后：原事项 `isDone == true` 且绑定行变为 `[x]`，新事项 `status == todo`、`lineIndex == null`、`note.rawContent` 未被改写、标签与 `relative` 提醒模板已复制（`lastFiredAt == null`、`snoozeCount == 0`）。
  - 幂等防重：若库中已存在同 `(title, recurrence, dueAt == nextDue)` 的未完成项，不再重复创建。
  - 撤销完成（`done -> todo`）：保留已生成的下一期实例不删除。
- 更新 `organize_service_test.dart:92-103`：断言 `'每天备份'` 被生成为 `recurrence == 'daily'` 的事项（`proposal.items` 长度变为 2），`'- [ ] 明天交报表 #项目A !P1'` 经 `polishTaskTitle` 后 `title == '交报表'`。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/reminder/recurrence_calculator_test.dart test/service/recurring_rollover_test.dart test/ai/organize_service_test.dart`
Expected: FAIL（`RecurrenceCalculator` 未定义、`organize_service_test` 周期过滤与旧标题不匹配）。

- [ ] **Step 3: 实现 `RecurrenceCalculator`、`OrganizeService`/`OrganizeApplier` 与 `NoteService.toggleItem` 滚动**

注意：`OrganizeApplier` 写入 `stageOffsetsMinutes` 时过滤掉 `dueAt == null` 或 `dueAt.add(Duration(minutes: offset)) <= now` 的过期阶段；`NoteService.toggleItem` 幂等检查与插入在同一事务内完成。

- [ ] **Step 4: 运行 `seqpoint_core` 全量分析与测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test -r compact }`
Expected: `No issues found!` 且全部 941+ 既有及新增测试通过。

---

### Task 4: `QuickComposer` 周期预览与滚出轻提示

**Files:**
- Modify: `apps/seqpoint_app/lib/shared/quick_composer.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/today_view.dart`
- Modify: `apps/seqpoint_app/lib/mobile/today_page.dart`
- Test: `apps/seqpoint_app/test/quick_composer_recurrence_test.dart`

**Interfaces:**
- Consumes: `RecurrenceCalculator`、`polishTaskTitle`、`ParsedSyntax`（Task 2–3）
- Produces:
  - `ComposerLine`: 新增 `final String? recurrence;`、`final AlarmOverride alarmOverride;`、`final List<int> stageOffsetsMinutes;`
  - `previewComposerLines` 放开周期行识别，并用 `polishTaskTitle` 生成预览标题

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/quick_composer_recurrence_test.dart`**

验证：
- 输入 `'每周五下午5点发周报'`，`previewComposerLines` 返回 `isItem == true`、`recurrence == 'weekly:5'`、`title == '发周报'`；
- 组件渲染周期徽标 `'每周五'`（使用 `SeqBadge`，不含 Emoji 图标）；
- 勾选完成周期事项后，SnackBar 提示 `'已生成下期事项：M/D'`。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/quick_composer_recurrence_test.dart`
Expected: FAIL（`ComposerLine.recurrence` 不存在、周期行被判定为备注）。

- [ ] **Step 3: 修改 `quick_composer.dart`、`today_view.dart`、`today_page.dart`**

在 `_PreviewRow` 对 `line.recurrence != null` 渲染 `SeqBadge(RecurrenceCalculator.describe(line.recurrence!))`，对 `line.alarmOverride == AlarmOverride.on` 渲染 `Icons.alarm` 矢量提示；在 `TodayView._toggle` / `TodayPage._toggle` 完成周期项时查询刚生成的新期并弹出 `'已生成下期事项：M/D'`。

- [ ] **Step 4: 运行前端静态分析与相关测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/quick_composer_recurrence_test.dart test/organize_confirm_card_test.dart -r compact }`
Expected: `No issues found!` 且测试全部通过（注意 `organize_confirm_card_test.dart` 不得出现 `'未开放'` 文案）。
