import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../app/app_scope.dart';
import '../../shared/item_editor_page.dart';
import '../../shared/item_tile.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';

enum _ItemsFilterTab { todo, suspended, done, all }

/// 跨便签的事项，按时间分组：逾期 / 今天 / 明天 / 本周 / 以后 / 没定时间 / 已挂起 / 已完成。
class ItemsView extends StatefulWidget {
  const ItemsView({
    super.key,
    this.onChanged,
    this.tagId,
    this.onClearTag,
    this.initialQuery,
    this.queryToken = 0,
    this.revision = 0,
    this.showHeader = true,
    this.padding = const EdgeInsets.fromLTRB(40, 30, 40, 28),
  });

  final VoidCallback? onChanged;
  final String? tagId;
  final VoidCallback? onClearTag;
  final String? initialQuery;
  final int queryToken;
  final int revision;
  final bool showHeader;
  final EdgeInsets padding;

  @override
  State<ItemsView> createState() => _ItemsViewState();
}

class _ItemsViewState extends State<ItemsView> {
  final _keyword = TextEditingController();
  _ItemsFilterTab _tab = _ItemsFilterTab.todo;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _keyword.text = widget.initialQuery!;
    }
  }

  @override
  void didUpdateWidget(ItemsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.initialQuery != oldWidget.initialQuery ||
            widget.queryToken != oldWidget.queryToken) &&
        widget.initialQuery != null &&
        widget.initialQuery != _keyword.text) {
      _keyword.text = widget.initialQuery!;
    }
    if (widget.tagId != oldWidget.tagId) {
      setState(() {});
    }
  }

  Future<void> _createItem() async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => const _NewItemDialog(),
    );
    if (title == null || title.isEmpty || !mounted) return;
    final scope = AppScope.of(context);
    final now = DateTime.now();
    final parsedSyntax = const SyntaxParser().parse(title);
    final parsedTime = parsedSyntax.cleanTitle.isEmpty
        ? null
        : const TimeParser().parse(parsedSyntax.cleanTitle, now);
    final cleanTitle = polishTaskTitle(
      parsedSyntax.cleanTitle,
      matchedTimeText: parsedTime?.matchedText,
    );
    final finalTitle = cleanTitle.isEmpty ? title : cleanTitle;
    final item = scope.items.insert(
      Item(
        id: newId(),
        title: finalTitle,
        status: ItemStatus.todo,
        priority: switch (parsedSyntax.priorityName) {
          'p0' => Priority.p0,
          'p1' => Priority.p1,
          'p2' => Priority.p2,
          'p3' => Priority.p3,
          _ => Priority.p4,
        },
        source: ItemSource.manual,
        dueAt: parsedTime?.dateTime,
        recurrence: parsedTime?.recurrence,
        alarmOverride: parsedSyntax.alarmOverride,
        createdAt: now,
        updatedAt: now,
      ),
    );
    if (widget.tagId != null) {
      scope.items.addTag(item.id, widget.tagId!);
    }
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _changed();
  }

  void _deleteWithUndo(Item item) {
    final scope = AppScope.of(context);
    scope.items.softDelete(item.id);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    _changed();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已删除“${item.title}”'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              final latest = scope.items.byId(item.id);
              if (latest != null) {
                scope.items.update(latest.copyWith(clearDeletedAt: true));
                unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
                scope.sync?.requestSync();
                if (mounted) _changed();
              }
            },
          ),
        ),
      );
  }

  @override
  void dispose() {
    _keyword.dispose();
    super.dispose();
  }

  void _changed() {
    setState(() {});
    widget.onChanged?.call();
  }

  static String _group(Item item, DateTime now) {
    if (item.isDone) return '已完成';
    if (item.isSuspendedAt(now)) return '已挂起';
    final due = item.dueAt?.toLocal();
    if (due == null) return '没定时间';
    if (item.isOverdue(now)) return '逾期';
    final today = DateTime(now.year, now.month, now.day);
    final days = DateTime(due.year, due.month, due.day).difference(today).inDays;
    if (days == 0) return '今天';
    if (days == 1) return '明天';
    if (days < 8 - now.weekday) return '本周';
    return '以后';
  }

  static const _order = [
    '逾期',
    '今天',
    '明天',
    '本周',
    '以后',
    '没定时间',
    '已挂起',
    '已完成',
  ];

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final now = DateTime.now();
    final parsed = SmartQueryParser.parse(_keyword.text, now);

    List<Item> items;
    if (parsed.hasStructuredFilters) {
      final statusForQuery = parsed.status ??
          switch (_tab) {
            _ItemsFilterTab.todo || _ItemsFilterTab.suspended => ItemStatus.todo,
            _ItemsFilterTab.done => ItemStatus.done,
            _ItemsFilterTab.all => null,
          };
      final rawItems = scope.items.listItems(
        status: statusForQuery,
        limit: -1,
        includeSuspended: true,
        now: now,
      );
      final tagNamesByItem = <String, List<String>>{};
      if (parsed.tags.isNotEmpty) {
        final db = scope.database;
        if (db != null) {
          final tagNameMap = {
            for (final t in scope.tags.all()) t.id: t.name,
          };
          for (final row in db.raw.select('SELECT item_id, tag_id FROM item_tags')) {
            final name = tagNameMap[row['tag_id'] as String];
            if (name != null) {
              (tagNamesByItem[row['item_id'] as String] ??= []).add(name);
            }
          }
        } else {
          for (final item in rawItems) {
            tagNamesByItem[item.id] = [
              for (final id in scope.items.tagIdsOf(item.id))
                if (scope.tags.byId(id) case final t?) t.name,
            ];
          }
        }
      }
      items = SmartQueryParser.filterItems(
        rawItems,
        parsed,
        itemTagNames: tagNamesByItem,
        now: now,
      );
      if (!parsed.suspendedOnly && _tab == _ItemsFilterTab.suspended) {
        items = items.where((i) => i.isSuspendedAt(now)).toList();
      } else if (!parsed.suspendedOnly &&
          parsed.status == null &&
          _tab == _ItemsFilterTab.todo) {
        items = items.where((i) => !i.isSuspendedAt(now)).toList();
      }
    } else {
      items = switch (_tab) {
        _ItemsFilterTab.todo => scope.items.listItems(
            titleKeyword: _keyword.text,
            status: ItemStatus.todo,
            includeSuspended: false,
            now: now,
          ),
        _ItemsFilterTab.suspended => scope.items.listItems(
            titleKeyword: _keyword.text,
            status: ItemStatus.todo,
            suspendedOnly: true,
            now: now,
          ),
        _ItemsFilterTab.done => scope.items.listItems(
            titleKeyword: _keyword.text,
            status: ItemStatus.done,
            now: now,
          ),
        _ItemsFilterTab.all => scope.items.listItems(
            titleKeyword: _keyword.text,
            status: null,
            includeSuspended: true,
            now: now,
          ),
      };
    }

    final tagId = widget.tagId;
    final tag = tagId == null ? null : scope.tags.byId(tagId);
    if (tagId != null) {
      final ids = scope.items.byTag(tagId).map((i) => i.id).toSet();
      items = items.where((i) => ids.contains(i.id)).toList();
    }
    final groups = <String, List<Item>>{};
    for (final item in items) {
      groups.putIfAbsent(_group(item, now), () => []).add(item);
    }
    for (final list in groups.values) {
      list.sort((a, b) {
        final ad = a.dueAt, bd = b.dueAt;
        if (ad == null || bd == null) return b.createdAt.compareTo(a.createdAt);
        return ad.compareTo(bd);
      });
    }

    return Padding(
      padding: widget.padding,
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.showHeader) ...[
                SeqPageHeader(
                  title: tag == null ? '事项' : '#${tag.name}',
                  subtitle: tag == null ? '所有便签里拆出来的事，按时间排好。' : '带这个标签的事项',
                  trailing: FilledButton.icon(
                    onPressed: _createItem,
                    style: FilledButton.styleFrom(
                      backgroundColor: SeqTokens.ink,
                      foregroundColor: SeqTokens.paper,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('新建事项'),
                  ),
                ),
                const SizedBox(height: 18),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final (tab, label) in const [
                    (_ItemsFilterTab.todo, '待办'),
                    (_ItemsFilterTab.suspended, '已挂起'),
                    (_ItemsFilterTab.done, '已完成'),
                    (_ItemsFilterTab.all, '全部'),
                  ])
                    FilterPill(
                      label: label,
                      selected: _tab == tab,
                      onTap: () => setState(() => _tab = tab),
                    ),
                  if (tag != null)
                    InputChip(
                      label: Text('#${tag.name}'),
                      onDeleted: widget.onClearTag,
                      deleteButtonTooltipMessage: '清除标签筛选',
                      backgroundColor: SeqTokens.accentSoft,
                      side: BorderSide.none,
                    ),
                  SizedBox(
                    width: 260,
                    height: 38,
                    child: TextField(
                      controller: _keyword,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: '搜索标题，或试试“下周 重要”',
                        isDense: true,
                        filled: true,
                        fillColor: SeqTokens.raised,
                        prefixIcon: const Icon(Icons.search, size: 18),
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: SeqTokens.line),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: SeqTokens.line),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(
                            color: SeqTokens.accentRing,
                            width: 1.4,
                          ),
                        ),
                        suffixIcon: _keyword.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '清除关键词',
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () => setState(_keyword.clear),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
              if (parsed.hasStructuredFilters) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: SeqTokens.accentSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: SeqTokens.accentRing.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.filter_alt_outlined,
                        size: 15,
                        color: SeqTokens.accentInk,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '已解析筛选条件：${parsed.summary}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: SeqTokens.accentInk,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          foregroundColor: SeqTokens.accentInk,
                        ),
                        onPressed: () => setState(_keyword.clear),
                        child: const Text('清除'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: items.isEmpty
                    ? _empty(context)
                    : ListView(
                        padding: EdgeInsets.zero,
                        children: [
                          for (final name in _order)
                            if (groups[name] case final list?) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
                                child: Row(
                                  children: [
                                    Text(
                                      name,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: name == '逾期'
                                            ? SeqTokens.dangerInk
                                            : SeqTokens.inkSoft,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      '${list.length}',
                                      style: SeqFonts.monoStyle(
                                        fontSize: 11.5,
                                        color: SeqTokens.inkMuted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              for (final item in list) _tile(context, item, now),
                            ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, Item item, DateTime now) {
    final scope = AppScope.of(context);
    final noteId = item.noteId;
    return ItemTile(
      item: item,
      now: now,
      sourceNoteTitle: noteId == null ? null : scope.notes.byId(noteId)?.title,
      tagNames: [
        for (final id in scope.items.tagIdsOf(item.id))
          if (scope.tags.byId(id) case final tag?) tag.name,
      ],
      onTap: () async {
        if (await ItemEditorPage.open(context, item.id) == true && mounted) {
          _changed();
        }
      },
      onToggle: () {
        final scope = AppScope.of(context);
        final res = scope.noteService.toggleItemWithRollover(item.id);
        unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
        scope.sync?.requestSync();
        _changed();
        final next = res.nextRecurring;
        if (next != null && next.dueAt != null && mounted) {
          final d = next.dueAt!.toLocal();
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text('已自动生成下一期：${d.month}/${d.day}')),
            );
        }
      },
      onDelete: () => _deleteWithUndo(item),
      onToggleImportant: () {
        final scope = AppScope.of(context);
        scope.items.update(item.copyWith(
          priority: item.isImportant ? Priority.p4 : Priority.p1,
          updatedAt: DateTime.now(),
        ));
        unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
        scope.sync?.requestSync();
        _changed();
      },
      onToggleSuspend: () {
        final scope = AppScope.of(context);
        if (item.isSuspendedAt(now)) {
          scope.noteService.resumeItem(item.id);
        } else {
          final tomorrow9 = DateTime(now.year, now.month, now.day + 1, 9).toUtc();
          scope.noteService.suspendItem(item.id, untilUtc: tomorrow9);
        }
        unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
        scope.sync?.requestSync();
        _changed();
      },
      sourceNoteId: noteId,
    );
  }

  Widget _empty(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.checklist_rounded,
              size: 28,
              color: SeqTokens.inkFaint,
            ),
            const SizedBox(height: 10),
            Text(
              _keyword.text.trim().isNotEmpty || widget.tagId != null
                  ? '没有匹配的事项。'
                  : switch (_tab) {
                      _ItemsFilterTab.todo => '没有待办事项。',
                      _ItemsFilterTab.suspended => '没有已挂起的事项。',
                      _ItemsFilterTab.done => '没有已完成事项。',
                      _ItemsFilterTab.all => '没有事项。',
                    },
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      );
}

class _NewItemDialog extends StatefulWidget {
  const _NewItemDialog();

  @override
  State<_NewItemDialog> createState() => _NewItemDialogState();
}

class _NewItemDialogState extends State<_NewItemDialog> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('新建事项'),
        content: TextField(
          controller: _ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '如：明天 9 点交周报 !重要',
          ),
          onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
            child: const Text('创建'),
          ),
        ],
      );
}
