# 序点 SeqPoint × Remind v2.76 五大功能包融合设计规范

- **日期**：2026-12-26
- **状态**：已批准（Approved · 2026-12-26）
- **适用范围**：`packages/seqpoint_core`、`packages/seqpoint_platform`、`apps/seqpoint_app`（Windows 桌面端 + Android/iOS 移动端）

---

## 1. 背景与设计意图（Intent & Why）

将参考便签工具 `Remind v2.76` 中经过实战验证的五大核心能力——**解析与周期引擎、国内 AI 预设与多图识图拆待办、效率视图/月周日历/阶段复盘与 AI 周报、可编辑提醒策略/多阶段提醒/晚间汇总/Android 强闹钟与国产 ROM 诊断、每日自动滚动快照/无损合并恢复/Android 桌面便签墙小组件**——完整融入 `序点 SeqPoint`。

融合过程坚守 `序点` 既有产品哲学：
1. **先记后整理**：零属性即可保存，无需强迫用户填写标题、日期或标签。
2. **原文不丢**：`Note.rawContent` 永不因 AI 整理、多图识图或周期滚出下一期而静默改写或丢失。
3. **提案确认才写库**：所有 AI 整理与多图识图产出的事项均先进入 `OrganizeConfirmCard`，经用户勾选确认后再事务写入数据库。
4. **零服务端 / 本机优先**：提醒调度、自然语言检索、统计导出、自动快照与合并恢复均完全离线运行；AI 云端调用与同步均需用户显式开启并直连目标服务。

### 视觉语言约束
所有新增与改造界面必须严格延续已落地的 **方案 A（暖纸编辑风 V2）**：
- 色板：暖象牙纸底 `#FAF7F0`、亚麻侧栏 `#F2EDE2`、琥珀金强调 `#F3C64F` / `#D99B1E`、胡桃深墨 `#221E17`（统一复用 `SeqTokens`）。
- 字体：标题 `Fraunces` + `Noto Serif SC` 衬线，正文 `Plus Jakarta Sans` + 系统中文无衬线，时间/计数/表格数字使用 `JetBrains Mono` 等宽表格数字（统一复用 `SeqFonts`）。
- 图标：全部使用矢量 `Icons.*`，**严禁使用 Emoji 充当 UI 图标**。

---

## 2. 目标、非目标与反目标（Goals / Non-Goals / Anti-Goals）

### Goals（目标）
- 完整交付五大功能包，覆盖核心层（`seqpoint_core`）、平台接口层（`seqpoint_platform`）与应用层（`seqpoint_app` 的桌面端与移动端，含 Android 原生强闹钟、ROM 诊断与桌面便签墙小组件）。
- 与既有 SQLite `v1..v13`、`SnapshotService.validate()`、`RestoreSession` 以及现有 E2EE 同步空间 **100% 向后兼容**。
- 保持既有测试套件零回归（`seqpoint_core` 941+ 用例、`seqpoint_app` 540+ 用例），并为所有新增核心能力与关键交互补齐单元测试与组件测试。

### Non-Goals（非目标）
- **本期不修改 E2EE 同步线协议白名单**：不改动 `packages/seqpoint_core/lib/src/sync/operation.dart` 中的 `Operation.syncFields`、`operation_validation.dart` 与 `sync_projector.dart`。`recurrence`、`suspended_until`、`alarm_override` 作为本机增量列存储，暂不跨设备同步，以免未升级配对设备或历史同步片段被校验拒收。
- 不引入云端账号体系、托管后台或第三方推送服务（FCM/APNs/极光等）。
- 不引入臃肿的第三方图表库（复盘趋势图由 Flutter 原生组件按暖纸主题绘制）。

### Anti-Goals（反目标 / 红线）
即使功能可以运行，违反以下任意一条也视为失败：
1. **严禁开启 SQLite WAL 模式**：`RestoreSession._requireQuiescent` 显式拒绝存在 `-wal` / `-shm` 辅助文件的数据库。
2. **严禁触碰或污染用户真实数据目录**：不得修改、覆盖或删除 `%APPDATA%\com.seqpoint\seqpoint_app` 与安装目录 `%LOCALAPPDATA%\Programs\SeqPoint`。
3. **严禁破坏既有核心交互与测试契约**：
   - 保持 Win32 `FLUTTERVIEW` 焦点转发与中文输入法（IME）组词保护；
   - 保持 `StickyWindow` 34px 未聚焦顶部拖拽栏及既有 tooltip（`'关闭窗口'`、`'新建便签'`、`'编辑便签'`、`'更多操作'`、`'取消置顶'` / `'置顶'`）；
   - 保持 `NoteDetailPage` 单一 `PopupMenuButton<String>`（含 `'揭走（办完收起）'` 与 `'删除'`）以及嵌入模式 `'关闭'` 按钮；
   - 保持 `SeqTokens.noteYellow == Color(0xFFF6DC85)`、`SeqTokens.noteInk == Color(0xFF3A3012)` 及 `NoteMarkdownField` 默认 `inkColor`。

---

## 3. 备选架构方案与选型结论（Approaches）

| 方案 | 核心做法 | 权衡与取舍 | 结论 |
| --- | --- | --- | --- |
| **方案一：向后兼容增量架构 + 总规范拆 5 份子计划** | SQLite `v14` 仅在 `items` 追加 3 个可空列，不动 `Operation.syncFields`；设备态偏好存 `SharedPreferences` + 系统安全存储；桌面左栏扩为 6 项，移动端分别挂在「今日」和「我的」；先写总设计文档，再拆 5 份独立可测的实施计划 | 零同步兼容风险、边界一次性锁死、每完成一包即可跑通全量测试；唯一取舍是周期规则、挂起状态与强闹钟覆盖首期仅在本机生效 | **已选定（用户确认）** |
| **方案二：连同 E2EE 同步协议一起升级** | 在 `Operation.syncFields`、`operation_validation.dart` 与 `sync_projector.dart` 引入可选同步字段，跨端同步 `recurrence`、`suspended_until` 等字段 | 多设备体验更完整，但旧版客户端会因未知字段拒收新同步段，强制要求所有配对设备同步升级，且大幅放大同步投影器回归面 | 未选 |
| **方案三：5 个功能包各自独立设计与改表** | 不写总规范，按 5 个子项目逐个脑暴、逐个改表与改导航 | 单次文档更短，但 `items` 表、`ItemEditorPage` 与主导航会被反复返工修改 | 未选 |

---

## 4. 数据模型、SQLite `v14` 迁移与存储边界

### 4.1 SQLite Schema `v14`
在 `packages/seqpoint_core/lib/src/db/migrations.dart` 新增版本 `14`，并将 `latestSchemaVersion` 更新为 `14`：

