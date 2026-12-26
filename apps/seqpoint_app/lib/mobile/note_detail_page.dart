import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../desktop/sticky/item_row.dart';
import '../features/attachments/attachment_panel.dart';
import '../features/meetings/meeting_panel.dart';
import '../shared/item_editor_page.dart';
import '../shared/organize_button.dart';
import '../shared/seq_widgets.dart';
import '../theme/seq_tokens.dart';
import 'quick_capture_page.dart';

/// 便签详情：移动端上的"那张纸"，也是无独立子窗口桌面上的右侧停靠抽屉。
///
/// 与桌面便签窗共用行组件；每种纸色使用独立校准的墨色，底部稳稳贴底收口附件与进度坞。
class NoteDetailPage extends StatefulWidget {
  const NoteDetailPage({
    super.key,
    required this.noteId,
    this.onDismiss,
    this.onChanged,
  });

  final String noteId;

  /// 不为空时作为桌面主面板右侧的嵌入面板：关闭不弹路由，而是回调。
  final VoidCallback? onDismiss;

  /// 便签或事项发生变化时通知宿主刷新列表。
  final VoidCallback? onChanged;

  @override
  State<NoteDetailPage> createState() => _NoteDetailPageState();
}

class _NoteDetailPageState extends State<NoteDetailPage> {
  Note? _note;
  List<Item> _items = const [];

  static const _colorLabels = <String, String>{
    'yellow': '黄色',
    'blue': '蓝色',
    'green': '绿色',
    'pink': '粉色',
    'gray': '灰色',
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  @override
  void didUpdateWidget(NoteDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.noteId != widget.noteId) _reload();
  }

  void _reload({bool changed = false}) {
    final scope = AppScope.of(context);
    setState(() {
      _note = scope.notes.byId(widget.noteId);
      _items = scope.items.byNote(widget.noteId);
    });
    if (changed) widget.onChanged?.call();
  }

  void _dismiss() {
    final dismiss = widget.onDismiss;
    if (dismiss != null) {
      dismiss();
    } else {
      Navigator.of(context).pop();
    }
  }

  Map<int, Item> _itemsByLine(List<String> lines) =>
      Note.itemsByLine(lines, _items);

  void _notifyChange(AppScope scope) {
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
  }

