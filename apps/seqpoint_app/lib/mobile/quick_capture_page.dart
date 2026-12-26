import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../features/voice/voice_input_button.dart';
import '../shared/note_markdown_field.dart';
import '../shared/note_title_field.dart';
import '../shared/note_format_menu.dart';
import '../shared/vision_capture_button.dart';
import '../theme/seq_tokens.dart';

/// 快速记录页：打开即聚焦输入框，3 秒内可保存。
///
/// 零属性保存——不要求标题、标签或时间。这是产品的第一原则。
class QuickCapturePage extends StatefulWidget {
  const QuickCapturePage({super.key, this.initialText = '', this.note});
  final String initialText;
  final Note? note;

  @override
  State<QuickCapturePage> createState() => _QuickCapturePageState();
}

class _QuickCapturePageState extends State<QuickCapturePage> {
  final _controller = MarkdownEditorController();
  final _title = TextEditingController();
  late final String _color;
  late final String _initialText;
  late final String _initialTitle;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _initialText = widget.note?.rawContent ?? widget.initialText;
    _initialTitle = widget.note?.title ?? '';
    _color = widget.note?.color ?? 'yellow';
    _controller.text = _initialText;
    _title.text = _initialTitle;
  }

  @override
  void dispose() {
    _controller.dispose();
    _title.dispose();
    super.dispose();
  }

  bool get _isDirty =>
      _controller.text != _initialText ||
      _title.text.trim() != _initialTitle.trim();

  /// 长草稿（>=40字）时拦截防误丢；短记或常规编辑取消直接退出。
  bool get _shouldConfirmDiscard =>
      _isDirty && _controller.text.trim().length >= 40;

  Future<bool> _confirmDiscard() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('放弃未保存的内容？'),
        content: const Text('当前便签尚未保存，离开后改动将丢失。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('放弃'),
          ),
        ],
      ),
    );
    return leave == true;
  }

  void _appendTextKeepingUndo(String text) {
    final current = _controller.value;
    final prefix = current.text.trimRight();
    final inserted = prefix.isEmpty ? text : '$prefix\n$text';
    _controller.applyEditingValue(
      TextEditingValue(
        text: inserted,
        selection: TextSelection.collapsed(offset: inserted.length),
      ),
    );
  }

  void _save({String? content, int? line, DateTime? due}) {
    if (_saving || AppScope.of(context).restoring) return;
    final text = content ?? _controller.text;
    final note = widget.note;
    final title = _title.text.trim() == (note?.title ?? '') ? null : _title.text.trim();
    if (text.trim().isEmpty && _title.text.trim().isEmpty) {
      Navigator.of(context).pop(false);
      return;
    }
    _saving = true;
    try {
      final service = AppScope.of(context).noteService;
      if (line != null) {
        service.saveWithItem(
          text,
          lineIndex: line,
          due: due,
          noteId: note?.id,
          title: title,
          expectedContent: note?.rawContent,
          expectedTitle: note?.title,
        );
      } else if (note != null) {
        service.editContent(
          note.id,
          text,
          title: title,
          expectedContent: note.rawContent,
          expectedTitle: note.title,
        );
      } else {
        service.capture(text, title: title, color: _color);
      }
    } catch (error) {
      _saving = false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError && (line != null || note != null)
                ? error.message
                : '保存失败，请重试。输入的内容仍在。',
          ),
        ),
      );
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final palette = SeqTokens.notePalette(_color);
    return PopScope(
      canPop: !_shouldConfirmDiscard || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && mounted) {
          Navigator.of(context).pop(false);
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
          const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
        },
        child: Scaffold(
          backgroundColor: palette.editor,
          appBar: AppBar(
            backgroundColor: palette.toolbar,
            foregroundColor: palette.ink,
            leading: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () async {
                if (_shouldConfirmDiscard && !await _confirmDiscard()) return;
                if (mounted) Navigator.of(context).pop(false);
              },
              tooltip: '放弃',
            ),
            title: Text(widget.note == null ? '记一笔' : '编辑便签'),
            actions: [
              NoteFormatMenu(
                controller: _controller,
                onPromote: (line) => _save(line: line),
              ),
              VisionCaptureButton(
                mode: VisionCaptureMode.appendDraft,
                compact: true,
                color: palette.ink,
                onTranscription: _appendTextKeepingUndo,
              ),
              VoiceInputButton(
                controller: _controller,
                enabled: !AppScope.of(context).restoring,
              ),
              TextButton(
                onPressed: _saving ? null : _save,
                style: TextButton.styleFrom(foregroundColor: palette.ink),
                child: const Text('保存'),
              ),
            ],
          ),
          body: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              children: [
                NoteTitleField(
                  controller: _title,
                  inkColor: palette.ink,
                  hintColor: palette.muted,
                ),
                Expanded(
                  child: NoteMarkdownField(
                    controller: _controller,
                    inkColor: palette.ink,
                    hintColor: palette.muted,
                    onSaveItem: (text, line, due) =>
                        _save(content: text, line: line, due: due),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
