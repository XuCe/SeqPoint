# 效率视图与复盘包（Plan 3）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 落地自然语言组合检索、事项挂起/恢复、2 小时重要日程冲突预警横幅、可折叠月/周联动日历视图，以及阶段复盘统计（UTF-8 BOM CSV、Markdown 导出与本地/AI 周报生成）。

**Architecture:** `SmartQueryParser`、`ScheduleConflictDetector` 与 `AnalyticsService` 作为纯 Dart 核心服务置于 `packages/seqpoint_core`；桌面端 `SideNav` 扩为 `今日 / 便签 / 事项 / 日历 / 复盘 / 已关闭` 6 项，移动端保持三栏底栏不变，在 `TodayPage` 顶栏挂「日历」、在 `MePage` 挂「效率复盘与周报」；图表使用原生 Flutter 暖纸风格组件绘制。

**Tech Stack:** Dart 3.13、Flutter、`file_picker`、`Clipboard`、`SeqTokens`/`SeqFonts`

**Spec:** `docs/superpowers/specs/2026-12-26-remind-suite-design.md`（第 4.2、5.3 节）

## Global Constraints

- `ItemEditorPage` 既有测试（`apps/seqpoint_app/test/item_edit_test.dart`）依赖编辑页**仅有 1 个 `SwitchListTile` 和 1 个 `TextFormField`**；新增挂起控件严禁使用 `SwitchListTile` 或 `TextFormField`，改用 `Wrap`/`ChoiceChip`/`ListTile`。
- 严格遵循方案 A 暖纸编辑风 V2（`SeqTokens`、`SeqFonts.serifStyle`、`SeqFonts.monoStyle`、矢量 `Icons.*`，零 Emoji 图标）。
- 不引入第三方图表包。
- Windows PowerShell 5.1 禁止 `&&`/`||`；严禁自动 `git commit`。

## Review Focus

- 自然语言查询同时包含相对时间、优先级、标签、状态与关键词（如 `'下周 重要 #周报 已完成 迁移'`）时，必须正确拆分且关键词不得残留时间/状态词（Task 1 测试）。
- `ItemsView` 中已挂起且 `dueAt` 已过期的事项必须落入 `'已挂起'` 分组而非红色 `'逾期'` 分组（修复原第 45 行手写 `due.isBefore(now)`）（Task 2 测试）。
- 日程冲突检测只对同一自然日、未完成、未挂起、`P0/P1` 重要且相邻间隔 `<= 120 分钟` 的事项报警，挂起项或普通 `P4` 项不得误报（Task 1 测试）。
- `AnalyticsService.exportCsv` 输出必须以 UTF-8 BOM `\uFEFF` 开头并正确转义含逗号、双引号和换行的标题，确保 Excel 直接双击中文无乱码（Task 5 测试）。
- 月/周日历跨年跨月（如 12 月末周含次年 1 月、闰年 2 月）点击任意日期格必须正确联动对应 7 日周日程（Task 4 测试）。

---

### Task 1: `SmartQueryParser` 与 `ScheduleConflictDetector` 核心服务

**Files:**
- Create: `packages/seqpoint_core/lib/src/search/smart_query.dart`
- Create: `packages/seqpoint_core/lib/src/reminder/schedule_conflict.dart`
- Modify: `packages/seqpoint_core/lib/src/service/note_service.dart`（添加 `suspendItem` / `resumeItem`）
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Test: `packages/seqpoint_core/test/search/smart_query_test.dart`
- Test: `packages/seqpoint_core/test/reminder/schedule_conflict_test.dart`

**Interfaces:**
- Consumes: `Item` v14 字段（`isSuspendedAt`、`isImportant`、`isRecurring`）（Plan 1 Task 1）
- Produces:
  - `class ParsedQuery`（`timeRange`, `priority`, `tags`, `status`, `suspendedOnly`, `recurringOnly`, `overdueOnly`, `keywords`, `bool get hasStructuredFilters`, `String get summary`）
  - `SmartQueryParser.parse(String raw, DateTime now) -> ParsedQuery`
  - `SmartQueryParser.filterItems(List<Item> items, ParsedQuery query, {required Map<String, List<String>> itemTagNames, required DateTime now}) -> List<Item>`
  - `class ScheduleConflict`（`final DateTime start; final DateTime end; final List<Item> items;`）
  - `List<ScheduleConflict> detectScheduleConflicts(List<Item> items, DateTime now, {Duration window = const Duration(hours: 2)})`
  - `NoteService.suspendItem(String itemId, {required DateTime untilUtc}) -> Item`
  - `NoteService.resumeItem(String itemId) -> Item`

- [ ] **Step 1: 编写失败测试**

