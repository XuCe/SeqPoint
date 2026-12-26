# AI 预设与多图识图包（Plan 2）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 内置 11 个国内/常用 AI 服务商预设与连接测速，补齐容错 JSON/思维链清理/降级重试与 Anthropic 协议支持，为 `OrganizeService` 接入防幻觉标签过滤、相对时间本地锚定及多图识图拆待办 UI。

**Architecture:** 为保持既有 `AiProvider` 测试桩零破坏，测速、多图视觉与 Markdown 生成拆分为三个独立可选接口；`OpenAiCompatibleProvider` 默认保持 `256 KB` 上限与零重试契约，通过 `enableCompatRetry: true` 在生产调用入口开启降级与推理截断重试；视觉识图在 `QuickComposer` 自动保存转录为新便签并弹 `OrganizeConfirmCard`，在 `NoteEditor`/`QuickCapturePage` 仅追加进草稿正文。

**Tech Stack:** Dart 3.13、`http`、`file_picker`、Flutter、`shared_preferences`、`SecureSecretStore`

**Spec:** `docs/superpowers/specs/2026-12-26-remind-suite-design.md`（第 4.5、5.2 节）

## Global Constraints

- 严禁修改 `abstract interface class AiProvider` 既有方法签名（避免破坏 `organize_service_test.dart:162` 与 `organize_button_test.dart:258`）。
- 严禁修改 `OpenAiCompatibleProvider` 默认构造下的 `256 KB` 响应上限与零重试行为（保护 `openai_compatible_provider_test.dart` 既有安全断言）。
- API Key 只存于 `SecureSecretStore`（按归一化 `baseUrl` 隔离），严禁写入 `SharedPreferences`、SQLite、日志或导出文件。
- `AiSettingsPage` 必须保留 `ValueKey('ai-base-url')`、`ValueKey('ai-model')`、`ValueKey('ai-key')` 与未测速保存提示文案 `'配置已保存（未测试连接）'`。
- UI 严格遵守方案 A 暖纸编辑风 V2（零 Emoji 图标）；Windows PowerShell 5.1 禁止 `&&`/`||`；严禁自动 `git commit`。

## Review Focus

- 模型输出包在 `<think>...</think>` + ` ```json ... ``` ` 代码块、含尾逗号 `,}` 或键名全角引号 `“”` 时，`extractModelJsonMap` 必须正确提取出 `Map`（Task 1 测试）。
- 用户把完整端点 URL（如 `https://open.bigmodel.cn/api/paas/v4/chat/completions` 或 `/v1/messages`）直接粘贴进 `baseUrl` 时，`normalizeAiBaseUrl` 与 `AiSettingsStore._keyFor` 必须一致剥离后缀，不得出现双路径或串用/找不到密钥（Task 1、Task 4 测试）。
- `completeVision` 传入 `> 4` 张图、单图 `> 4 MB` 或非法 MIME（如 `image/svg+xml`）时，必须在发请求前直接返回 `Err('invalid_request')`（Task 2 测试）。
- 云端模型在 `'2小时后提交方案'` 行上算错绝对时钟时，`OrganizeService` 必须以本地 `TimeParser` 基于 `_clock.now()` 的结果覆盖模型 `dueAt`（Task 3 测试）。
- 从 `NoteEditor` / `QuickCapturePage` 触发识图时不得静默保存或丢弃用户未保存草稿；从 `QuickComposer` 触发时必须在确认隐私弹窗并识别成功后保存新便签再弹 `OrganizeConfirmCard`（Task 4 测试）。

---

### Task 1: 服务商预设目录与容错 JSON 修复器