```sql
ALTER TABLE items ADD COLUMN recurrence TEXT;
ALTER TABLE items ADD COLUMN suspended_until TEXT;
ALTER TABLE items ADD COLUMN alarm_override TEXT CHECK (alarm_override IN ('inherit','on','off'));
CREATE INDEX idx_items_suspended ON items(suspended_until);
```

**向后兼容与同步投影安全性证明**：
- `SyncProjector` 执行 `INSERT INTO items (id, <syncFields>) VALUES (...) ON CONFLICT(id) DO UPDATE SET <syncFields>` 时，仅操作 `Operation.syncFields['item']` 中的既有字段（`note_id`, `line_index`, `title`, `status`, `priority`, `source`, `due_at`, `completed_at`, `created_at`, `updated_at`, `deleted_at`）。
- 远端更新同一 `Item` 时，本机的 `recurrence`、`suspended_until`、`alarm_override` 原样保留；远端新建 `Item` 时，这三列自动取 `NULL`。
- `SnapshotService.validate()` 按 `1..version` 顺序回放 `migrations` 并比对外键与唯一索引，因此 `v1..v13` 历史快照与 `v14` 新快照均可正常通过校验并迁移。
- 既有的 `schemaVersion` 断言测试均引用 `latestSchemaVersion` 常量（如 `test/db/database_test.dart`、`test/backup/snapshot_validation_test.dart`），升级为 `14` 后自动对齐。

### 4.2 `Item` 领域模型扩展
涉及文件：`packages/seqpoint_core/lib/src/model/enums.dart`、`item.dart`、`packages/seqpoint_core/lib/src/repo/mappers.dart`、`item_repository.dart`、`packages/seqpoint_core/lib/src/service/note_service.dart`。

- 新增枚举（导出于 `seqpoint_core.dart`）：
  ```dart
  enum AlarmOverride { inherit, on, off }
  ```
  数据库 `NULL` 或未知值统一映射为 `AlarmOverride.inherit`。
- `Item` 新增字段（均带默认值，保持既有构造与测试兼容）：
  - `final String? recurrence;`（规范化周期编码，见 4.3）
  - `final DateTime? suspendedUntil;`（UTC 时间戳；定义 `static final DateTime indefiniteSuspendUtc = DateTime.utc(9999, 12, 31, 23, 59, 59);` 表示无限期挂起）
  - `final AlarmOverride alarmOverride;`（默认 `AlarmOverride.inherit`）
- `Item.copyWith(...)` 增加对应可选参数及 `clearRecurrence`、`clearSuspendedUntil` 布尔开关。
- 新增/调整计算属性：
  - `bool get isRecurring => recurrence != null && recurrence!.isNotEmpty;`
  - `bool isSuspendedAt(DateTime now) => isOpen && suspendedUntil != null && suspendedUntil!.isAfter(now);`
  - `bool get isIndefinitelySuspended => suspendedUntil != null && suspendedUntil!.year >= 9999;`
  - `bool isOverdue(DateTime now)` 调整为：`isOpen && !isSuspendedAt(now) && dueAt != null && dueAt!.isBefore(now)`（挂起期间不计入逾期）。
- `ItemRepository` 查询边界：
  - `overdue(DateTime now)`、`remindable({DateTime? now, bool withTriggerOnly = false})`、`dueThroughTodayCount(DateTime day)` 默认排除当前处于挂起状态的事项：
    `AND (suspended_until IS NULL OR suspended_until <= ?)`（参数为 `encodeTime(now)` 或 `dueThroughTodayCount` 传入的 `day`）。
  - `dueOn(DateTime day, {DateTime? asOf})` 新增可选参数 `asOf`；`[设计默认决策]` 缺省取 `day` 的当天零点/截止点（`DateTime(day.year, day.month, day.day)` 之前尚未唤醒则视为当日挂起，保证历史日期与未来日历预览语义确定、不随墙钟漂移）。一旦时间到达 `suspended_until`，无需后台定时任务改库，事项自动恢复可见与可提醒。
  - `listItems(...)` 新增可选参数 `bool includeSuspended = true`、`bool suspendedOnly = false`、`DateTime? now`，供 `ItemsView` 的「已挂起」筛选胶囊、自然语言搜索及统计模块使用。
  - **`ItemsView` 既有手写逾期判断同步修正**：`apps/seqpoint_app/lib/desktop/panel/items_view.dart:45` 当前直接写 `due.isBefore(now)` 而未调用 `item.isOverdue(now)`；实施时须改为调用 `item.isOverdue(now)` 并将 `item.isSuspendedAt(now)` 单独归入 `'已挂起'` 分组，避免挂起事项仍落入红色 `'逾期'` 分组。
  - `saveEdits(...)` 与 `NoteService.saveItemEdits(...)` 增加可选参数：`String? recurrence`、`bool updateRecurrence = false`、`DateTime? suspendedUntil`、`bool updateSuspendedUntil = false`、`AlarmOverride? alarmOverride`；`[设计默认决策]` 上述三字段一并纳入现有的跨窗口乐观并发冲突检测（同一字段若已被其他窗口修改则返回 `false`），不传时保持原有字段不变，兼容全部既有调用点。

### 4.3 `recurrence` 周期编码协议
| 编码格式 | 语义 | 边界规则 |
| --- | --- | --- |
| `'daily'` | 每天 / 每日 | 每天同一时刻 |
| `'weekdays'` | 每个工作日 | 仅周一至周五，周五后下一期为下周一 |
| `'interval_days:<N>'` | 每隔 N 天 / 每 N 天 | `N >= 2`；`N == 1` 自动归一为 `'daily'` |
| `'weekly:<d1,d2,...>'` | 每周指定星期 | `1..7`（周一=1，周日=7）升序去重，兼容既有 `'weekly:1'` |
| `'biweekly:<1..7>'` | 每两周 / 隔周的星期几 | 以锚点日向后推进 14 天周期 |
| `'monthly:<1..31>'` | 每月 N 号 | 短月（如 2 月、4/6/9/11 月）自动钳位至当月最后一天 |
| `'monthly_last'` | 每月底 / 每月最后一天 | 按目标月份实际最后一天计算 |
| `'yearly:<M>-<D>'` | 每年 M 月 D 日 | 平年 `2-29` 自动钳位至 `2-28` |

