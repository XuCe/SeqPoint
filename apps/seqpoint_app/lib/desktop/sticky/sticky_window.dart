import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:window_manager/window_manager.dart';

import '../../app/app_scope.dart';
import '../../shared/item_editor_page.dart';
import '../../shared/organize_button.dart';
import '../../shared/note_search.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';
import 'item_row.dart';
import 'note_editor.dart';
import 'note_media_bar.dart';
import 'sticky_shortcuts.dart';

/// 桌面便签窗：贴在屏幕上的那张纸。
///
/// 形态：小窗、可拖动、大小与位置记忆、可选置顶、可多开、可选底色。
/// 右上角三个入口：✨ 整理、置顶、关闭。底部显示完成进度与提醒时间。
class StickyWindow extends StatefulWidget {
  const StickyWindow({super.key, required this.noteId, this.onClose});

  final String noteId;
  final VoidCallback? onClose;

  @override
  State<StickyWindow> createState() => _StickyWindowState();
}

class _StickyWindowState extends State<StickyWindow> with WindowListener {
  Note? _note;
  List<Item> _items = const [];
  bool _pinned = false;
  bool _pinning = false;
  bool? _toolsVisible; // 首次点击前不装配附件控件。

  void _activateTools() => setState(() => _toolsVisible = true);

  @override
  void onWindowBlur() {
    if (mounted && _toolsVisible == true) setState(() => _toolsVisible = false);
  }

  int _currentRow = 0;

  Future<void> _search() async {
    await openNoteSearch(context);
    if (mounted) _reload();
  }

