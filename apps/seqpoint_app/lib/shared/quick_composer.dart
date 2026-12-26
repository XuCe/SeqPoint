import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../settings/ai_settings_store.dart';
import '../theme/seq_tokens.dart';
import 'seq_widgets.dart';
import 'vision_capture_button.dart';

/// 输入框下方的逐行预览：哪一行会变成事项、识别到的时间和标签。
class ComposerLine {
  const ComposerLine({
    required this.title,
    required this.isItem,
    this.due,
    this.tags = const [],
    this.important = false,
    this.recurrence,
    this.alarmOverride = AlarmOverride.inherit,
    this.stageOffsetsMinutes = const [],
  });

  final String title;
  final bool isItem;
  final DateTime? due;
  final List<String> tags;
  final bool important;
  final String? recurrence;
  final AlarmOverride alarmOverride;
  final List<int> stageOffsetsMinutes;
}

/// 与"仅本地规则"整理同一套规则：勾选框、!P 优先级、时间/周期或提醒语法行成为事项。
List<ComposerLine> previewComposerLines(
  String text,
  DateTime now, {
  Set<String> knownTags = const {},
}) {
  const syntax = SyntaxParser();
  const time = TimeParser();
  final checklist = RegExp(r'^\s*(?:[-*]\s*)?\[ \]\s*');
  final result = <ComposerLine>[];
  for (final line in text.split('\n')) {
    if (line.trim().isEmpty) continue;
    final parsed = syntax.parse(line.replaceFirst(checklist, ''));
    final when =
        parsed.cleanTitle.isEmpty ? null : time.parse(parsed.cleanTitle, now);
    final polished = polishTaskTitle(
      parsed.cleanTitle,
      matchedTimeText: when?.matchedText,
    );
    final isItem = polished.isNotEmpty &&
        polished.length <= 500 &&
        (checklist.hasMatch(line) ||
            parsed.priorityName != null ||
            when != null ||
            parsed.stageOffsetsMinutes.isNotEmpty ||
            parsed.alarmOverride != AlarmOverride.inherit);
    result.add(ComposerLine(
      title: polished.isEmpty ? line.trim() : polished,
      isItem: isItem,
      due: isItem ? when?.dateTime : null,
      tags: isItem
          ? parsed.tagNames.where(knownTags.contains).toList()
          : const [],
      important: ['p0', 'p1'].contains(parsed.priorityName),
      recurrence: isItem ? when?.recurrence : null,
      alarmOverride: isItem ? parsed.alarmOverride : AlarmOverride.inherit,
      stageOffsetsMinutes:
          isItem ? parsed.stageOffsetsMinutes : const <int>[],
    ));
  }
  return result;
}

/// 今日页顶部的随手记输入框。
///
/// 不用先建便签：写下就存，带时间的行自动变成事项并提醒；其余行原样留作备注。
class QuickComposer extends StatefulWidget {
  const QuickComposer({super.key, required this.onSaved, this.focusNode});

  final void Function(Note note, int itemCount) onSaved;
  final FocusNode? focusNode;

  @override
  State<QuickComposer> createState() => _QuickComposerState();
}