### 4.4 多阶段提醒存储复用（`reminders` 表）
不新增数据库表，直接复用 `reminders` 表的 `mode = 'relative'`、`offset_minutes` 与 `is_strong`：
- 每个提前提醒阶段存储为一条 `Reminder(mode: ReminderMode.relative, offsetMinutes: -leadMinutes, isStrong: ...)`（如 `-1440` 代表提前 1 天，`-120` 代表提前 2 小时，`-30` 代表提前 30 分钟，`0` 代表准时）。
- **向后兼容调度规则**（位于 `apps/seqpoint_app/lib/app/reminder_coordinator.dart` 的 `reminderPlans`）：
  - `[设计默认决策]` 为完全兼容既有行为及 `reminder_coordinator_test.dart:237`（仅插入 `relative(-15m)` 时仍期望同时触发准时提醒 `dueAt`），**「准时」开关通过 `offsetMinutes == 0` 的显式记录表达**：
    - 用户勾选「准时」→ 存在 `Reminder(mode: ReminderMode.relative, offsetMinutes: 0, enabled: true)`；
    - 用户**取消勾选「准时」**且保留其他提前阶段 → 显式写入 `Reminder(mode: ReminderMode.relative, offsetMinutes: 0, enabled: false)` 作为抑制标记，调度器见此标记不再为 `item.dueAt` 自动补发准时提醒；
    - 若不存在 `offsetMinutes == 0, enabled == false` 的记录，则维持现有逻辑，继续在 `item.dueAt` 发出准时提醒（零数据迁移、零旧测试破坏）。

### 4.5 设备本地配置与目录边界（不进同步库）
- **`seqpoint.ai.config`**（`AiSettingsStore`）：兼容既有 `{mode, baseUrl, model}`，扩展：
  - `presetId`: `String`（如 `'zhipu'`、`'deepseek'`、`'custom'`）
  - `protocol`: `'openaiCompatible'` | `'anthropic'`（默认 `'openaiCompatible'`；`[设计默认决策]` 切换至 Anthropic 预设时 `ProviderConfig.id` 设为 `'anthropic'`，其余兼容预设保持 `'openaiCompatible'`）
  - `visionModel`: `String?`（视觉识图模型名；为空时回落至预设默认视觉模型或当前文本模型）
  - API Key 继续通过 `SecureSecretStore` 按归一化 `baseUrl` 隔离存储（`[设计默认决策]` `_keyFor` 在哈希前同步剥离末尾 `/chat/completions` 或 `/messages` 后缀，确保粘贴完整端点地址时密钥存取与请求地址一致），绝不写入 `SharedPreferences`、SQLite 或导出文件。
- **`seqpoint.reminder.policy`**（新建 `ReminderPolicyStore`）：
  - `{workStartMinutes, workEndMinutes, quietStartMinutes, quietEndMinutes, digestEnabled, digestAtMinutes, maxSmartPerItemPerDay, allowP0Breakthrough, strongAlarmForImportant}`
  - 全部读取提供安全默认值（工作 `09:00–19:00`、勿扰 `22:00–08:00`、晚间汇总开启 `20:00`、每日智能上限 `2`、紧急穿透勿扰 `false`、重要事项默认强闹钟 `true`）。
- **快照目录物理隔离**：
  - 自动每日滚动备份：`<appSupportDir>/auto-backups/`（固定保留最近 7 份每日文件）
  - 手动永久快照：`<appSupportDir>/snapshots/`（不覆盖、不自动轮转）

---

## 5. 五大子系统详细规范

### 5.1 子系统 1：解析与周期增强包（对应 Plan 1）

#### 1) `TimeParser` 增强（`packages/seqpoint_core/lib/src/ai/rules/time_parser.dart`）
保留现有 `ParsedTime` 与高置信度原则，新增以下解析分支：
- **相对时长与复合时长**：`半小时后`（+30m）、`N分钟后` / `N分后` / `+Nm`、`N小时后` / `N个小时后` / `+Nh`、`N个半小时后`（`N*60+30`m）、`X小时Y分(钟)后`、`X天Y小时后`、`+Nd`。含分钟或小时偏移时 `hasExplicitClock = true`。
- **局部中文数字转写**：仅在时间词片段内部识别 `零一二两三四五六七八九十`、`十五`、`二十`、`三十`、`四十五`、`一刻`（15 分）、`三刻`（45 分）。**严禁全局替换正文数字**（如 `"买两箱牛奶"` 必须原样保留）。
- **扩展日期格式**：单月内 `N号/N日`（`N` 必须为 `1..31` 的合法日期；当月尚未过去取当月，已过顺延下月；**`0号` 等非法值直接忽略不阻塞同句其他时刻匹配**，兼容 `time_parser_regression_test.dart:125` 的 `'8:59 0号会议室'`）、`月底/月末`（当月最后一天；若今天已是月底且目标时刻已过，顺延下月月底）、`YYYY-MM-DD` / `YYYY/MM/DD` 及合法 `MM-DD`。
- **时间段表达式**：`9:00-11:00`、`10-12点`、`下午2点到4点`、`14:00~16:00`。取**起始时刻**作为 `dateTime`，`matchedText` 覆盖整个区间字符串（防止剥离后残留 `-12点`）。
- **周期扩展与时刻合并**：新增 `每个工作日/工作日`、`每两周/隔周(周X)`、`每月底/每月最后一天`、`每隔N天/每N天`、`每年(M月D日)`；且当周期表达后紧跟具体时刻（如 `每天早上8点`、`每周五下午5点半`）时，将时刻合并到首次 `dateTime` 与 `matchedText`，不再一律固定为 `09:00`。

#### 2) `SyntaxParser` 增强与标题残词清理（`packages/seqpoint_core/lib/src/ai/rules/syntax_parser.dart`）
- `ParsedSyntax` 新增带默认值的字段：
  - `final List<int> stageOffsetsMinutes;`（默认 `const []`；识别 `@0`、`@10m`、`@15m`、`@30m`、`@1h`、`@2h`、`@1d`，转换为 `0` 或负数分钟偏移并去重）
  - `final AlarmOverride alarmOverride;`（默认 `AlarmOverride.inherit`；识别 `!alarm` / `!闹钟` / 句尾口语 `要加闹钟|设个闹钟` → `on`；`!noalarm` / `!静音` / `不要闹钟|不用闹钟` → `off`）
- 优先级别名：在 `!P0..3` 之外，支持 `!紧急` / 独立边界 `(?<=^|\s)!!!(?=\s|$)` → `'p0'`，`!重要` / 独立边界 `(?<=^|\s)!!(?=\s|$)` → `'p1'`（避免误伤 `"快点!!"` 句尾感叹号）。
- 新增纯函数 `String polishTaskTitle(String cleanTitle, {String? matchedTimeText})`：
  - 移除 `matchedTimeText` 后，剥离首部口语引导词（`请提醒我`、`提醒我`、`记得`、`别忘了`）以及紧邻已移除时间词的残留连接词（`前`、`之前`、`截止`、`的时候`、`时`）。
  - **CJK 长度保护**：若剥离残词后的有效字符（汉字、字母或数字）少于 2 个，回退至剥离残词前的文本，防止短标题被掏空。