  void _activateCurrent({bool complete = false}) {
    final note = _note;
    if (note == null) return;
    final byLine = _itemsByLine(note.lines);
    final rows = [
      for (var i = 0; i < note.lines.length; i++) byLine[i],
      ..._items.where((i) => byLine[i.lineIndex]?.id != i.id),
    ];
    if (_currentRow >= rows.length) return;
    final item = rows[_currentRow];
    if (item != null) {
      if (!complete || !item.isDone) _toggle(item);
    } else if (!complete && note.lines[_currentRow].trim().isNotEmpty) {
      _convert(_currentRow);
    }
  }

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
      _reload();
    } catch (_) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('切换底色失败，请重试。')));
    }
  }

  void _archive() {
    try {
      final scope = AppScope.of(context);
      scope.noteService.close(widget.noteId);
      _notifyChange(scope);
      _reload();
      widget.onClose?.call();
    } catch (_) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('归档失败，请重试。')));
    }
  }

  void _trash() {
    try {
      final scope = AppScope.of(context);
      scope.noteService.trash(widget.noteId);
      _notifyChange(scope);
      _reload();
      widget.onClose?.call();
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('移入回收站失败，请重试。')));
    }
  }

  Future<void> _togglePin() async {
    final windows = AppScope.of(context).windows;
    if (windows == null || _pinning) return;
    setState(() => _pinning = true);
    try {
      await windows.setAlwaysOnTop(!_pinned);
      if (mounted) setState(() => _pinned = !_pinned);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('置顶设置失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _pinning = false);
    }
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowFocus() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  void _reload() {
    final scope = AppScope.of(context);
    setState(() {
      _note = scope.notes.byId(widget.noteId);
      _items = scope.items.byNote(widget.noteId);
    });
  }

  /// 行号 → 事项，用于把勾选状态回显到便签正文那一行。
  Map<int, Item> _itemsByLine(List<String> lines) => Note.itemsByLine(lines, _items);

  void _toggle(Item item) {
    final scope = AppScope.of(context);
    final res = scope.noteService.toggleItemWithRollover(item.id);
    _notifyChange(scope);
    _reload();
    final next = res.nextRecurring;
    if (next != null && next.dueAt != null && mounted) {
      final d = next.dueAt!.toLocal();
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(content: Text('已自动生成下一期：${d.month}/${d.day}')),
        );
    }
  }

  void _restoreNote() {
    final note = _note;
    if (note == null) return;
    final scope = AppScope.of(context);
    try {
      if (note.isDeleted) {
        scope.noteService.restore(note.id);
      } else if (note.isClosed) {
        scope.noteService.reopen(note.id);
      }
      _notifyChange(scope);
      _reload();
    } catch (_) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('恢复失败，请重试。')));
    }
  }

  void _convert(int lineIndex) {
    final scope = AppScope.of(context);
    scope.noteService.lineToItem(widget.noteId, lineIndex);
    _notifyChange(scope);
    _reload();
  }

  Future<void> _newNote() async {
    final windows = AppScope.of(context).windows;
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const NoteEditor()),
    );
    if (id == null || !mounted) return;
    try {
      await windows?.openSticky(id);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('便签已保存，可从便签墙打开。')),
        );
      }
    }
  }

  Future<void> _edit() async {
    await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => NoteEditor(noteId: widget.noteId)),
    );
    if (mounted) _reload();
  }

  Future<void> _editItem(Item item) async {
    await ItemEditorPage.open(context, item.id);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final note = _note;
    if (note == null) {
      return const Scaffold(
        backgroundColor: Color(0xFFFFF7D1),
        body: Center(child: Text('便签不存在')),
      );
    }

    final lines = note.lines;
    final byLine = _itemsByLine(lines);
    final standalone = _items
        .where((i) => byLine[i.lineIndex]?.id != i.id)
        .toList();
    final doneCount = _items.where((i) => i.isDone).length;
    final palette = SeqTokens.notePalette(note.color);
    final scope = AppScope.of(context);
    final readonlyBanner = note.isDeleted || note.isClosed;

    final view = Scaffold(
      backgroundColor: palette.editor,
      bottomNavigationBar: _toolsVisible == null ? null : Visibility(visible: _toolsVisible!, maintainState: true, child: NoteMediaBar(
              noteId: widget.noteId,
              inkColor: palette.ink,
              borderColor: palette.border,
              onChanged: () {
                _notifyChange(scope);
                _reload();
              }, leading: [
                _TitleAction(icon: Icons.edit_outlined, tooltip: '编辑便签', color: palette.muted, onPressed: _edit),
                OrganizeButton(noteId: widget.noteId, onApplied: () {
                  _notifyChange(scope);
                  _reload();
                }, compact: true),
                _TitleAction(icon: _pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  tooltip: _pinned ? '取消置顶' : '置顶',
                  color: palette.muted,
                  onPressed: _pinning || scope.windows == null ? null : _togglePin),
              ],
            )),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_toolsVisible != true)
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => windowManager.startDragging(),
                      child: Padding(
                        padding: const EdgeInsets.only(left: 14, right: 6),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: note.title?.isNotEmpty == true
                              ? Text(
                                  note.title!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: SeqFonts.serifStyle(
                                    fontSize: 12.5,
                                    letterSpacing: 0.2,
                                    color: palette.muted,
                                    fontWeight: FontWeight.w600,
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    _TitleAction(
                      icon: Icons.close,
                      tooltip: '关闭窗口',
                      color: palette.muted,
                      onPressed: widget.onClose,
                    ),
                ],
              ),
            ),
          if (_toolsVisible != null) Visibility(visible: _toolsVisible!, maintainState: true, child: _TitleBar(
            title: note.title ?? '',
            palette: palette,
            currentColor: note.color ?? 'yellow',
            onSelectColor: _setColor,
            onNew: _newNote,
            onArchive: _archive,
            onTrash: _trash,
            onClose: widget.onClose,
          )),
          if (readonlyBanner)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: palette.toolbar,
                border: Border(bottom: BorderSide(color: palette.border)),
              ),
              child: Row(
                children: [
                  Icon(
                    note.isDeleted ? Icons.delete_outline : Icons.archive_outlined,
                    size: 15,
                    color: palette.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      note.isDeleted ? '此便签已在回收站中（只读）' : '此便签已揭走归档（只读）',
                      style: TextStyle(fontSize: 12, color: palette.muted),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: palette.ink,
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    ),
                    onPressed: _restoreNote,
                    child: Text(note.isDeleted ? '恢复' : '重新贴回'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
              itemCount: lines.length + standalone.length,
              itemBuilder: (context, index) {
                final extra = index >= lines.length;
                final item = extra
                    ? standalone[index - lines.length]
                    : byLine[index];
                final dueLabel = item?.dueAt == null
                    ? null
                    : formatDue(item!.dueAt!, DateTime.now());
                final rowText = item == null
                    ? lines[index]
                    : '${item.isImportant ? '★ ' : ''}${item.title}';
                return ItemRow(
                  onFocusChange: (focused) {
                    if (focused) _currentRow = index;
                  },
                  text: rowText,
                  isItem: item != null,
                  isDone: item?.isDone ?? false,
                  dueLabel: dueLabel,
                  inkColor: palette.ink,
                  mutedColor: palette.muted,
                  hoverColor: palette.card.withValues(alpha: 0.5),
                  onToggle: item == null || readonlyBanner
                      ? null
                      : () {
                          _currentRow = index;
                          _toggle(item);
                        },
                  onEdit: item == null || readonlyBanner ? null : () => _editItem(item),
                  onConvert:
                      readonlyBanner || _toolsVisible != true || extra || item != null || lines[index].trim().isEmpty
                      ? null
                      : () {
                          _currentRow = index;
                          _convert(index);
                        },
                );
              },
            ),
          ),
          if (_items.isNotEmpty)
            _FooterBar(done: doneCount, total: _items.length, color: palette.muted),
        ],
      ),
    );
    return Focus(canRequestFocus: false, onKeyEvent: (_, event) {
      if (_toolsVisible != true && event is KeyDownEvent) _activateTools();
      return KeyEventResult.ignored;
    },
      child: StickyShortcuts(
      actions: {
        StickyIntent.toggleItem: () => _activateCurrent(),
        StickyIntent.complete: () => _activateCurrent(complete: true),
        StickyIntent.pin: _togglePin,
        StickyIntent.close: _archive,
        StickyIntent.search: _search,
        if (widget.onClose case final close?) StickyIntent.dismiss: close,
      },
        child: Semantics(onTap: _toolsVisible == true ? null : _activateTools,
          child: Listener(behavior: HitTestBehavior.opaque,
            onPointerUp: _toolsVisible == true ? null : (_) => _activateTools(),
            child: view)),
      ),
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar({
    required this.title,
    required this.palette,
    required this.currentColor,
    required this.onSelectColor,
    required this.onNew,
    required this.onArchive,
    required this.onTrash,
    this.onClose,
  });

  final String title;
  final SeqNotePalette palette;
  final String currentColor;
  final ValueChanged<String> onSelectColor;
  final VoidCallback onNew;
  final VoidCallback onArchive;
  final VoidCallback onTrash;
  final VoidCallback? onClose;

  static const _colorLabels = <String, String>{
    'yellow': '黄色',
    'blue': '蓝色',
    'green': '绿色',
    'pink': '粉色',
    'gray': '灰色',
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: palette.toolbar,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: Row(
        children: [
          _TitleAction(icon: Icons.add, tooltip: '新建便签', color: palette.muted, onPressed: onNew),
          Expanded(child: GestureDetector(behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startDragging(),
            child: SizedBox.expand(child: Align(alignment: Alignment.centerLeft, child: Text(
              title,
              style: SeqFonts.serifStyle(
                fontSize: 12.5,
                letterSpacing: 0.2,
                color: palette.ink,
                fontWeight: FontWeight.w600,
              ),
              overflow: TextOverflow.ellipsis,
            ))))),
          PopupMenuButton<String>(
            tooltip: '更多操作',
            icon: Icon(Icons.more_horiz, size: 18, color: palette.muted),
            padding: EdgeInsets.zero,
            onSelected: (action) {
              if (action.startsWith('color:')) {
                onSelectColor(action.substring(6));
              } else if (action == 'archive') {
                onArchive();
              } else {
                onTrash();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'archive', child: Text('归档')),
              const PopupMenuItem(value: 'trash', child: Text('移入回收站')),
              const PopupMenuDivider(),
              for (final entry in SeqTokens.noteColors.entries)
                PopupMenuItem(
                  value: 'color:${entry.key}',
                  child: Row(
                    children: [
                      Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: entry.value,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: currentColor == entry.key
                                ? SeqTokens.notePalette(entry.key).ink
                                : SeqTokens.notePalette(entry.key).border,
                            width: currentColor == entry.key ? 1.6 : 1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('底色：${_colorLabels[entry.key] ?? entry.key}'),
                    ],
                  ),
                ),
            ],
          ),
          _TitleAction(icon: Icons.close, tooltip: '关闭', color: palette.muted, onPressed: onClose),
        ],
      ),
    );
  }
}

class _TitleAction extends StatelessWidget {
  const _TitleAction({
    required this.icon,
    required this.tooltip,
    this.color,
    this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color? color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 15),
      color: color ?? const Color(0xFF7A6620),
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }
}

class _FooterBar extends StatelessWidget {
  const _FooterBar({required this.done, required this.total, required this.color});

  final int done;
  final int total;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final allDone = done == total;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          Text(
            allDone ? '全部完成 · 可以关闭了' : '$done / $total 完成',
            style: SeqFonts.monoStyle(fontSize: 11.5, color: color),
          ),
        ],
      ),
    );
  }
}