- `smart_query_test.dart`：断言 `'下周 重要 #周报 已完成 迁移'` 解析出 `timeRange`（下周一至周日）、`priority == Priority.p1`、`tags == ['周报']`、`status == ItemStatus.done`、`keywords == ['迁移']`；验证 `'已挂起'`、`'周期'`、`'近7天'`、`'未来3天'`、`'逾期'` 与 `filterItems` 过滤准确。
- `schedule_conflict_test.dart`：同一天 10:00 与 11:30 两个 `P1` 触发 1 组冲突；间隔 121 分钟不冲突；其中一项被挂起、已完成或降为 `P4` 不冲突；3 个连锁相距 90 分钟的 `P0/P1` 聚成 1 组 3 项冲突。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/search/smart_query_test.dart test/reminder/schedule_conflict_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `smart_query.dart`、`schedule_conflict.dart` 与 `NoteService.suspendItem`/`resumeItem`**

并在 `seqpoint_core.dart` 导出全部新符号。

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/search/smart_query_test.dart test/reminder/schedule_conflict_test.dart -r compact }`
Expected: `No issues found!` 且测试通过。

---

### Task 2: 挂起交互（`ItemEditorPage`、`ItemTile`）、`ItemsView` 组合检索与 `CommandPalette` 集成

**Files:**
- Modify: `apps/seqpoint_app/lib/shared/item_editor_page.dart`
- Modify: `apps/seqpoint_app/lib/shared/item_tile.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/items_view.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/command_palette.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/main_panel.dart`
- Test: `apps/seqpoint_app/test/items_suspend_and_query_test.dart`

**Interfaces:**
- Consumes: `SmartQueryParser`、`NoteService.suspendItem`/`resumeItem`（Task 1）
- Produces:
  - `ItemsView`: 新增可选参数 `final String? initialQuery;`
  - `PaletteFilterCommand`（`PaletteChoice` 新子类，携带 `final String query; final String summary;`）
  - `ItemTile`: 对 `item.isSuspendedAt(now)` 渲染暖灰 `已挂起` `SeqBadge`

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/items_suspend_and_query_test.dart`**

断言：
- 在 `ItemEditorPage` 点击 `'明天 09:00'` 挂起后，原已逾期事项在 `ItemsView` 中落入 `'已挂起'` 分组而非 `'逾期'` 分组，切换 `'已挂起'` 筛选胶囊可见，点击 `'立即恢复'` 后恢复可见。
- 在 `ItemsView` 输入 `'下周 重要 迁移'`，下方渲染解析提示胶囊条并过滤列表。
- 在 `CommandPalette` 输入 `'下周 重要'`，顶部出现 `'在「事项」中按条件筛选：...'` 命令入口，选中后返回 `PaletteFilterCommand`。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/items_suspend_and_query_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现挂起区、`ItemsView` 修复与 `CommandPalette` 入口**

`ItemEditorPage` 仅用 `Wrap`/`ChoiceChip`/`ListTile` 实现挂起与恢复（严禁加 `SwitchListTile`/`TextFormField`）；`ItemsView._group` 改用 `item.isOverdue(now)` 与 `item.isSuspendedAt(now)`。

- [ ] **Step 4: 运行分析与新旧测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/item_edit_test.dart test/items_suspend_and_query_test.dart -r compact }`
Expected: `No issues found!` 且 `item_edit_test.dart` 全绿。

---

### Task 3: `TodayView` / `TodayPage` 冲突预警横幅

**Files:**
- Create: `apps/seqpoint_app/lib/shared/conflict_banner.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/today_view.dart`
- Modify: `apps/seqpoint_app/lib/mobile/today_page.dart`
- Test: `apps/seqpoint_app/test/conflict_banner_test.dart`

**Interfaces:**
- Consumes: `detectScheduleConflicts`、`ScheduleConflict`（Task 1）
- Produces: `ConflictBanner({super.key, required List<ScheduleConflict> conflicts, required ValueChanged<Item> onTapItem})`

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/conflict_banner_test.dart`**

验证：存在当天 2 个间隔 1 小时内的 `P1` 事项时渲染 `ConflictBanner` 与冲突时段文案；点击事项触发 `onTapItem`；无冲突时不渲染横幅。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/conflict_banner_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `ConflictBanner` 并接入 `TodayView` 与 `TodayPage`**