#### 3) `RecurrenceCalculator` 与完成时自动滚出下一期
- 新建 `packages/seqpoint_core/lib/src/reminder/recurrence_calculator.dart`：
  - `static DateTime? nextOccurrence(String recurrence, DateTime anchorLocal, {DateTime? afterLocal})`：严格返回晚于 `afterLocal ?? anchorLocal` 的下一次本地发生时刻，保留 `anchorLocal` 的时分秒；遇到无效编码返回 `null`。
  - `static String describe(String recurrence)`：返回简体中文展示文案（如 `每天`、`每个工作日`、`每周一、周三`、`每两周五`、`每月 15 号`、`每月底`、`每 3 天`、`每年 6 月 1 日`）。
- 放开 `OrganizeService`、`ProposedItem`、`OrganizeApplier` 与 `QuickComposer.previewComposerLines` 对 `recurrence != null` 的过滤：
  - `ProposedItem` 新增 `stageOffsetsMinutes`、`alarmOverride`（`recurrence` 字段已存在）。
  - `OrganizeApplier.apply` 写入 `Item.recurrence`、`Item.alarmOverride`，并按 `stageOffsetsMinutes` 写入未来的 `ReminderMode.relative` 阶段记录。
  - `QuickComposer` 预览行对周期事项展示 `SeqBadge(RecurrenceCalculator.describe(line.recurrence!))`。
  - **既有测试影响说明**：`packages/seqpoint_core/test/ai/organize_service_test.dart:92-103` 中断言 `'每天备份'` 被过滤及 `'- [ ] 明天交报表'` 原样保留时间词的旧断言，须在 Plan 1 中随新需求一并更新（`[已确认]` `polishTaskTitle` 同时接入 `OrganizeService` 本地规则与 `QuickComposer` 预览，并在 Plan 1 同步更新 `organize_service_test.dart:92-103`）。另注意 `apps/seqpoint_app/test/organize_confirm_card_test.dart:13, 24` 断言界面不渲染占位字符串 `'未开放'`，后续若在 `OrganizeConfirmCard` 展示周期徽标，仅渲染合法 `RecurrenceCalculator.describe` 返回值。
- `NoteService.toggleItem(String itemId)` 周期滚出逻辑：
  - 仅在 `todo -> done` 且 `item.isRecurring` 时触发。
  - 原事项正常置为 `done`（记录 `completedAt: now`，绑定 `[ ]` 行则同步变为 `[x]`，保留在「今日已完成」与复盘统计中）。
  - `[设计默认决策]` 撤销完成（`done -> todo`）时**不自动删除已生成的下一期事项**，避免误删用户可能已修改时间或挂过提醒的新实例；界面在首次完成生成下一期时弹出轻提示 `'已生成下期事项：M/D'`。
  - 计算 `nextDue = RecurrenceCalculator.nextOccurrence(item.recurrence!, (item.dueAt ?? now).toLocal(), afterLocal: now.toLocal())`。
  - **防重幂等保护**：同一事务内检查若尚不存在 `status = 'todo'` 且 `deleted_at IS NULL` 且 `title == item.title` 且 `recurrence == item.recurrence` 且 `dueAt` 与 `nextDue` 相同的事项，则创建下一期 `Item`：
    - `noteId: item.noteId`、`lineIndex: null`（不篡改便签原文 `rawContent`）、`priority: item.priority`、`recurrence: item.recurrence`、`alarmOverride: item.alarmOverride`、`dueAt: nextDue`、`source: item.source`。
    - 复制原事项的标签关联（`item_tags`）及 `ReminderMode.relative` 阶段提醒模板（重置 `lastFiredAt`、`snoozeCount`、`feedback`）。

---

### 5.2 子系统 2：AI 增强与多图识图包（对应 Plan 2）

#### 1) 内置服务商预设（`packages/seqpoint_core/lib/src/ai/ai_presets.dart`）
定义 `enum AiProtocol { openaiCompatible, anthropic }`、`class AiProviderPreset` 及常量列表 `aiProviderPresets`（共 11 项）：
1. 智谱 GLM（默认推荐 `glm-4-flash` / 视觉 `glm-4v-flash`，标注长期免费额度）
2. 硅基流动 SiliconFlow
3. DeepSeek
4. 通义千问（视觉 `qwen-vl-max` / `qwen-vl-plus`）
5. 豆包火山方舟（视觉模型提示填 Endpoint 或 `doubao-vision-pro-32k`）
6. 腾讯混元（标注 `hunyuan-lite` 免费）
7. 月之暗面 Kimi
8. OpenRouter
9. Anthropic Claude（`protocol: AiProtocol.anthropic`，接口 `/v1/messages`，请求头 `x-api-key` + `anthropic-version: 2023-06-01`）
10. OpenAI
11. 自定义兼容接口

#### 2) 容错 JSON 解析、推理重试与多模态接口
在 `packages/seqpoint_core/lib/src/ai/openai_compatible_provider.dart`（及辅助文件 `ai_json_repair.dart`）：
- **URL 归一化**：若用户填入了完整路径（以 `/chat/completions` 或 `/messages` 结尾），自动剥离后缀再按协议拼接端点。
- **`extractModelJsonMap(String raw)`**：
  1. 剔除 `<think>...</think>` 思维链段落；
  2. 优先提取 ` ```json ... ``` ` 或 ` ``` ... ``` ` 代码块内容，否则定位最外层 `{...}`；
  3. 标准 `jsonDecode` 失败时，修复末尾多余逗号（`,}` / `,]`）及键名/字符串边界误用的全角中文引号 `“”`，再解析一次。
- **兼容性自动降级与推理截断重试**：
  - `[设计默认决策]` 为兼容 `packages/seqpoint_core/test/ai/openai_compatible_provider_test.dart` 现有零重试与 `256 KB` 安全契约，`OpenAiCompatibleProvider` 构造新增可选参数 `bool enableCompatRetry = false`（在 `OrganizeButton`、`AiSettingsPage` 等真实调用入口传 `true`）：
    - 默认 `complete()` 仍维持既有 `256 KB` 上限与零重试安全契约；
    - 开启 `enableCompatRetry`（以及 `completeVision` / `completeMarkdown`）时，若 OpenAI 兼容端点因不支持 `response_format: {'type': 'json_object'}` 返回 HTTP `400`，自动去掉 `response_format` 重试一次；当 `finish_reason == 'length'` 或 `content` 为空但存在 `reasoning_content` 时，自动携带 `max_tokens: 4096` 重试一次。