**Files:**
- Create: `packages/seqpoint_core/lib/src/ai/ai_presets.dart`
- Create: `packages/seqpoint_core/lib/src/ai/ai_json_repair.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Test: `packages/seqpoint_core/test/ai/ai_presets_and_repair_test.dart`

**Interfaces:**
- Consumes: 无
- Produces:
  - `enum AiProtocol { openaiCompatible, anthropic }`
  - `class AiProviderPreset`（`id`, `name`, `protocol`, `baseUrl`, `models`, `defaultVisionModel`, `freeTierNote`, `apiKeyUrl`）
  - `const List<AiProviderPreset> aiProviderPresets`（含 11 项：智谱 GLM、硅基流动、DeepSeek、通义千问、豆包火山方舟、腾讯混元、Kimi、OpenRouter、Anthropic Claude、OpenAI、自定义兼容接口）
  - `AiProviderPreset? findAiPreset(String? id)`
  - `String normalizeAiBaseUrl(String rawUrl)`（剥离末尾 `/chat/completions` 或 `/messages` 及多余斜杠）
  - `Map<String, Object?> extractModelJsonMap(String raw)`（失败抛 `FormatException`）

- [ ] **Step 1: 编写失败测试 `packages/seqpoint_core/test/ai/ai_presets_and_repair_test.dart`**

断言：
- `aiProviderPresets.length == 11`，智谱 GLM 含 `glm-4-flash` / `glm-4v-flash` 且标注免费，Anthropic Claude 的 `protocol == AiProtocol.anthropic`，腾讯混元含 `hunyuan-lite`。
- `normalizeAiBaseUrl('https://open.bigmodel.cn/api/paas/v4/chat/completions') == 'https://open.bigmodel.cn/api/paas/v4'`；`/v1/messages/` 亦剥离。
- `extractModelJsonMap` 正确解析：纯 JSON、`<think>思考</think>\n\`\`\`json\n{"items":[],}\n\`\`\``、含中文全角引号 `“items”: []` 及前后附加解释文本。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/ai/ai_presets_and_repair_test.dart`
Expected: FAIL（文件与函数不存在）。

- [ ] **Step 3: 实现 `ai_presets.dart`、`ai_json_repair.dart` 并在 `seqpoint_core.dart` 导出**

`extractModelJsonMap` 先剔除 `<think>...</think>`，再优先取围栏代码块或最外层 `{...}`；标准 `jsonDecode` 失败后再修尾逗号 `,}` / `,]` 和全角引号 `“` `”`。

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/ai/ai_presets_and_repair_test.dart -r compact }`
Expected: `No issues found!` 且测试通过。

---

### Task 2: 可选 AI 能力接口、`OpenAiCompatibleProvider` 增强与 `AnthropicProvider`

**Files:**
- Modify: `packages/seqpoint_core/lib/src/ai/ai_provider.dart`
- Modify: `packages/seqpoint_core/lib/src/ai/openai_compatible_provider.dart`
- Create: `packages/seqpoint_core/lib/src/ai/anthropic_provider.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Test: `packages/seqpoint_core/test/ai/ai_providers_extended_test.dart`

**Interfaces:**
- Consumes: `AiProtocol`、`normalizeAiBaseUrl`、`extractModelJsonMap`（Task 1）
- Produces:
  - `class AiImageInput`（`final Uint8List bytes; final String mimeType;`）
  - `abstract interface class AiLatencyProbe`：`Future<Result<Duration>> pingWithLatency({required String apiKey, ProviderConfig config})`
  - `abstract interface class AiVisionProvider`：`Future<Result<Map<String, Object?>>> completeVision({required String prompt, required List<AiImageInput> images, required String schemaHint, required String apiKey, ProviderConfig config})`
  - `abstract interface class AiMarkdownProvider`：`Future<Result<String>> completeMarkdown({required String systemPrompt, required String userPrompt, required String apiKey, ProviderConfig config})`
  - `OpenAiCompatibleProvider({http.Client Function()? clientFactory, bool enableCompatRetry = false})` 实现 `AiProvider, AiLatencyProbe, AiVisionProvider, AiMarkdownProvider`
  - `AnthropicProvider({http.Client Function()? clientFactory})` 实现 `AiProvider, AiLatencyProbe, AiVisionProvider, AiMarkdownProvider`（`id == 'anthropic'`）

- [ ] **Step 1: 编写失败测试 `packages/seqpoint_core/test/ai/ai_providers_extended_test.dart`**

断言：
- `OpenAiCompatibleProvider(enableCompatRetry: true)`：首次返回 HTTP 400（不支持 `response_format`）→ 自动去 `response_format` 重试成功；首次返回 `finish_reason: 'length'` 或 `content: ''` + `reasoning_content: '...'` → 自动带 `max_tokens: 4096` 重试成功。
- 默认 `OpenAiCompatibleProvider()`（`enableCompatRetry: false`）仍保持 `256 KB` 上限与零重试。
- `pingWithLatency` 返回非负 `Duration`；`completeVision` 校验 `>4` 张、`>4MB`、非法 MIME 均在发请求前返回 `Err('invalid_request')`，合法图发送 `image_url` data URI 且响应上限为 `512 KB`；`completeMarkdown` 响应上限 `512 KB`。
- `AnthropicProvider` 发送 `x-api-key` 与 `anthropic-version: 2023-06-01` 到 `/v1/messages`，视觉请求使用 `base64` image source。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/ai/ai_providers_extended_test.dart`
Expected: FAIL（接口与 `AnthropicProvider` 未定义）。