class _QuickComposerState extends State<QuickComposer> {
  final _controller = TextEditingController();
  FocusNode? _ownFocus;
  bool _focused = false;
  bool _saving = false;
  AiMode _aiMode = AiMode.localRulesOnly;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChange);
    _focused = _focus.hasFocus;
    unawaited(() async {
      try {
        final store = await AiSettingsStore.open();
        if (mounted && _aiMode != store.mode) {
          setState(() => _aiMode = store.mode);
        }
      } catch (_) {
        // 测试或未初始化 SharedPreferences 时保留本地规则默认档。
      }
    }());
  }

  @override
  void didUpdateWidget(QuickComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _ownFocus)?.removeListener(_onFocusChange);
      _focus.addListener(_onFocusChange);
      _focused = _focus.hasFocus;
    }
  }

  void _onFocusChange() {
    if (mounted && _focused != _focus.hasFocus) {
      setState(() => _focused = _focus.hasFocus);
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocusChange);
    _controller.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  Set<String> _knownTags(AppScope scope) => {
        ...scope.tags.all(kind: TagKind.project).map((t) => t.name),
        ...builtinTypeTags,
      };

  Future<void> _save() async {
    final scope = AppScope.of(context);
    final text = _controller.text;
    if (_saving || scope.restoring || text.trim().isEmpty) return;
    setState(() => _saving = true);
    try {
      final note = scope.noteService.capture(text.trimRight());
      var created = 0;
      final database = scope.database;
      if (database != null && _aiMode != AiMode.off) {
        final known =
            scope.tags.all(kind: TagKind.project).map((t) => t.name).toList();
        final proposal = (await OrganizeService(mode: AiMode.localRulesOnly)
                .organize(note, knownProjectTags: known))
            .valueOrNull;
        if (proposal != null && proposal.items.isNotEmpty && mounted) {
          created = OrganizeApplier(database).apply(proposal).length;
        }
      }
      if (!mounted) return;
      _controller.clear();
      _notifyChange(scope);
      widget.onSaved(note, created);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('保存失败，请重试。输入的内容仍在。')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _notifyChange(AppScope scope) {
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final mac = defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
      },
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final lines = _aiMode == AiMode.off
              ? [
                  for (final raw in _controller.text.split('\n'))
                    if (raw.trim().isNotEmpty)
                      ComposerLine(title: raw.trim(), isItem: false),
                ]
              : previewComposerLines(
                  _controller.text,
                  DateTime.now(),
                  knownTags: _knownTags(scope),
                );
          final items = lines.where((l) => l.isItem).length;
          final active = _focused || lines.isNotEmpty;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: SeqTokens.raised,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: active ? SeqTokens.accentRing : SeqTokens.line,
                width: active ? 1.5 : 1,
              ),
              boxShadow: active
                  ? SeqTokens.composerFocusShadow
                  : SeqTokens.cardShadow,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(18, 12, 18, 0),
                  child: Text(
                    '随手记',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                      color: SeqTokens.inkMuted,
                    ),
                  ),
                ),
                TextField(
                  key: const ValueKey('quick-composer'),
                  controller: _controller,
                  focusNode: _focus,
                  minLines: 2,
                  maxLines: 8,
                  readOnly: _saving,
                  enabled: !scope.restoring,
                  cursorColor: SeqTokens.accentRing,
                  style: const TextStyle(fontSize: 15, height: 1.6),
                  decoration: const InputDecoration(
                    hintText: '一行一件事，写上"明天 9 点"就会提醒你',
                    hintStyle: TextStyle(color: SeqTokens.inkFaint),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.fromLTRB(18, 8, 18, 10),
                  ),
                ),
                if (lines.isNotEmpty) ...[
                  const Divider(height: 1, indent: 18, endIndent: 18, color: SeqTokens.lineSoft),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 9, 18, 7),
                    child: Column(
                      children: [for (final line in lines) _PreviewRow(line: line)],
                    ),
                  ),
                ],
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 9, 12, 9),
                  decoration: BoxDecoration(
                    color: SeqTokens.paper.withValues(alpha: 0.72),
                    border: const Border(top: BorderSide(color: SeqTokens.lineSoft)),
                  ),
                  child: Row(
                    children: [
                      VisionCaptureButton(
                        mode: VisionCaptureMode.newNoteWithProposal,
                        compact: true,
                        color: SeqTokens.inkMuted,
                        onCreated: widget.onSaved,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          lines.isEmpty
                              ? '不用填任何属性，写下就存'
                              : items == 0
                                  ? '这次没有带时间的事，会存成一张便签'
                                  : '$items 件事项会出现在时间线上',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: SeqTokens.inkMuted,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      KbdHint(mac ? '⌘↵' : 'Ctrl+↵'),
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed:
                            _saving || lines.isEmpty || scope.restoring ? null : _save,
                        style: FilledButton.styleFrom(
                          backgroundColor: SeqTokens.ink,
                          foregroundColor: SeqTokens.paper,
                          minimumSize: const Size(0, 34),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: const Text('记下'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.line});

  final ComposerLine line;

  @override
  Widget build(BuildContext context) {
    final due = line.due;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        children: [
          SeqBadge(
            line.isItem ? '事项' : '备注',
            tone: line.isItem ? SeqBadgeTone.accent : SeqBadgeTone.neutral,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              line.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: line.isItem ? FontWeight.w500 : FontWeight.w400,
                color: line.isItem ? SeqTokens.ink : SeqTokens.inkMuted,
              ),
            ),
          ),
          if (line.important) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: SeqTokens.dangerBg,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.star_rounded,
                    size: 13,
                    color: SeqTokens.dangerInk,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '!P1',
                    style: SeqFonts.monoStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: SeqTokens.dangerInk,
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (line.recurrence != null) ...[
            const SizedBox(width: 6),
            SeqBadge(
              RecurrenceCalculator.describe(line.recurrence!),
              tone: SeqBadgeTone.accent,
            ),
          ],
          if (line.alarmOverride == AlarmOverride.on) ...[
            const SizedBox(width: 6),
            const Icon(Icons.alarm, size: 14, color: SeqTokens.accentInk),
          ],
          if (due != null) ...[
            const SizedBox(width: 6),
            SeqBadge(formatDue(due, DateTime.now()), mono: true),
          ],
          for (final tag in line.tags) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: SeqTokens.paper,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: SeqTokens.line),
              ),
              child: Text(
                '#$tag',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: SeqTokens.inkSoft,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