- **响应体与图片大小限制**：
  - 普通 JSON 文本调用 `complete()` 维持 `256 KB` 上限；`completeVision` 与 `completeMarkdown` 响应上限设为 `512 KB`（防止长识图转录与周报被截断）。
  - `AiImageInput({required Uint8List bytes, required String mimeType})`：单次最多 `4` 张图片，单张上限 `4 MB`，仅允许 `image/png`、`image/jpeg`、`image/webp`。
- **接口扩展（零破坏性变更）**：
  - `[设计默认决策]` **不向 `abstract interface class AiProvider` 直接添加抽象方法**（避免破坏仓库内两处既有测试桩 `organize_service_test.dart:162` 与 `organize_button_test.dart:258`），而是拆分三个独立可选接口并由 `OpenAiCompatibleProvider` 与 `AnthropicProvider` 实现：
    - `abstract interface class AiLatencyProbe`：`pingWithLatency({required String apiKey, ProviderConfig config}) -> Future<Result<Duration>>`
    - `abstract interface class AiVisionProvider`：`completeVision({required String prompt, required List<AiImageInput> images, required String schemaHint, required String apiKey, ProviderConfig config}) -> Future<Result<Map<String, Object?>>>`
    - `abstract interface class AiMarkdownProvider`：`completeMarkdown({required String systemPrompt, required String userPrompt, required String apiKey, ProviderConfig config}) -> Future<Result<String>>`
- **Anthropic 协议实现**：在同一 provider 工厂中按 `preset/protocol` 路由至 `AnthropicProvider`（`packages/seqpoint_core/lib/src/ai/anthropic_provider.dart`），统一遵循 `AiProvider` 及上述三个可选接口。

#### 3) 防幻觉校验与本地相对时间锚定（`OrganizeService`）
- **`isTrustedTag`**：模型返回的 `projectTagName` 仅在以下任一条件成立时保留：
  1. 已存在于 `knownProjectTags`；
  2. 字面出现在便签原文 `rawContent` 中；
  3. 同一份提案中被 `>= 2` 条有效事项共同引用。
  `typeTagName` 仍严格限定在 `builtinTypeTags`。
- **本地相对时间锚定**：云端整理逐行处理时，若原始行文本命中显式相对时长（`X分钟后` / `X小时后` / `半小时后` / `+Nm` / `+Nh`），强制采用本地 `TimeParser` 基于 `_clock.now()` 算出的 `dueAt` 覆盖模型返回的 `dueAt`，避免大模型时钟计算误差。
- **多图识图方法**：`OrganizeService.organizeImages(List<AiImageInput> images, {String hintText = '', List<String> knownProjectTags = const [], String? apiKey})` 返回 `Result<ImageOrganizeResult>`（含 `suggestedTitle`、`transcription`、`proposal`）。

#### 4) UI 交互
- **`AiSettingsPage`**：保留既有 `ValueKey('ai-base-url')`、`ValueKey('ai-model')`、`ValueKey('ai-key')` 及未测速保存提示文案 `'配置已保存（未测试连接）'`（兼容 `ai_settings_page_test.dart`）；新增服务商预设选择器（含免费提示与一键复制控制台链接）、推荐模型快捷胶囊、视觉模型输入框、以及 **「测试连接」** 按钮（显示 `连接成功 · XXX ms` 或清晰失败原因）。
- **识图记一笔入口**：在桌面 `QuickComposer` 底栏、`NoteEditor` 工具栏、移动 `QuickCapturePage` 顶栏添加矢量图标按钮 `Icons.document_scanner_outlined`（tooltip `'识图记一笔'`）。
  - `[设计默认决策]` 严格遵守 `OrganizeApplier` 要求提案绑定已保存便签的事务契约：
    - 从 **`QuickComposer`** 触发：选 1~4 张图（可选补充说明）→ 隐私确认弹窗 → 识别后将 `transcription` 完整保存为新便签 → 立即弹出 `OrganizeConfirmCard` 供用户勾选确认提取的事项；
    - 从 **`NoteEditor` / `QuickCapturePage`** 触发（可能含未保存草稿）：识别后仅将 `transcription` 追加进当前草稿编辑框，不静默自动保存或弹提案覆盖草稿；用户保存后点「整理」即可按常规流程提取事项。

---

### 5.3 子系统 3：效率视图与复盘包（对应 Plan 3）

#### 1) 自然语言组合检索（`packages/seqpoint_core/lib/src/search/smart_query.dart`）
- `SmartQueryParser.parse(String raw, DateTime now) -> ParsedQuery`：
  - `timeRange`: `({DateTime start, DateTime end, String label})?`（支持 `今天/明天/后天/昨天/本周/下周/上周/本月/上月/周末/逾期/近N天/未来N天`）
  - `priority`: `Priority?`（支持 `紧急/p0`、`重要/高优/高优先级/p1`、`p2/p3/p4`）
  - `tags`: `List<String>`（`#标签`）
  - `status`: `ItemStatus?`、`suspendedOnly`: `bool`、`recurringOnly`: `bool`、`overdueOnly`: `bool`
  - `keywords`: `List<String>`（剩余关键词，AND 匹配）
- 接入 `ItemsView` 筛选输入框（当解析出任意结构化条件时，在输入框下方展示可清除的暖纸解析提示胶囊，同时新增 `'已挂起'` 筛选胶囊）。
- `[设计默认决策]` **`CommandPalette`（`Ctrl+K`）交互形态**：保持既有 `SearchService.query` 文本检索不变；当 `SmartQueryParser` 在输入串中识别出任意结构化筛选条件时，在结果列表顶部额外呈现一条命令入口 `'在「事项」中按条件筛选：<解析摘要>'`，点击/回车即跳转 `ItemsView` 并自动回填该查询条件。

#### 2) 事项挂起 / 搁置（Suspend）
- `NoteService.suspendItem(String itemId, {required DateTime untilUtc})` 与 `NoteService.resumeItem(String itemId)`。
- `ItemEditorPage` 增加「挂起 / 搁置」区块：快捷按钮 `明天 09:00`、`下周一 09:00`、`自定义唤醒日期`、`无限期挂起`；已挂起状态显示唤醒时间及「立即恢复」按钮。
  - **既有 UI 测试定位约束**：`apps/seqpoint_app/test/item_edit_test.dart` 硬依赖 `ItemEditorPage` 中仅有 **1 个** `SwitchListTile`（「重要」开关）和 **1 个** `TextFormField`（标题输入框）。因此 Plan 3/4 在 `ItemEditorPage` 中新增的挂起、多阶段提醒与强闹钟三态控件，统一采用 `Wrap` / `ChoiceChip` / `FilterChip` / `SegmentedButton` / `ListTile` 实现，**严禁新增额外的 `SwitchListTile` 或 `TextFormField`**。