- [ ] **Step 3: 实现接口扩展与两个 Provider**

`complete()` 内解析 JSON 改为复用 `extractModelJsonMap`；`OpenAiCompatibleProvider` 与 `AnthropicProvider` 内部先经 `normalizeAiBaseUrl` 处理 `config.baseUrl` 再拼接 `/chat/completions` 或 `/messages`。

- [ ] **Step 4: 运行测试与分析（含既有契约测试）**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/ai/openai_compatible_provider_test.dart test/ai/ai_providers_extended_test.dart -r compact }`
Expected: `No issues found!` 且新旧测试全部通过。

---

### Task 3: `OrganizeService` 防幻觉标签、相对时间锚定与 `organizeImages`

**Files:**
- Modify: `packages/seqpoint_core/lib/src/ai/organize_service.dart`
- Modify: `packages/seqpoint_core/lib/seqpoint_core.dart`
- Test: `packages/seqpoint_core/test/ai/organize_service_enhanced_test.dart`

**Interfaces:**
- Consumes: `AiImageInput`、`AiVisionProvider`、`TimeParser`、`polishTaskTitle`（Plan 1 & Plan 2 Task 2）
- Produces:
  - `bool isTrustedProjectTag(String tag, {required String sourceText, required Iterable<String> knownProjectTags, required int occurrenceCount})`
  - `class ImageOrganizeResult`（`final String? suggestedTitle; final String transcription; final OrganizeProposal proposal;`）
  - `OrganizeService.organizeImages(List<AiImageInput> images, {String hintText = '', List<String> knownProjectTags = const [], String? apiKey}) -> Future<Result<ImageOrganizeResult>>`

- [ ] **Step 1: 编写失败测试 `packages/seqpoint_core/test/ai/organize_service_enhanced_test.dart`**

断言：
- `isTrustedProjectTag`：已知项目标签、原文中字面出现、或同提案重复 `>=2` 次均返回 `true`；凭空捏造的单次新标签返回 `false`（过滤为 `null`）。
- 相对时间本地锚定：原文行 `'2小时后提交方案'`，即使伪造云端模型返回错误 `dueAt`（如明天 09:00），整理结果仍被本地 `TimeParser` 锚定为 `_clock.now() + 2h`。
- `organizeImages`：单次调用 `AiVisionProvider.completeVision` 返回 `{title, transcription, items}`，产出的 `ImageOrganizeResult.proposal.sourceContent == transcription`，且各 `ProposedItem.lineIndex` 指向 `transcription` 按 `\n` 切分后的合法行。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart test test/ai/organize_service_enhanced_test.dart`
Expected: FAIL（方法与类不存在）。

- [ ] **Step 3: 实现 `isTrustedProjectTag`、相对时间锚定与 `organizeImages`**

保留现有 `organize()` 对 `organize_service_test.dart` 全部安全校验（不向云端 schema 泄露 `knownProjectTags`、拒绝越界行号/非法类型/超长文本）。

