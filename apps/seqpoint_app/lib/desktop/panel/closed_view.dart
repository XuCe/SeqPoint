import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../app/app_scope.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';

/// 已关闭：揭走的便签与回收站合在一处，分两栏切换。
class ClosedView extends StatefulWidget {
  const ClosedView({super.key, this.onChanged, this.revision = 0, this.initialTrash = false,
    this.padding = const EdgeInsets.fromLTRB(40, 30, 40, 28), this.showHeader = true});

  final VoidCallback? onChanged;
  final int revision;
  final bool initialTrash;
  final EdgeInsets padding;
  final bool showHeader;

  @override
  State<ClosedView> createState() => _ClosedViewState();
}

class _ClosedViewState extends State<ClosedView> {
  late bool _trash = widget.initialTrash;
  final _keyword = TextEditingController();
  List<Note> _closed = const [];
  List<Note> _trashed = const [];

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  Future<void> _previewNote(Note note) async {
    final title = note.title?.trim().isNotEmpty == true
        ? note.title!.trim()
        : '便签预览';
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 360),
          child: SingleChildScrollView(
            child: SelectableText(
              note.rawContent.isEmpty ? '（空便签）' : note.rawContent,
              style: const TextStyle(fontSize: 14, height: 1.6),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _purgeOne(Note note) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('彻底删除此便签？'),
        content: const Text('彻底删除后将无法恢复，请确认。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SeqTokens.dangerInk),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('彻底删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final scope = AppScope.of(context);
    scope.notes.purgeByIds([note.id]);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
  }

  Future<void> _emptyTrash() async {
    if (_trashed.isEmpty) return;
    final snapshotIds = _trashed.map((n) => n.id).toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('清空回收站（${snapshotIds.length} 条）？'),
        content: const Text('清空后所有回收站便签将永久删除，无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: SeqTokens.dangerInk),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('清空回收站'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final scope = AppScope.of(context);
    // 仅清理确认弹窗快照中的 ID，避免误删确认期间其他窗口/同步刚软删的新便签。
    scope.notes.purgeByIds(snapshotIds);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  @override
  void didUpdateWidget(ClosedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _reload();
  }

  void _reload() {
    final notes = AppScope.of(context).notes;
    setState(() {
      _closed = notes.closed();
      _trashed = notes.trashed();
    });
  }

  void _act(void Function(NoteService) action, String message, {void Function(NoteService)? undo}) {
    final scope = AppScope.of(context);
    final service = scope.noteService;
    action(service);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        action: undo == null ? null : SnackBarAction(label: '撤销', onPressed: () {
          undo(service);
          unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
          scope.sync?.requestSync();
          if (mounted) {
            _reload();
            widget.onChanged?.call();
          }
        }),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final kw = _keyword.text.trim().toLowerCase();
    final source = _trash ? _trashed : _closed;
    final notes = kw.isEmpty
        ? source
        : source.where((n) {
            final t = (n.title ?? '').toLowerCase();
            final b = n.rawContent.toLowerCase();
            return t.contains(kw) || b.contains(kw);
          }).toList();
    return ListView(
      padding: widget.padding,
      children: [
        if (widget.showHeader) ...[
          const SeqPageHeader(title: '已关闭', subtitle: '揭走的便签留在这里，随时可以重新打开。'),
          const SizedBox(height: 18),
        ],
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilterPill(label: '已揭走', count: _closed.length, selected: !_trash,
              onTap: () {
                _trash = false;
                _reload();
              }),
          FilterPill(label: '回收站', count: _trashed.length, selected: _trash,
              onTap: () {
                _trash = true;
                _reload();
              }),
          SizedBox(
            width: 210,
            height: 36,
            child: TextField(
              controller: _keyword,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                hintText: '搜索归档或回收站',
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 17),
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
                suffixIcon: _keyword.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清空',
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () => setState(_keyword.clear),
                      ),
              ),
            ),
          ),
          if (_trash && _trashed.isNotEmpty)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: SeqTokens.dangerInk),
              onPressed: _emptyTrash,
              icon: const Icon(Icons.delete_forever_outlined, size: 17),
              label: const Text('清空回收站'),
            ),
          if (_trash)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Text('删除 30 天后自动清除',
                  style: TextStyle(fontSize: 12.5, color: SeqTokens.inkMuted)),
            ),
        ]),
        const SizedBox(height: 14),
        if (notes.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 56),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.inventory_2_outlined, size: 28, color: SeqTokens.inkFaint),
                  const SizedBox(height: 10),
                  Text(
                    _trash ? '回收站是空的。' : '还没有揭走的便签。办完的事揭走，就会到这里。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          )
        else
          SeqCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < notes.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: SeqTokens.lineSoft),
                _ClosedRow(
                  key: ValueKey('closed-${notes[i].id}'),
                  note: notes[i],
                  trash: _trash,
                  onPreview: () => _previewNote(notes[i]),
                  onPurge: _trash ? () => _purgeOne(notes[i]) : null,
                  onRestore: () => _trash
                      ? _act((s) => s.restore(notes[i].id), '已恢复到便签',
                          undo: (s) => s.trash(notes[i].id))
                      : _act((s) => s.reopen(notes[i].id), '已重新打开',
                          undo: (s) => s.close(notes[i].id)),
                ),
              ],
            ]),
          ),
      ],
    );
  }
}

class _ClosedRow extends StatelessWidget {
  const _ClosedRow({
    super.key,
    required this.note,
    required this.trash,
    required this.onRestore,
    required this.onPreview,
    this.onPurge,
  });

  final Note note;
  final bool trash;
  final VoidCallback onRestore;
  final VoidCallback onPreview;
  final VoidCallback? onPurge;

  @override
  Widget build(BuildContext context) {
    final palette = SeqTokens.notePalette(note.color);
    final title = note.title?.trim().isNotEmpty == true
        ? note.title!
        : note.lines.firstWhere((l) => l.trim().isNotEmpty, orElse: () => '（空便签）').trim();
    final when = trash ? note.deletedAt : note.closedAt;
    return InkWell(
      onTap: onPreview,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
        child: Row(children: [
          Container(width: 14, height: 14, decoration: BoxDecoration(color: palette.card,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: palette.border))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
              if (when != null)
                Text('${trash ? '删除于' : '揭走于'} ${_formatDate(when)}',
                    style: SeqFonts.monoStyle(fontSize: 11.5, color: SeqTokens.inkMuted)),
            ]),
          ),
          TextButton(
            onPressed: onRestore,
            style: TextButton.styleFrom(foregroundColor: SeqTokens.accentInk),
            child: Text(trash ? '恢复' : '重新打开'),
          ),
          if (onPurge != null)
            TextButton(
              onPressed: onPurge,
              style: TextButton.styleFrom(foregroundColor: SeqTokens.dangerInk),
              child: const Text('彻底删除'),
            ),
        ]),
      ),
    );
  }

  static String _formatDate(DateTime t) {
    t = t.toLocal();
    return '${t.year}-${t.month.toString().padLeft(2, '0')}-'
        '${t.day.toString().padLeft(2, '0')}';
  }
}