- `ItemTile` 对当前处于挂起状态的事项显示克制的暖灰 `已挂起` 徽标（不显示红色逾期样式）。

#### 3) 日程冲突预警（`packages/seqpoint_core/lib/src/reminder/schedule_conflict.dart`）
- `detectScheduleConflicts(List<Item> items, DateTime now, {Duration window = const Duration(hours: 2)}) -> List<ScheduleConflict>`：
  - 筛选未完成、未挂起、`dueAt != null` 且 `isImportant`（`P0`/`P1`）的事项；
  - 按本地自然日分组并按 `dueAt` 排序，将相邻间隔 `<= 120 分钟` 的事项聚类为冲突簇（簇大小 `>= 2`）。
- 在桌面 `TodayView` 的「今天的序列」上方与移动 `TodayPage` 的「接下来」上方，若当天存在冲突簇则展示暖琥珀编辑风提示卡（图标 `Icons.warning_amber_rounded`，列出时段与冲突事项，点击可直接编辑对应事项）。

#### 4) 月/周联动日历视图（`apps/seqpoint_app/lib/desktop/panel/calendar_view.dart`）
- **导航挂载**：
  - 桌面端：`PanelSection` 新增 `calendar`，`SideNav` 在 `事项` 与 `已关闭` 之间新增 `(PanelSection.calendar, Icons.calendar_month_outlined, '日历', 0)`；`CommandPalette` 新增 `'去日历'` 命令。
  - 移动端：`TodayPage` 顶部搜索图标左侧新增 `IconButton(icon: Icon(Icons.calendar_month_outlined), tooltip: '日历')` 推入全屏日历页。
- **界面交互**：
  - 顶部栏：`上月` / `今天` / `下月` + **「收起月历 / 展开月历」** 切换按钮。
  - 可折叠月历网格（周一为首列；日期用 `JetBrains Mono`；格内最多 3 个色点区分重要未完成、普通未完成、已完成；选中日琥珀金高亮）。
  - 下方联动 7 日周日程：宽屏（`>= 1040px`）渲染 7 列周看板，窄屏与移动端渲染按天分组列表；支持勾选完成、点击编辑以及点击某日 `+` 快速创建该日到期事项。

#### 5) 阶段复盘与 AI 周报（`packages/seqpoint_core/lib/src/service/analytics_service.dart` + `apps/seqpoint_app/lib/desktop/panel/analytics_view.dart`）
- **导航挂载**：
  - 桌面端：`PanelSection` 新增 `analytics`，`SideNav` 在 `日历` 与 `已关闭` 之间新增 `(PanelSection.analytics, Icons.insights_outlined, '复盘', 0)`；`CommandPalette` 新增 `'去复盘'` 命令。
  - 移动端：`MePage` 在「整理过的」分组新增 `效率复盘与周报`。
- **统计口径**：
  - 预设区间：`本周 / 本月 / 本季度 / 本年度 / 上月 / 全部 / 自定义区间`。
  - 指标：区间总事项（在区间内创建、到期或完成）、已完成、待办、已挂起、当前逾期、完成率、按时完成率（`dueAt != null && completedAt != null && !completedAt.isAfter(dueAt)`）、平均处理耗时（小时，基于有 `completedAt` 的事项）、优先级分布、`#标签` 完成排行、趋势柱状分桶（按天或按周）。
- **导出与报告**：
  - `exportCsv(AnalyticsSummary)`：以 UTF-8 BOM `\uFEFF` 开头并对逗号/引号/换行标准转义，兼容 Excel 直接打开中文不乱码。
  - `exportMarkdown(AnalyticsSummary)`：输出指标表、标签排行与事项明细。
  - **一键生成阶段总结 / 周报**：
    - 云端模式（`AiMode.cloud`）：弹窗告知即将发送本阶段汇总指标与事项标题至所配地址，用户确认后调用 `completeMarkdown` 生成「阶段概览 / 重点成果 / 延期与瓶颈 / 下阶段建议」Markdown 报告。
    - 本地模式：直接基于 `AnalyticsSummary` 生成结构化 Markdown 模板（零网络）。
    - 结果页支持 **「复制 Markdown」** 与 **「存为便签」**。

---

### 5.4 子系统 4：提醒与强闹钟完整包（对应 Plan 4）

#### 1) 可编辑提醒策略（`ReminderPolicy` + `ReminderPolicyStore` + `ReminderSettingsPage`）
- `packages/seqpoint_core/lib/src/reminder/reminder_policy.dart` 扩展：
  - `final bool digestEnabled;`（默认 `true`）
  - `final bool strongAlarmForImportant;`（默认 `true`）
  - `DateTime shiftPastQuiet(DateTime t)`：若 `isQuiet(t)` 为真，返回本次勿扰区间结束的本地时刻 `quietEnd`（正确处理跨午夜如 `22:00–08:00`）。
- `ReminderSettingsPage` 全部可编辑并即时保存至 `ReminderPolicyStore`：
  - 工作时段起止时间、勿扰时段起止时间、晚间汇总开关与时间、智能提醒每日上限（`1..5`）、紧急事项（P0）穿透勿扰开关、重要事项默认强闹钟开关。
  - 新增 **「测试提醒（5 秒后试响）」** 按钮：调用 `ReminderCoordinator.scheduleTestReminder()`，5 秒后发出一条真实本地通知/闹钟（标题 `'序点测试提醒'`）。
- `TodayView` 与 `TodayPage` 底部晚间汇总提示卡动态读取 `ReminderPolicyStore` 展示实际开关状态与时刻。

#### 2) `ReminderCoordinator` 接入策略与晚间汇总
- 加载 `ReminderPolicy`（`[设计默认决策]` **无 `policyLoader` 注入时的默认构造保持 `digestEnabled = false`**，仅 `SeqApp` 显式注入 `ReminderPolicyStore` 后按用户偏好默认开启 `true`，从而使 `reminder_coordinator_test` / `reminder_snooze_test` / `reminder_settings_test` / `reminder_app_test` 等既有容量与标题断言零回归）：
  - 若事项当前处于挂起状态（`isSuspendedAt(now)`），不调度其提醒。
  - 对非强提醒（`!isStrong`），若触发时刻落在勿扰时段且不满足 `item.priority == Priority.p0 && policy.allowP0Breakthrough`，则通过 `policy.shiftPastQuiet(fireAt)` 顺延至勿扰结束。
  - **晚间汇总**：当 `policy.digestEnabled == true` 且存在未完成未挂起事项时，按本地自然日生成 `plan_key = 'digest|YYYY-MM-DD'`（`itemId = '@today'`）；若今日 `digestAt` 已过则排定次日。标题 `'今天还有 N 件事没完成'`，正文列出前 3 项标题。
  - **`[设计默认决策]` 漏期补报与容量优先级**：`_prepareCatchUp` 显式跳过 `digest|` 前缀计划（错过的昨日晚间汇总不作为漏期事项补报）；在存在 `capacity`（如 iOS 64 条上限）时，业务事项提醒优先占用额度，`digest` 排在远期业务提醒之后（有空余槽位才排入）。