- [ ] **Step 4: 运行分析与测试**

Run: `Set-Location d:\app\SeqPoint\packages\seqpoint_core; dart analyze; if ($LASTEXITCODE -eq 0) { dart test test/ai/ -r compact }`
Expected: `No issues found!` 且 `test/ai/` 全部通过。

---

### Task 4: `AiSettingsStore` / `AiSettingsPage` 升级与多图识图拆待办 UI

**Files:**
- Modify: `apps/seqpoint_app/lib/settings/ai_settings_store.dart`
- Modify: `apps/seqpoint_app/lib/settings/ai_settings_page.dart`
- Create: `apps/seqpoint_app/lib/shared/vision_capture_button.dart`
- Modify: `apps/seqpoint_app/lib/shared/organize_button.dart`（启用 `enableCompatRetry: true` 及协议路由）
- Modify: `apps/seqpoint_app/lib/shared/quick_composer.dart`
- Modify: `apps/seqpoint_app/lib/desktop/sticky/note_editor.dart`
- Modify: `apps/seqpoint_app/lib/mobile/quick_capture_page.dart`
- Test: `apps/seqpoint_app/test/ai_settings_presets_test.dart`
- Test: `apps/seqpoint_app/test/vision_capture_button_test.dart`

**Interfaces:**
- Consumes: `aiProviderPresets`、`normalizeAiBaseUrl`、`AiLatencyProbe`、`AiVisionProvider`、`OrganizeService.organizeImages`、`OrganizeConfirmCard`（Task 1–3）
- Produces:
  - `AiSettingsStore`: 新增 `String? get presetId`、`AiProtocol get protocol`、`String? get visionModel`、`AiProvider createProvider({bool enableCompatRetry = true})`；`save(...)` 增加可选参数 `String? presetId, AiProtocol? protocol, String? visionModel`；`_keyFor` 调用 `normalizeAiBaseUrl`
  - `VisionCaptureButton({super.key, required VisionCaptureMode mode, required ValueChanged<String>? onTranscription, VoidCallback? onCreated, ...})`（`enum VisionCaptureMode { newNoteWithProposal, appendDraft }`）

- [ ] **Step 1: 编写失败测试**

- `ai_settings_presets_test.dart`：切换智谱预设自动填充端点与推荐模型、切换 Anthropic 预设时 `config.id == 'anthropic'`、粘贴带 `/chat/completions` 后缀的地址时密钥键与归一化地址一致、点击「测试连接」显示 `'连接成功 · <N> ms'`、未测速直接保存仍显示 `'配置已保存（未测试连接）'`。
- `vision_capture_button_test.dart`：验证 `newNoteWithProposal` 模式弹出隐私确认框（列明地址、视觉模型、图片张数）后保存转录便签并打开 `OrganizeConfirmCard`；验证 `appendDraft` 模式仅追加转录进草稿回调而不新建/覆盖便签。

- [ ] **Step 2: 运行测试确认失败**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter test test/ai_settings_presets_test.dart test/vision_capture_button_test.dart`
Expected: FAIL。

- [ ] **Step 3: 实现 `AiSettingsStore`、`AiSettingsPage`、`VisionCaptureButton` 并接入三处入口**

`QuickComposer` 底栏、`NoteEditor` 工具栏、`QuickCapturePage` 顶栏添加 `Icons.document_scanner_outlined`（tooltip `'识图记一笔'`）；`AiSettingsPage` 保留既有三个 `ValueKey` 与未测速提示文案。

- [ ] **Step 4: 运行静态分析与相关测试**

Run: `Set-Location d:\app\SeqPoint\apps\seqpoint_app; flutter analyze --no-fatal-infos; if ($LASTEXITCODE -eq 0) { flutter test test/ai_settings_page_test.dart test/ai_settings_presets_test.dart test/organize_button_test.dart test/vision_capture_button_test.dart -r compact }`
Expected: `No issues found!` 且新旧测试全部通过。
