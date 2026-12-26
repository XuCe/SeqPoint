import 'dart:convert';
import '../model/enums.dart';
import '../model/note.dart';
import '../model/tag.dart';
import '../util/clock.dart';
import '../util/ids.dart';
import '../util/result.dart';
import 'ai_provider.dart';
import 'organize_proposal.dart';
import 'rules/syntax_parser.dart';
import 'rules/time_parser.dart';

/// 模型建议的项目标签可信校验：已知标签、原文出现、或同提案重复 >= 2 次才保留。
bool isTrustedProjectTag(
  String tag, {
  required String sourceText,
  required Iterable<String> knownProjectTags,
  required int occurrenceCount,
}) {
  final trimmed = tag.trim();
  if (trimmed.isEmpty) return false;
  if (knownProjectTags.contains(trimmed)) return true;
  if (sourceText.contains(trimmed)) return true;
  return occurrenceCount >= 2;
}

/// 多图识图整理结果。
class ImageOrganizeResult {
  const ImageOrganizeResult({
    required this.transcription,
    required this.proposal,
    this.suggestedTitle,
  });

  final String? suggestedTitle;
  final String transcription;
  final OrganizeProposal proposal;
}

final _explicitRelativeDuration = RegExp(
  r'半(?:个)?小时(?:之)?后|'
  r'(?:[0-9]{1,3}|[一二两三四五六七八九十]{1,3})(?:个)?(?:半小时|小时|分(?:钟)?)(?:之)?后|'
  r'(?<![A-Za-z0-9])\+\d{1,3}[hm](?![A-Za-z0-9])',
);

/// 手动整理：按隐私档位使用本地规则或单次模型调用，产出待确认提案。
///
/// 三步：
/// 1. 本地规则：分行、`#`/`!P` 语法、时间短语；
/// 2. 模型调用（仅当档位为 cloud）：一次调用返回结构化结果；
/// 3. 产出 [OrganizeProposal]，等确认卡采纳后才写库。
///
/// 云端只发送当前原文；已整理行仅在本地过滤，不自动重试或回退。
class OrganizeService {
  OrganizeService({
    required AiMode mode,
    AiProvider? provider,
    this.config,
    this.timeParser = const TimeParser(),
    this.syntaxParser = const SyntaxParser(),
    Clock clock = const SystemClock(),
  })  : _mode = mode,
        _provider = provider,
        _clock = clock;

  final AiMode _mode;
  final AiProvider? _provider;
  final ProviderConfig? config;
  final TimeParser timeParser;
  final SyntaxParser syntaxParser;
  final Clock _clock;