#### 3) `ItemEditorPage` 多阶段提醒与强闹钟三态
当事项设置了截止日期 `_due != null` 时展示：
- 提醒阶段多选胶囊：`准时`（`0`）、`提前 10 分钟`（`-10`）、`提前 30 分钟`（`-30`）、`提前 1 小时`（`-60`）、`提前 2 小时`（`-120`）、`提前 1 天`（`-1440`），外加快捷按钮 `按重要度推荐`（重要事项预设 `[-1440, -120, -30, 0]`，普通事项预设 `[-30, 0]`）。
- **防过期乱响规则**：保存时若 `dueAt > now`，自动过滤掉 `dueAt + offset <= now` 的已过去阶段，仅持久化仍在未来的阶段记录。
- 强闹钟三态选择：`跟随默认`（`inherit`）、`强闹钟（锁屏响铃）`（`on`）、`仅普通通知`（`off`）。

#### 4) Android 原生锁屏强闹钟与国产 ROM 诊断（`MethodChannel('seqpoint/android_alarm')`）
仅在 Android 端注册并生效；桌面与 iOS 端自动降级为标准系统通知且不显示 Android 专属诊断卡。
- 新增 Kotlin 文件（位于 `apps/seqpoint_app/android/app/src/main/kotlin/com/seqpoint/seqpoint_app/`）：
  - `[设计默认决策]` **防双响调度边界**：`ReminderCoordinator` 对被判定为「强闹钟」的计划仅经由 `MethodChannel('seqpoint/android_alarm')` 交给 `AlarmScheduler.kt` 调度，**跳过** `flutter_local_notifications` 的同一 `notificationId` 排期，彻底杜绝同一提醒双响；取消/改期时同步向两边发出幂等取消。
  - `AlarmScheduler.kt`：对强闹钟（`alarmOverride == on` 或 `alarmOverride == inherit && isImportant && policy.strongAlarmForImportant`）调用 `AlarmManager.setAlarmClock(...)` 调度（状态栏显示系统闹钟图标，不被 Doze 延迟）；同时将已排定闹钟元数据持久化至 Android `SharedPreferences`，供 `AlarmBootReceiver.kt` 在 `BOOT_COMPLETED` / `MY_PACKAGE_REPLACED` 后自动重排，防止手机重启丢失强闹钟。
  - `AlarmReceiver.kt` + `AlarmRingingActivity.kt`：到点唤醒并拉起锁屏全屏响铃页（`setShowWhenLocked(true)` + `setTurnScreenOn(true)`，暖纸高对比配色、`AudioAttributes.USAGE_ALARM` 闹钟声道与震动），提供三个大按钮：**「我已处理」**（`[设计默认决策]` 拉起 `MainActivity` 并传递 `itemId` extra 交由 Dart 端处理，严禁 Kotlin 直接改写 SQLite 绕过 `SyncOutbox` 与事务锁）、**「10 分钟后再响」**（原生重新排定 10 分钟后闹钟）、**「关闭闹钟」**。
  - `RomDiagnostics.kt`：识别设备厂商（小米 MIUI/HyperOS、华为 HarmonyOS、荣耀 MagicOS、OPPO ColorOS、vivo OriginOS、三星 OneUI、其他），检测并上报 `{manufacturer, brand, romLabel, canExactAlarm, canFullScreenIntent, ignoringBatteryOptimizations}`，提供一键跳转对应系统权限/电池优化/自启动设置页面的 Intent。
- `AndroidManifest.xml` 补齐 `USE_FULL_SCREEN_INTENT`、`WAKE_LOCK` 权限，声明 `AlarmReceiver`、`AlarmBootReceiver`（均为 `exported="false"`）与 `AlarmRingingActivity`（`showWhenLocked="true"`, `turnScreenOn="true"`, `launchMode="singleTop"`）。
- `ReminderSettingsPage` 在 Android 端渲染 **「系统闹钟与后台保活诊断卡」**，实时显示三项权限状态并提供一键跳转修复按钮与厂商简明开启步骤。

---

### 5.5 子系统 5：每日自动滚动备份、无损合并恢复与 Android 桌面便签墙小组件包（对应 Plan 5）

#### 1) 每日首次启动自动滚动快照
- 在 `SeqApp` 主窗口（`widget._stickyNoteId == null` 且数据库为磁盘路径）完成首帧渲染后，启动可取消的 2 秒 `Timer` 异步检查 `<appSupportDir>/auto-backups/` 下是否已存在当日 `seqpoint-YYYY-MM-DD.snapshot.db`。
- `[设计默认决策]` 必须在 `dispose()`、`_restoring` 及 `_quitting` 期间取消/守护该 `Timer` 与异步写入，防止测试环境关闭临时目录或替换数据库时产生竞态。
- 若不存在，调用 `SnapshotService(db).createDaily(autoDir, keep: 7)` 生成当日快照并自动轮转仅保留最近 7 份每日文件；失败仅记录错误日志不阻塞应用启动。

#### 2) 无损合并恢复（`packages/seqpoint_core/lib/src/backup/snapshot_merge_service.dart`）
`SnapshotMergeService(SeqDatabase targetDb, {Clock clock = const SystemClock()})`：
- 方法：`Future<SnapshotMergeResult> mergeFrom(File snapshot)`。
- 流程：
  1. 执行 `SnapshotService.validate(snapshot)` 校验；将快照复制到临时目录并用 `SeqDatabase.open(tempPath)..migrate()` 升级至 `latestSchemaVersion`（保证 `v1..v13` 旧快照也可无损合并进 `v14` 库）；只读读取其中的 `tags`、`notes`、`items`、`item_tags`、`reminders`，完成后清理临时目录。
  2. 在 `targetDb` 的单个事务内通过仓储层执行增量合并：
     - **标签**：在事务内全量读取本地 `tags` 建立内存映射（不直接依赖仅按 `(name, kind)` 查询的 `TagRepository.byName`），依次按 `builtin` 内置类型键 / `(kind, logical_name ?? name)` 对齐；不存在则创建，构建 `sourceTagId -> targetTagId` 映射。
     - **便签**：本地不存在 `note.id` → 插入；本地存在但 `deleted_at != null` 且快照未删除 → 清除 `deleted_at` 恢复；本地存在且未删除 → **保留本地版本不覆盖**。
     - **事项**：仅合并未删除且其 `note_id` 为空或已在目标库存在的事项。本地不存在 `item.id` → 插入（含 `recurrence` / `suspendedUntil` / `alarmOverride`；`[设计默认决策]` 若所属 `note` 在本地已存在且保留了本地正文，为防止行号错位绑定，强制将合并插入的缺失事项 `lineIndex` 置空为 `null`）并映射写入其 `item_tags` 与 `reminders`；本地存在但 `deleted_at != null` 且快照未删除 → 恢复；本地存在且未删除 → **保留本地版本不覆盖**。
     - **同步传播说明**：`notes`、`items`（不含 `v14` 三列）、`tags`、`item_tags` 会走正常 `SyncOutbox` 捕获并同步至已配对设备；**`reminders` 表与 `v14` 本机扩展列（`recurrence`、`suspended_until`、`alarm_override`）不在 `SyncOutbox` 范围内，合并后仅在本机生效**。
  3. 返回 `SnapshotMergeResult({required int tagsAdded, required int notesAdded, required int notesRestored, required int itemsAdded, required int itemsRestored})`。
