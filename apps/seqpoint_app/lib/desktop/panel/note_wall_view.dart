import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../app/app_scope.dart';
import '../sticky/note_editor.dart';
import '../../shared/note_card.dart';
import '../../shared/open_note.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';

/// 便签筛选：全部 / 待整理（还没拆出事项）/ 进行中 / 可揭走（事项全部完成）。
enum NoteFilter { all, unorganized, inProgress, done }

extension NoteFilterLabel on NoteFilter {
  String get label => switch (this) {
        NoteFilter.all => '全部',
        NoteFilter.unorganized => '待整理',
        NoteFilter.inProgress => '进行中',
        NoteFilter.done => '可揭走',
      };

  bool matches(WallNote n) => switch (this) {
        NoteFilter.all => true,
        NoteFilter.unorganized => n.total == 0,
        NoteFilter.inProgress => n.total > 0 && n.done < n.total,
        NoteFilter.done => n.total > 0 && n.done == n.total,
      };
}

/// 便签墙：活跃便签的缩略卡片，可按状态筛选，办完的直接揭走。
class NoteWallView extends StatefulWidget {
  const NoteWallView({
    super.key,
    this.revision = 0,
    this.selectedNoteId,
    this.onChanged,
  });

  final int revision;
  final String? selectedNoteId;
  final VoidCallback? onChanged;

  @override
  State<NoteWallView> createState() => _NoteWallViewState();
}

class _NoteWallViewState extends State<NoteWallView> {
  List<WallNote> _notes = const [];
  NoteFilter _filter = NoteFilter.all;
  bool _searching = false;
  final _searchCtrl = TextEditingController();
  final _opening = <String>{};

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _createNote() async {
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const NoteEditor()),
    );
    if (id != null && mounted) {
      _reload();
      widget.onChanged?.call();
    }
  }

  void _togglePin(Note note) {
    final scope = AppScope.of(context);
    scope.notes.update(note.copyWith(pinned: !note.pinned));
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
  }

  void _changeColor(Note note, String colorKey) {
    final scope = AppScope.of(context);
    scope.notes.update(note.copyWith(color: colorKey));
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
  }

  void _trashNote(Note note) {
    final scope = AppScope.of(context);
    final service = scope.noteService;
    service.trash(note.id);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('已移入回收站'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            service.restore(note.id);
            unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
            scope.sync?.requestSync();
            if (mounted) {
              _reload();
              widget.onChanged?.call();
            }
          },
        ),
      ));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  @override
  void didUpdateWidget(NoteWallView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _reload();
  }

  void _reload() {
    final wall = AppScope.of(context).notes.activeWithProgress();
    setState(() => _notes = [for (var i = 0; i < wall.length; i++) wall[i]]);
  }

  Future<void> _open(Note note) async {
    if (!_opening.add(note.id)) return;
    try {
      await openNote(context, note.id);
      if (mounted) _reload();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('打开便签失败，请重试。已保存的内容仍在。')),
      );
    } finally {
      _opening.remove(note.id);
    }
  }

  void _peel(Note note) {
    final scope = AppScope.of(context);
    final service = scope.noteService;
    service.close(note.id);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _reload();
    widget.onChanged?.call();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('揭走了，在"已关闭"里能找回'),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            service.reopen(note.id);
            unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
            scope.sync?.requestSync();
            if (mounted) {
              _reload();
              widget.onChanged?.call();
            }
          },
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final kw = _searchCtrl.text.trim().toLowerCase();
    final matchedNotes = kw.isEmpty
        ? _notes
        : _notes.where((entry) {
            final t = (entry.note.title ?? '').toLowerCase();
            final body = entry.note.rawContent.toLowerCase();
            return t.contains(kw) || body.contains(kw);
          }).toList();
    final visible = matchedNotes.where(_filter.matches).toList();
    final counts = {
      for (final f in NoteFilter.values) f: matchedNotes.where(f.matches).length,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 32, 36, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SeqPageHeader(
            title: '便签',
            subtitle: _notes.isEmpty ? null : '${_notes.length} 张贴在墙上',
            trailing: Wrap(
              spacing: 8,
              children: [
                IconButton(
                  tooltip: _searching ? '收起搜索' : '搜索便签',
                  icon: Icon(_searching ? Icons.search_off : Icons.search),
                  onPressed: () => setState(() {
                    _searching = !_searching;
                    if (!_searching) _searchCtrl.clear();
                  }),
                ),
                FilledButton.icon(
                  onPressed: _createNote,
                  style: FilledButton.styleFrom(
                    backgroundColor: SeqTokens.ink,
                    foregroundColor: SeqTokens.paper,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('新建便签'),
                ),
              ],
            ),
          ),
          if (_searching) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: 320,
              child: TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '搜索便签标题或正文',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _searchCtrl.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () => setState(_searchCtrl.clear),
                        ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in NoteFilter.values)
                FilterPill(
                  label: f.label,
                  count: counts[f],
                  selected: _filter == f,
                  onTap: () => setState(() => _filter = f),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: visible.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.sticky_note_2_outlined,
                          size: 30,
                          color: SeqTokens.inkFaint,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          _notes.isEmpty
                              ? '还没有便签。点左上角“记一笔”。'
                              : '这一栏是空的。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.only(bottom: 32, top: 4),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 280,
                      crossAxisSpacing: 18,
                      mainAxisSpacing: 18,
                      childAspectRatio: 0.94,
                    ),
                    itemCount: visible.length,
                    itemBuilder: (context, i) {
                      final entry = visible[i];
                      return NoteCard(
                        note: entry.note,
                        doneCount: entry.done,
                        totalCount: entry.total,
                        selected: entry.note.id == widget.selectedNoteId,
                        onTap: () => _open(entry.note),
                        onPeel: () => _peel(entry.note),
                        onTogglePin: () => _togglePin(entry.note),
                        onTrash: () => _trashNote(entry.note),
                        onChangeColor: (c) => _changeColor(entry.note, c),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