  /// 整理一张便签。[alreadyOrganizedLines] 用于增量整理。
  Future<Result<OrganizeProposal>> organize(
    Note note, {
    Set<int> alreadyOrganizedLines = const {},
    List<String> knownProjectTags = const [],
    String? apiKey,
  }) async {
    if (_mode == AiMode.off) return const Err('ai_disabled');
    if (note.isDeleted) return const Err('note_unavailable');
    if (utf8.encode(note.rawContent).length > 65536) return const Err('invalid_request');
    if (note.rawContent.trim().isEmpty) {
      return Ok(OrganizeProposal(noteId: note.id, sourceContent: note.rawContent, items: const []));
    }
    if (_mode == AiMode.cloud) {
      if (_provider == null || config == null || apiKey == null || apiKey.isEmpty) {
        return const Err('ai_not_configured');
      }
      try {
        final result = await _provider.complete(prompt: note.rawContent, apiKey: apiKey,
            config: config!, schemaHint: 'JSON {"items":[{"title":"text","lineIndex":0,'
            '"important":false,"projectTagName":null,"typeTagName":null,"dueAt":null}]}. '
            'Use zero-based source line indexes, at most one task per nonempty line. '
            'Only actionable tasks. typeTagName must be null or one of $builtinTypeTags. '
            'dueAt must be null or ISO8601 timestamp with timezone; never invent a deadline. '
            'Local reference time: ${_clock.now().toIso8601String()}; offset minutes: ${_clock.now().timeZoneOffset.inMinutes}.');
        if (result is Err<Map<String, Object?>>) return Err(result.code);
        // 保持严格契约：拒绝多余顶层键以拦截模型幻觉结构。
        if (result.valueOrNull!.keys.any((key) => key != 'items')) throw const FormatException();
        final rows = result.valueOrNull!['items'] as List;
        if (rows.length > 100) throw const FormatException();
        const fields = {'title', 'lineIndex', 'important', 'projectTagName', 'typeTagName', 'dueAt'};
        final lines = note.lines;
        final seen = <int>{};
        final items = <ProposedItem>[];
        for (final row in rows.cast<Map>()) {
          final line = row['lineIndex'] as int;
          final title = (row['title'] as String).trim();
          final type = row['typeTagName'] as String?;
          final project = (row['projectTagName'] as String?)?.trim();
          final dueText = row['dueAt'] as String?;
          final due = _parseDue(dueText);
          if (!row.keys.every(fields.contains) || line < 0 || line >= lines.length ||
              lines[line].trim().isEmpty || !seen.add(line) || title.isEmpty ||
              title.length > 500 || title.contains(RegExp(r'[\r\n]')) ||
              (type != null && !builtinTypeTags.contains(type)) ||
              (project != null && (project.isEmpty || project.length > 100 || project.contains(RegExp(r'[\r\n]')))) ||
              (dueText != null && due == null)) {
            throw const FormatException();
          }
          if (alreadyOrganizedLines.contains(line)) continue;
          final repeated = project == null
              ? 0
              : rows
                  .cast<Map>()
                  .where((other) =>
                      !alreadyOrganizedLines.contains(other['lineIndex']) &&
                      (other['projectTagName'] as String?)?.trim() == project)
                  .length;
          final trustedProject = project != null &&
                  isTrustedProjectTag(
                    project,
                    sourceText: note.rawContent,
                    knownProjectTags: knownProjectTags,
                    occurrenceCount: repeated,
                  )
              ? project
              : null;
          // 原文含显式相对时长时强制用本地时钟锚定，防止模型算错加减。
          final anchoredDue = _explicitRelativeDuration.hasMatch(lines[line])
              ? (timeParser.parse(lines[line], _clock.now())?.dateTime ?? due)
              : due;
          items.add(ProposedItem(
            id: newId(),
            title: title,
            lineIndex: line,
            typeTagName: type,
            dueAt: anchoredDue,
            important: row['important'] as bool? ?? false,
            projectTagName: trustedProject,
          ));
        }
        return Ok(OrganizeProposal(noteId: note.id, sourceContent: note.rawContent, items: items));
      } catch (_) {
        return const Err('invalid_proposal');
      }
    }
    final items = <ProposedItem>[];
    final checklist = RegExp(r'^\s*(?:[-*+]\s*|\d+[.)]\s*)?\[ \]\s*');
    final completedChecklist = RegExp(r'^\s*(?:[-*+]\s*|\d+[.)]\s*)?\[[xX]\]\s*');
    for (var index = 0; index < note.lines.length; index++) {
      if (alreadyOrganizedLines.contains(index)) continue;
      final line = note.lines[index];
      // 已勾选完成的清单行不再重新提取为待办。
      if (completedChecklist.hasMatch(line)) continue;
      final syntax = syntaxParser.parse(line.replaceFirst(checklist, ''));
      final time = timeParser.parse(syntax.cleanTitle, _clock.now());
      final polished = polishTaskTitle(
        syntax.cleanTitle,
        matchedTimeText: time?.matchedText,
      );
      if (polished.isEmpty ||
          polished.length > 500 ||
          (!checklist.hasMatch(line) &&
              syntax.priorityName == null &&
              time == null &&
              syntax.stageOffsetsMinutes.isEmpty &&
              syntax.alarmOverride == AlarmOverride.inherit)) {
        continue;
      }
      final projects = syntax.tagNames.where(knownProjectTags.contains);
      final types = syntax.tagNames.where(builtinTypeTags.contains);
      items.add(ProposedItem(
        id: newId(),
        title: polished,
        lineIndex: index,
        dueAt: time?.dateTime,
        hasExplicitClock: time?.hasExplicitClock ?? false,
        important: ['p0', 'p1'].contains(syntax.priorityName),
        projectTagName: projects.isEmpty ? null : projects.first,
        typeTagName: types.isEmpty ? null : types.first,
        recurrence: time?.recurrence,
        stageOffsetsMinutes: syntax.stageOffsetsMinutes,
        alarmOverride: syntax.alarmOverride,
      ));
      if (items.length > 100) return const Err('invalid_proposal');
    }
    return Ok(OrganizeProposal(noteId: note.id, sourceContent: note.rawContent, items: items));
  }