使用 `SeqTokens.accentSoft` / `Icons.warning_amber_rounded` 暖琥珀编辑风横幅，放在 `TodayView`「今天的序列」上方与 `TodayPage`「接下来」上方。

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/conflict_banner_test.dart -r compact }`
Expected: `No issues found!` 且通过。

---

### Task 4: 可折叠月/周联动日历视图 `CalendarView` 与双端导航挂载

**Files:**
- Create: `apps/seqpoint_app/lib/desktop/panel/calendar_view.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/side_nav.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/main_panel.dart`
- Modify: `apps/seqpoint_app/lib/mobile/today_page.dart`
- Test: `apps/seqpoint_app/test/calendar_view_test.dart`

**Interfaces:**
- Consumes: `ItemRepository.listItems`、`NoteService.toggleItem`、`NoteService.capture`、`ItemEditorPage.open`
- Produces:
  - `PanelSection.calendar`（在 `SideNav` 的 `事项` 下方）
  - `CalendarView({super.key, this.revision = 0, this.onChanged, this.showHeader = true})`

- [ ] **Step 1: 编写失败测试 `apps/seqpoint_app/test/calendar_view_test.dart`**

断言：
- 默认展示当前月网格（周一为首列）与联动 7 日周日程；
- 点击 `'收起月历'` 隐藏月网格、保留周日程，再点 `'展开月历'` 恢复；
- 切换至 `2026-12` 并点击 `2026-12-31`，周日程正确展示包含 `2027-01-01` 的 7 天列且跨年事项可见；
- 在移动端 `TodayPage` 顶部可见 `tooltip: '日历'` 入口。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/calendar_view_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `CalendarView` 并挂载到 `SideNav`/`MainPanel`/`CommandPalette`/`TodayPage`**

月历格内最多渲染 3 个色点（重要未完成/普通未完成/已完成）；宽屏 `>= 1040px` 渲染 7 列周看板，窄屏/移动端渲染按天分组列表；支持点击任意日期 `+` 快速创建该日到期事项。

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/calendar_view_test.dart -r compact }`
Expected: `No issues found!` 且通过。

---

### Task 5: `AnalyticsService` 阶段复盘统计、导出与 AI 周报 `AnalyticsView`

**Files:**
- Create: `packages/seqpoint_core/lib/src/service/analytics_service.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Create: `apps/seqpoint_app/lib/desktop/panel/analytics_view.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/side_nav.dart`
- Modify: `apps/seqpoint_app/lib/desktop/panel/main_panel.dart`
- Modify: `apps/seqpoint_app/lib/mobile/me_page.dart`
- Test: `packages/seqpoint_core/test/service/analytics_service_test.dart`
- Test: `apps/seqpoint_app/test/analytics_view_test.dart`

**Interfaces:**
- Consumes: `ItemRepository`、`TagRepository`、`AiSettingsStore`、`AiMarkdownProvider`（Plan 2）
- Produces:
  - `enum AnalyticsRangePreset { week, month, quarter, year, lastMonth, all, custom }`
  - `class AnalyticsRange`、`class TagStat`、`class TrendBucket`、`class AnalyticsSummary`
  - `AnalyticsService(SeqDatabase db)`: `summarize(AnalyticsRange range, {DateTime? now})`, `exportCsv(AnalyticsSummary summary)`, `exportMarkdown(AnalyticsSummary summary)`, `buildLocalReport(AnalyticsSummary summary)`, `({String systemPrompt, String userPrompt}) buildAiReportPrompts(AnalyticsSummary summary)`
  - `PanelSection.analytics`（在 `SideNav` 的 `日历` 下方）及 `AnalyticsView`

- [ ] **Step 1: 编写失败测试**

- `analytics_service_test.dart`：断言完成率、按时完成率、平均耗时（小时）、标签排行、趋势分桶准确；断言 `exportCsv` 以 `\uFEFF` 开头且正确转义含 `,` `"` `\n` 的标题；断言 `exportMarkdown` 与 `buildLocalReport` 输出合法 Markdown 表格与清单。
- `analytics_view_test.dart`：断言区间切换重算指标、原生趋势条形图渲染无溢出、点击 `'生成阶段总结'` 在本地模式直接产出报告并支持 `'复制 Markdown'` 与 `'存为便签'`；在移动端 `MePage` 可见 `'效率复盘与周报'` 入口。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/service/analytics_service_test.dart; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/analytics_view_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `AnalyticsService` 与 `AnalyticsView` 并挂载双端入口**

云端模式下点击 `'生成阶段总结'` 前须弹窗明确告知发送的汇总指标与事项标题及目标地址，确认后再调用 `AiMarkdownProvider.completeMarkdown`；导出使用 `file_picker` 保存文件（桌面端目录选择/移动端 `saveFile`）；在 `MainPanel._search` 中追加 `'去复盘'` 命令。

- [ ] **Step 4: 运行双包分析与测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/service/analytics_service_test.dart -r compact }; Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/analytics_view_test.dart -r compact }`
Expected: 两边均 `No issues found!` 且测试全通过。
