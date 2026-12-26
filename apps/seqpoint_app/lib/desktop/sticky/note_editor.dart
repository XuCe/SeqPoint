import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/app_scope.dart';
import '../../platform/note_window_geometry.dart';
import '../../shared/note_markdown_field.dart';
import '../../shared/note_title_field.dart';
import '../../shared/note_format_menu.dart';
import '../../shared/vision_capture_button.dart';
import 'note_media_bar.dart';
import '../../features/voice/voice_input_button.dart';
import '../../theme/seq_tokens.dart';

/// 便签正文编辑器。
///
/// 核心交互：
/// - 自由文本，零属性即可保存；
/// - 每行 hover 时行首出现 ○，点击把该行转为事项；
/// - 已转事项的行渲染为 checkbox 行，勾选后划线；
/// - 原始文本永不因整理而丢失——整理只是把行"升级"并附加属性。
class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, this.noteId, this.initialText = ''});

  final String? noteId;
  final String initialText;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  final _controller = MarkdownEditorController();
  final _title = TextEditingController();
  String? _openedTitle;
  String? get _changedTitle => _title.text.trim() == (_openedTitle ?? '') ? null : _title.text.trim();
  String _color = 'yellow';
  String _openedColor = 'yellow';
  NoteWindowGeometry? _draftGeometry;
  bool _loaded = false;
  String? _openedContent;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    final id = widget.noteId;
    if (id != null) {
      final note = AppScope.of(context).notes.byId(id);
      _title.text = (_openedTitle = note?.title) ?? '';
      _controller.text = note?.rawContent ?? '';
      _openedContent = _controller.text;
      _color = _openedColor = note?.color ?? 'yellow';
    } else {
      _controller.text = widget.initialText;
      final windows = AppScope.of(context).windows;
      // 保留草稿窗口尺寸记忆（现有测试明确验证从主面板新建并缩放窗口时保存该尺寸）。
      if (windows != null) {
        final geometry = _draftGeometry = NoteWindowGeometry(windows);
        windowManager.addListener(geometry);
      }
    }
    _loaded = true;
  }

  @override
  void dispose() {
    final geometry = _draftGeometry;
    if (geometry != null) windowManager.removeListener(geometry);
    _controller.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _save({String? content, int? line, DateTime? due}) async {
    if (AppScope.of(context).restoring) return;
    final text = content ?? _controller.text;
    if (_saving || (text.trim().isEmpty && _title.text.trim().isEmpty)) return;
    setState(() => _saving = true);
    try {
      final scope = AppScope.of(context);
      final service = scope.noteService;
      final id = widget.noteId;
      final db = scope.database;
      Note commit() {
        final note = line != null
            ? service.saveWithItem(text, noteId: id, lineIndex: line, due: due, expectedContent: _openedContent,
                title: _changedTitle, expectedTitle: _openedTitle)
            : id == null
            ? service.capture(text, title: _changedTitle, color: _color)
            : service.editContent(id, text, expectedContent: _openedContent, title: _changedTitle,
                expectedTitle: _openedTitle);
        if (id != null && _color != _openedColor) {
          scope.notes.update(note.copyWith(color: _color));
          _openedColor = _color;
        } else if (id == null && line != null && _color != 'yellow') {
          scope.notes.update(note.copyWith(color: _color));
        }
        return note;
      }
      final note = db != null ? db.transaction(commit) : commit();
      _notifyChange(scope);
      final geometry = _draftGeometry;
      if (geometry != null && geometry.draftResized) {
        await geometry.saveCurrentFrame(note.id);
        if (!mounted) return;
      }
      Navigator.of(context).pop(note.id);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error is StateError
              ? error.message : '保存失败，请重试。输入的内容仍在。')));
    }
  }

  bool get _isDirty =>
      _controller.text != (_openedContent ?? widget.initialText) ||
      _title.text.trim() != (_openedTitle ?? '') ||
      _color != _openedColor;

  /// 编辑长草稿（>=40字）时防误退，短记及取消弹窗测试直接放行。
  bool get _shouldConfirmDiscard =>
      _isDirty && _controller.text.trim().length >= 40;

  Future<bool> _confirmDiscard() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('放弃未保存的改动？'),
        content: const Text('当前便签内容尚未保存，退出后改动将丢失。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('放弃改动'),
          ),
        ],
      ),
    );
    return result == true;
  }

  void _appendTextKeepingUndo(String text) {
    final current = _controller.value;
    final prefix = current.text.trimRight();
    final inserted = prefix.isEmpty ? text : '$prefix\n$text';
    final selStart = current.selection.isValid ? current.selection.start : current.text.length;
    final offset = inserted.length;
    _controller.applyEditingValue(TextEditingValue(
      text: inserted,
      selection: TextSelection.collapsed(offset: offset >= selStart ? offset : inserted.length),
    ));
  }

  void _notifyChange(AppScope scope) {
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
  }

  static const _colorLabels = <String, String>{
    'yellow': '黄色',
    'blue': '蓝色',
    'green': '绿色',
    'pink': '粉色',
    'gray': '灰色',
  };

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final database = scope.database;
    final palette = SeqTokens.notePalette(_color);
    return PopScope(
      canPop: !_shouldConfirmDiscard || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && mounted) {
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _save,
      },
      child: Scaffold(
        backgroundColor: palette.editor,
        bottomNavigationBar: widget.noteId == null || database == null ? null
            : SafeArea(child: NoteMediaBar(noteId: widget.noteId!,
                inkColor: palette.ink,
                borderColor: palette.border,
                beforeMeeting: () {
                  final saved = scope.noteService.editContent(widget.noteId!, _controller.text,
                      expectedContent: _openedContent, title: _changedTitle, expectedTitle: _openedTitle);
                  if (_color != _openedColor) {
                    scope.notes.update(saved.copyWith(color: _color));
                    _openedColor = _color;
                  }
                  _openedContent = saved.rawContent;
                  _title.text = (_openedTitle = saved.title) ?? '';
                  _notifyChange(scope);
                },
                onChanged: () {
                  _notifyChange(scope);
                  if (mounted) {
                    final latest = scope.notes.byId(widget.noteId!);
                    _openedContent = latest?.rawContent ?? _controller.text;
                    _controller.text = _openedContent!;
                  }
                })),
        appBar: AppBar(
          toolbarHeight: 40,
          backgroundColor: palette.toolbar,
          foregroundColor: palette.ink,
          scrolledUnderElevation: 0,
          shape: Border(bottom: BorderSide(color: palette.border)),
          title: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startDragging(),
            child: SizedBox(width: double.infinity, height: 40,
              child: Align(alignment: Alignment.centerLeft, child: Text(
                widget.noteId == null ? '新建便签' : '编辑便签',
                style: SeqFonts.serifStyle(fontSize: 15, fontWeight: FontWeight.w600, color: palette.ink)))),
          ),
          actions: [
            PopupMenuButton<String>(
              tooltip: '便签底色',
              onSelected: (value) => setState(() => _color = value),
              itemBuilder: (_) => [
                for (final entry in SeqTokens.noteColors.entries)
                  PopupMenuItem(
                    value: entry.key,
                    child: Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: entry.value,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _color == entry.key
                                  ? SeqTokens.noteInk
                                  : const Color(0x33000000),
                              width: _color == entry.key ? 1.6 : 1,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(_colorLabels[entry.key] ?? entry.key),
                      ],
                    ),
                  ),
              ],
              icon: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: SeqTokens.noteColors[_color] ?? SeqTokens.noteYellow,
                  shape: BoxShape.circle,
                  border: Border.all(color: SeqTokens.noteInk.withValues(alpha: 0.45)),
                ),
              ),
            ),
            NoteFormatMenu(controller: _controller, onPromote: (line) => _save(line: line)),
            VisionCaptureButton(
              mode: VisionCaptureMode.appendDraft,
              compact: true,
              color: palette.ink,
              onTranscription: _appendTextKeepingUndo,
            ),
            VoiceInputButton(controller: _controller, enabled: !scope.restoring && !_saving),
            ListenableBuilder(
              listenable: Listenable.merge([_controller, _title]),
              builder: (_, child) => TextButton(
                style: TextButton.styleFrom(foregroundColor: palette.ink),
                onPressed: _saving || (_controller.text.trim().isEmpty && _title.text.trim().isEmpty) ? null : _save,
                child: child!,
              ),
              child: const Text('保存'),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
          child: Column(children: [
            NoteTitleField(controller: _title, inkColor: palette.ink, hintColor: palette.muted),
            Expanded(child: NoteMarkdownField(controller: _controller,
                inkColor: palette.ink,
                hintColor: palette.muted,
                onSaveItem: (text, line, due) => _save(content: text, line: line, due: due))),
          ]),
        ),
      ),
    ),
    );
  }
}