  void _setColor(String colorKey) {
    final note = _note;
    if (note == null || (note.color ?? 'yellow') == colorKey) return;
    final scope = AppScope.of(context);
    try {
      scope.notes.update(note.copyWith(color: colorKey));
      _notifyChange(scope);
      _reload(changed: true);
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('切换底色失败，请重试。')),
      );
    }
  }

  void _toggle(Item item) {
    final scope = AppScope.of(context);
    final res = scope.noteService.toggleItemWithRollover(item.id);
    _notifyChange(scope);
    _reload(changed: true);
    final next = res.nextRecurring;
    if (next != null && next.dueAt != null && mounted) {
      final d = next.dueAt!.toLocal();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('已自动生成下一期：${d.month}/${d.day}')),
        );
      return;
    }
    _maybeOfferClose();
  }

  void _convert(int lineIndex) {
    final scope = AppScope.of(context);
    scope.noteService.lineToItem(widget.noteId, lineIndex);
    _notifyChange(scope);
    _reload(changed: true);
  }

  Future<void> _editItem(Item item) async {
    if (await ItemEditorPage.open(context, item.id) == true && mounted) {
      _reload(changed: true);
    }
  }

  /// 全部事项完成时提示关闭——这是产品的情绪终点，但不自动执行。
  Future<void> _maybeOfferClose() async {
    final scope = AppScope.of(context);
    if (!scope.noteService.allItemsDone(widget.noteId)) return;
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('这张便签的事都办完了'),
        action: SnackBarAction(
          label: '揭走',
          onPressed: () {
            scope.noteService.close(widget.noteId);
            _notifyChange(scope);
            widget.onChanged?.call();
            if (mounted) _dismiss();
          },
        ),
        duration: const Duration(seconds: 6),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final note = _note;
    if (note == null) {
      return const Scaffold(body: Center(child: Text('便签不存在')));
    }

    final lines = note.lines;
    final byLine = _itemsByLine(lines);
    final standalone =
        _items.where((i) => byLine[i.lineIndex]?.id != i.id).toList();
    final doneCount = _items.where((i) => i.isDone).length;
    final scope = AppScope.of(context);
    final database = scope.database;
    final rowCount = lines.length + standalone.length;
    final now = DateTime.now();

    final currentColor = note.color ?? 'yellow';
    final palette = SeqTokens.notePalette(currentColor);
    final embedded = widget.onDismiss != null;
    final allDone = _items.isNotEmpty && doneCount == _items.length;

    return Scaffold(
      backgroundColor: palette.editor,
      appBar: AppBar(
        backgroundColor: palette.toolbar,
        foregroundColor: palette.ink,
        scrolledUnderElevation: 0,
        shape: Border(bottom: BorderSide(color: palette.border)),
        automaticallyImplyLeading: !embedded,
        leading: embedded
            ? IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close, size: 19),
                onPressed: _dismiss,
              )
            : null,
        titleSpacing: embedded ? 0 : null,
        title: Text(
          note.title?.trim().isNotEmpty == true ? note.title!.trim() : '便签',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: SeqFonts.serifStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.w600,
            color: palette.ink,
            letterSpacing: -0.15,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '编辑便签',
            icon: const Icon(Icons.edit_outlined, size: 19),
            onPressed: () async {
              final saved = await Navigator.of(context).push<bool>(
                MaterialPageRoute(builder: (_) => QuickCapturePage(note: note)),
              );
              if (mounted && saved == true) _reload(changed: true);
            },
          ),
          OrganizeButton(
            noteId: widget.noteId,
            onApplied: () => _reload(changed: true),
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            icon: const Icon(Icons.more_horiz, size: 20),
            onSelected: (value) {
              final scope = AppScope.of(context);
              if (value == 'pin') {
                scope.notes.update(note.copyWith(pinned: !note.pinned));
                _notifyChange(scope);
                _reload(changed: true);
                return;
              }
              final messenger = ScaffoldMessenger.maybeOf(context);
              final service = scope.noteService;
              if (value == 'close') {
                service.close(widget.noteId);
                messenger
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: const Text('已揭走归档'),
                      action: SnackBarAction(
                        label: '撤销',
                        onPressed: () {
                          service.reopen(widget.noteId);
                          _notifyChange(scope);
                          widget.onChanged?.call();
                        },
                      ),
                    ),
                  );
              } else if (value == 'trash') {
                service.trash(widget.noteId);
                messenger
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      content: const Text('已移入回收站'),
                      action: SnackBarAction(
                        label: '撤销',
                        onPressed: () {
                          service.restore(widget.noteId);
                          _notifyChange(scope);
                          widget.onChanged?.call();
                        },
                      ),
                    ),
                  );
              }
              _notifyChange(scope);
              widget.onChanged?.call();
              _dismiss();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'pin',
                child: Text(note.pinned ? '取消置顶' : '置顶便签'),
              ),
              const PopupMenuItem(value: 'close', child: Text('揭走（办完收起）')),
              const PopupMenuItem(value: 'trash', child: Text('删除')),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(32),
          child: Padding(
            padding: EdgeInsets.fromLTRB(embedded ? 48 : 16, 0, 16, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in SeqTokens.noteColors.entries) ...[
                    _ColorSwatchDot(
                      color: entry.value,
                      selected: currentColor == entry.key,
                      borderColor: SeqTokens.notePalette(entry.key).border,
                      ringColor: SeqTokens.notePalette(entry.key).ink,
                      tooltip: '底色：${_colorLabels[entry.key] ?? entry.key}',
                      onTap: () => _setColor(entry.key),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
              itemCount: rowCount,
              itemBuilder: (context, index) {
                final extra = index >= lines.length;
                final item =
                    extra ? standalone[index - lines.length] : byLine[index];
                return ItemRow(
                  text: item?.title ?? lines[index],
                  isItem: item != null,
                  isDone: item?.isDone ?? false,
                  inkColor: palette.ink,
                  mutedColor: palette.muted,
                  dueLabel: item?.dueAt == null
                      ? null
                      : formatDue(item!.dueAt!, now),
                  hoverColor: palette.card.withValues(alpha: 0.48),
                  onToggle: item == null ? null : () => _toggle(item),
                  onEdit: item == null ? null : () => _editItem(item),
                  onConvert: extra || item != null || lines[index].trim().isEmpty
                      ? null
                      : () => _convert(index),
                );
              },
            ),
          ),
          if (database != null || _items.isNotEmpty)
            Container(
              decoration: BoxDecoration(
                color: palette.toolbar.withValues(alpha: 0.72),
                border: Border(top: BorderSide(color: palette.border)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (database != null)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 220),
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                          child: Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme:
                                  Theme.of(context).colorScheme.copyWith(
                                        primary: palette.ink,
                                        onSurface: palette.ink,
                                        outline: palette.border,
                                      ),
                              textTheme: Theme.of(context).textTheme.copyWith(
                                    bodySmall: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(color: palette.muted),
                                  ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                AttachmentPanel(
                                  database: database,
                                  noteId: note.id,
                                  enabled: !scope.restoring,
                                ),
                                MeetingPanel(
                                  database: database,
                                  noteId: note.id,
                                  noteService: scope.noteService,
                                  enabled: !scope.restoring,
                                  onChanged: () => _reload(changed: true),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (_items.isNotEmpty)
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          database != null ? 6 : 12,
                          16,
                          14,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(3),
                                child: LinearProgressIndicator(
                                  value: doneCount / _items.length,
                                  minHeight: 4,
                                  backgroundColor:
                                      palette.ink.withValues(alpha: 0.14),
                                  color: palette.ink.withValues(alpha: 0.78),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              allDone
                                  ? '都办完了 · 可以揭走了'
                                  : '$doneCount / ${_items.length} 完成',
                              style: SeqFonts.monoStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: palette.muted,
                              ),
                            ),
                            if (allDone) ...[
                              const SizedBox(width: 10),
                              FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: palette.ink,
                                  foregroundColor: palette.editor,
                                  minimumSize: const Size(0, 32),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                                onPressed: () {
                                  final scope = AppScope.of(context);
                                  scope.noteService.close(widget.noteId);
                                  _notifyChange(scope);
                                  widget.onChanged?.call();
                                  _dismiss();
                                },
                                child: const Text('揭走这张'),
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ColorSwatchDot extends StatelessWidget {
  const _ColorSwatchDot({
    required this.color,
    required this.selected,
    required this.borderColor,
    required this.ringColor,
    required this.tooltip,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final Color borderColor;
  final Color ringColor;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? ringColor : borderColor,
                width: selected ? 1.5 : 1,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: ringColor.withValues(alpha: 0.25),
                        spreadRadius: 2,
                      ),
                    ]
                  : const [],
            ),
          ),
        ),
      );
}