- **`BackupSettingsPage` 升级**：
  - 分组 1：**「每日自动备份（保留最近 7 天）」**，展示 `auto-backups/` 快照列表，每项提供 **「合并恢复」** 与 **「替换恢复」**。
  - 分组 2：**「手动本机快照」**，保留「立即备份」与「从外部快照文件恢复」。
  - 统一恢复确认弹窗提供清晰双选：**「合并恢复（推荐：只找回缺失内容，不覆盖本地新数据，不断开同步；找回的便签与事项会同步至已配对设备，提醒与本机周期/挂起设置仅保留在本机）」** 与 **「确认恢复」**（`[设计默认决策]` 保留按钮文案 `'确认恢复'` 作为替换恢复主确认动作，副说明标明完整回滚、自动保留保护副本并断开同步，直接兼容 `apps/seqpoint_app/test/restore_app_test.dart:334`）。

#### 3) Android 桌面便签墙小组件
- Dart 侧：`[设计默认决策]` **直接就地升级既有 `MobileWidgetService`**（`apps/seqpoint_app/lib/platform/mobile_capture.dart:10`，已在 `platform_registry.dart:78` 注册），不新建重复 `WidgetService` 实现。在 `home_widget: ^0.9.4` 上扩展 `syncBoardWidget(SeqDatabase db)`，写入 JSON 负载：`{todayRemaining, overdueCount, updatedAt, items: [...前5条未挂起待办（含标题、时间、优先级）], pinnedNotes: [...前2张置顶或活跃便签标题摘要]}`，调用 `HomeWidget.updateWidget(androidName: 'BoardWidgetProvider')`。
  - 在 Android 端启动完成后、数据变更后以及 `AppLifecycleState.paused/hidden` 时节流刷新。
- Android 原生侧：
  - 新增 `BoardWidgetProvider.kt`（继承 `AppWidgetProvider`，读取 `HomeWidgetPlugin.getData(context)` 渲染暖象牙纸 `RemoteViews`；点击标题/列表打开应用主界面，点击右上角 `+ 记一笔` 深链 URI `seqpoint://open/capture` 跳转 `QuickCapturePage`）。
  - 新增 `res/xml/board_widget_info.xml`（默认 `4x2`、支持水平/垂直缩放、`updatePeriodMillis="1800000"`）、`res/layout/widget_board.xml` 及暖纸圆角背景 drawable（`#FAF7F0` 背景、`#E6DEC8` 细边框、`#F3C64F` 琥珀金徽标）。
  - 在 `AndroidManifest.xml` 注册 `BoardWidgetProvider` receiver 及 `seqpoint://open/capture` intent-filter；并在 `apps/seqpoint_app/lib/app/seq_app.dart` 的 `_hostedRoute` 接线 `seqpoint://open/capture`（`[设计默认决策]` 若当前已存在未保存编辑页或弹窗，仅提示用户先保存关闭，不强行覆盖压栈）。

---

## 6. 留给实施计划（`writing-plans`）与构建者的边界

### 6.1 5 份独立可交付实施计划的拆分顺序
1. **Plan 1**：SQLite `v14` 迁移 + `Item` 模型扩展 + `TimeParser`/`SyntaxParser`/`polishTaskTitle` + `RecurrenceCalculator` + `NoteService.toggleItem` 自动滚出下一期 + `QuickComposer` 周期预览。
2. **Plan 2**：`ai_presets`（11 服务商）+ `ai_json_repair` + `OpenAiCompatibleProvider`（重试/测速/视觉/Markdown）+ `AnthropicProvider` + `OrganizeService` 防幻觉与相对时间锚定 + `AiSettingsPage` + 多图识图拆待办入口。
3. **Plan 3**：`SmartQueryParser` + 挂起/恢复（`ItemEditorPage`/`ItemsView`/`ItemTile`）+ `ScheduleConflictDetector` 横幅 + `CalendarView`（月/周联动）+ `AnalyticsService`/`AnalyticsView`（CSV/MD 导出与 AI 周报）。
4. **Plan 4**：`ReminderPolicyStore` + 可编辑 `ReminderSettingsPage` + 5 秒试响 + `ReminderCoordinator`（勿扰顺延与晚间汇总）+ `ItemEditorPage` 多阶段提醒与强闹钟三态 + Android 原生锁屏强闹钟与国产 ROM 诊断卡。
5. **Plan 5**：每日首次启动自动滚动快照（`auto-backups/` 留 7 份）+ `SnapshotMergeService` + `BackupSettingsPage` 合并/替换双选 + Android `BoardWidgetProvider` 桌面便签墙小组件 + Windows Release 全量重编译、集成截图视觉验收与重启交付。

### 6.2 默认验证基线
- `packages/seqpoint_core`：`dart analyze`（0 error / 0 warning）+ `dart test -r compact`（全部既有 + 新增用例通过）。
- `apps/seqpoint_app`：`flutter analyze --no-fatal-infos`（0 error / 0 warning）+ `flutter test -r compact`（全部既有 + 新增用例通过）。
- Windows 端：运行 `integration_test/ui_screenshots_test.dart -d windows` 与 `integration_test/windows_note_editor_test.dart -d windows` 并目检新界面渲染截图；停止旧进程后执行 `flutter build windows --release` 并验证重新启动后 `FLUTTERVIEW` 焦点正常。
- Android 端：若本机环境具备 Android SDK/Gradle，验证 Kotlin 编译与 `flutter build apk --debug`；否则明确向用户报告 Android 原生代码已完成但未在本机打包验证。