  /// 多图视觉识别并生成绑定转录原文的待确认提案。
  Future<Result<ImageOrganizeResult>> organizeImages(
    List<AiImageInput> images, {
    String hintText = '',
    List<String> knownProjectTags = const [],
    String? apiKey,
  }) async {
    if (_mode != AiMode.cloud) return const Err('ai_disabled');
    if (_provider is! AiVisionProvider ||
        config == null ||
        apiKey == null ||
        apiKey.isEmpty) {
      return const Err('ai_not_configured');
    }
    if (images.isEmpty) return const Err('invalid_request');
    try {
      final vision = _provider as AiVisionProvider;
      final prompt = hintText.trim().isEmpty
          ? '请完整转录图片中的所有文字（按行保留），并提取可执行待办事项。'
          : '补充说明：${hintText.trim()}\n请完整转录图片中的所有文字（按行保留），并提取可执行待办事项。';
      final result = await vision.completeVision(
        prompt: prompt,
        images: images,
        apiKey: apiKey,
        config: config!,
        schemaHint: 'JSON {"title":"short title or null","transcription":"full text line by line",'
            '"items":[{"title":"text","lineIndex":0,"important":false,'
            '"projectTagName":null,"typeTagName":null,"dueAt":null}]}. '
            'Use zero-based lineIndex referencing transcription.split("\\n"). '
            'typeTagName must be null or one of $builtinTypeTags. '
            'dueAt must be null or ISO8601 timestamp with timezone. '
            'Local reference time: ${_clock.now().toIso8601String()}.',
      );
      if (result is Err<Map<String, Object?>>) return Err(result.code);
      final data = result.valueOrNull!;
      final transcription = (data['transcription'] as String? ?? '').trim();
      if (transcription.isEmpty) return const Err('invalid_proposal');
      final rawTitle = (data['title'] as String?)?.trim();
      final suggestedTitle =
          rawTitle == null || rawTitle.isEmpty ? null : rawTitle;
      final lines = transcription.split('\n');
      final rows = (data['items'] is List ? data['items'] as List : const [])
          .whereType<Map>()
          .toList();
      if (rows.length > 100) return const Err('invalid_proposal');
      final validProjects = <String, int>{};
      for (final row in rows) {
        final project = (row['projectTagName'] is String
                ? (row['projectTagName'] as String).trim()
                : null);
        if (project != null && project.isNotEmpty) {
          validProjects[project] = (validProjects[project] ?? 0) + 1;
        }
      }
      final items = <ProposedItem>[];
      final seen = <int>{};
      for (final row in rows) {
        final line = row['lineIndex'] as int?;
        final title = (row['title'] as String?)?.trim() ?? '';
        final type = row['typeTagName'] as String?;
        final project = (row['projectTagName'] is String
            ? (row['projectTagName'] as String).trim()
            : null);
        final dueText = row['dueAt'] is String ? row['dueAt'] as String : null;
        DateTime? due;
        try {
          due = _parseDue(dueText);
        } catch (_) {
          // 视觉模型偶发返回无时区日期时仅降级该条时间，避免整批丢失转录文字。
          due = null;
        }
        if (line == null ||
            line < 0 ||
            line >= lines.length ||
            lines[line].trim().isEmpty ||
            !seen.add(line) ||
            title.isEmpty ||
            title.length > 500 ||
            title.contains(RegExp(r'[\r\n]')) ||
            (type != null && !builtinTypeTags.contains(type)) ||
            (project != null &&
                (project.isEmpty ||
                    project.length > 100 ||
                    project.contains(RegExp(r'[\r\n]'))))) {
          continue;
        }
        final repeated = project == null ? 0 : (validProjects[project] ?? 0);
        final trustedProject = project != null &&
                isTrustedProjectTag(
                  project,
                  sourceText: transcription,
                  knownProjectTags: knownProjectTags,
                  occurrenceCount: repeated,
                )
            ? project
            : null;
        final anchoredDue = _explicitRelativeDuration.hasMatch(lines[line])
            ? (timeParser.parse(lines[line], _clock.now())?.dateTime ?? due)
            : due;
        items.add(ProposedItem(
          id: newId(),
          title: title,
          lineIndex: line,
          typeTagName: type,
          projectTagName: trustedProject,
          dueAt: anchoredDue,
          important: row['important'] as bool? ?? false,
        ));
      }
      return Ok(ImageOrganizeResult(
        suggestedTitle: suggestedTitle,
        transcription: transcription,
        proposal: OrganizeProposal(
          noteId: '',
          sourceContent: transcription,
          noteTitle: suggestedTitle,
          items: items,
        ),
      ));
    } catch (_) {
      return const Err('invalid_proposal');
    }
  }

  DateTime? _parseDue(String? text) {
    if (text == null) return null;
    final match = RegExp(r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d{1,6})?(Z|[+-]\d\d:\d\d)$')
        .firstMatch(text);
    if (match == null) throw const FormatException();
    final parts = [for (var i = 1; i <= 6; i++) int.parse(match.group(i)!)];
    final date = DateTime.utc(parts[0], parts[1], parts[2]);
    final zone = match.group(7)!;
    if (date.year != parts[0] || date.month != parts[1] || date.day != parts[2] ||
        parts[3] > 23 || parts[4] > 59 || parts[5] > 59 ||
        (zone != 'Z' && (int.parse(zone.substring(1, 3)) > 23 || int.parse(zone.substring(4)) > 59))) {
      throw const FormatException();
    }
    return DateTime.parse(text);
  }

  bool get canUseCloud => _mode == AiMode.cloud && _provider != null;
}
