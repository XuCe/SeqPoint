import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../app/app_scope.dart';
import '../../settings/reminder_policy_store.dart';
import '../../shared/conflict_banner.dart';
import '../../shared/item_editor_page.dart';
import '../../shared/item_tile.dart';
import '../../shared/open_note.dart';
import '../../shared/quick_composer.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';

/// 今日视图。
///
/// 左栏：问候 → 随手记输入框 → 今天的时间线（逾期在上、"现在"指示线、
/// 今日已完成收在末尾）。右栏：待整理的便签、进行中的便签、晚间汇总。
class TodayView extends StatefulWidget {
  const TodayView({
    super.key,
    this.onChanged,
    this.revision = 0,
    this.composerFocus,
  });

  final VoidCallback? onChanged;

  /// 外部数据变化（窗口重新聚焦、右侧面板修改）时递增，触发重新读库。
  final int revision;
  final FocusNode? composerFocus;

  @override
  State<TodayView> createState() => _TodayViewState();
}

class _TodayViewState extends State<TodayView> {
  List<Item> _due = const [];
  List<Item> _overdue = const [];
  List<Item> _completed = const [];
  List<WallNote> _unorganized = const [];
  List<WallNote> _active = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  @override
  void didUpdateWidget(TodayView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) _reload();
  }

  void _reload() {
    final scope = AppScope.of(context);
    final now = DateTime.now();
    final overdue = scope.items.overdue(now);
    final overdueIds = overdue.map((i) => i.id).toSet();
    final wall = scope.notes.activeWithProgress();
    final notes = [for (var i = 0; i < wall.length && i < 64; i++) wall[i]];
    setState(() {
      // 今天到期但时刻已过的事项属于"逾期"，两个区必须互斥，
      // 否则同一件事会在页面上出现两次。
      _due = scope.items
          .dueOn(now)
          .where((i) => !overdueIds.contains(i.id))
          .toList();
      _overdue = overdue;
      _completed = scope.items.completedOn(now);
      _unorganized = notes
          .where((n) => n.total == 0 && n.note.rawContent.trim().isNotEmpty)
          .toList();
      _active = notes.where((n) => n.total > 0).toList();
    });
  }

  void _changed() {
    _reload();
    widget.onChanged?.call();
  }

  void _toggle(Item item) {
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
          SnackBar(content: Text('已生成下期事项：${d.month}/${d.day}')),
        );
    }
  }

  Future<void> _edit(Item item) async {
    if (await ItemEditorPage.open(context, item.id) == true && mounted) {
      _changed();
    }
  }

  Future<void> _open(Note note) async {
    try {
      await openNote(context, note.id);
      if (mounted) _changed();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('打开便签失败，请重试。已保存的内容仍在。')),
        );
      }
    }
  }

  void _saved(Note note, int itemCount) {
    _changed();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(
          itemCount == 0 ? '已记下，存成了一张便签' : '已记下，$itemCount 件事项排进了时间线',
        ),
        action: SnackBarAction(label: '打开', onPressed: () => _open(note)),
      ));
  }

  ItemTile _tile(
    Item item, {
    required bool first,
    required bool last,
    String? label,
  }) {
    final scope = AppScope.of(context);
    final noteId = item.noteId;
    final source = noteId == null ? null : scope.notes.byId(noteId);
    return ItemTile(
      item: item,
      timeline: true,
      first: first,
      last: last,
      timeLabel: label,
      sourceNoteTitle: source?.title,
      tagNames: [
        for (final id in scope.items.tagIdsOf(item.id))
          if (scope.tags.byId(id) case final tag?) tag.name,
      ],
      onToggle: () => _toggle(item),
      onTap: () => _edit(item),
    );
  }

  List<Widget> _timeline(DateTime now) {
    final rows = <Widget>[];
    final total = _overdue.length + _due.length;
    var index = 0;
    for (final item in _overdue) {
      final due = item.dueAt!.toLocal();
      final sameDay =
          due.year == now.year && due.month == now.month && due.day == now.day;
      rows.add(
        _tile(
          item,
          first: index == 0,
          last: index == total - 1,
          label: sameDay ? formatClock(due) : '${due.month}/${due.day}',
        ),
      );
      index++;
    }
    var markerPlaced = false;
    for (final item in _due) {
      if (!markerPlaced && item.dueAt!.isAfter(now)) {
        rows.add(NowMarker(now: now));
        markerPlaced = true;
      }
      rows.add(_tile(item, first: index == 0, last: index == total - 1));
      index++;
    }
    if (!markerPlaced && total > 0) rows.add(NowMarker(now: now));
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final remaining = _due.length + _overdue.length;

    final main = <Widget>[
      SeqPageHeader(
        eyebrow: '${now.month} 月 ${now.day} 日 ${weekdayName(now)}',
        title: remaining == 0
            ? '今天没有待办了'
            : '${greetingOf(now)}，今天还有 $remaining 件事',
      ),
      const SizedBox(height: 22),
      QuickComposer(onSaved: _saved, focusNode: widget.composerFocus),
      const SizedBox(height: 28),
      ConflictBanner(
        conflicts: detectScheduleConflicts([..._overdue, ..._due], now),
        onTapItem: _edit,
      ),
      Row(
        children: [
          Text(
            '今天的序列',
            style: SeqFonts.serifStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: SeqTokens.ink,
            ),
          ),
          const SizedBox(width: 10),
          if (_overdue.isNotEmpty)
            SeqBadge('逾期 ${_overdue.length}', tone: SeqBadgeTone.danger),
          const Spacer(),
          if (_completed.isNotEmpty)
            Text(
              '今天已完成 ${_completed.length} 件',
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 12.5),
            ),
        ],
      ),
      const SizedBox(height: 12),
      ..._timeline(now),
      if (_due.isEmpty && _overdue.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.wb_sunny_outlined,
                  size: 28,
                  color: SeqTokens.inkFaint,
                ),
                const SizedBox(height: 10),
                Text(_emptyHint(context), style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      if (_completed.isNotEmpty) ...[
        const SizedBox(height: 22),
        const Divider(height: 1, color: SeqTokens.line),
        const SizedBox(height: 14),
        Text(
          '今日已完成',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: SeqTokens.inkMuted,
          ),
        ),
        const SizedBox(height: 6),
        for (final item in _completed)
          ItemTile(
            item: item,
            onToggle: () => _toggle(item),
            onTap: () => _edit(item),
          ),
      ],
    ];

    final side = <Widget>[
      if (_unorganized.isNotEmpty) ...[
        _UnorganizedCard(notes: _unorganized, onOpen: _open),
        const SizedBox(height: 16),
      ],
      if (_active.isNotEmpty) ...[
        _ActiveNotes(notes: _active, onOpen: _open),
        const SizedBox(height: 16),
      ],
      const _DigestCard(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1040;
        if (!wide) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(36, 30, 36, 28),
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 700),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: main,
                  ),
                ),
              ),
              const SizedBox(height: 28),
              ...side,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(44, 32, 36, 32),
                children: [
                  Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 700),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: main,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              width: 320,
              decoration: const BoxDecoration(
                border: Border(left: BorderSide(color: SeqTokens.line)),
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
                children: side,
              ),
            ),
          ],
        );
      },
    );
  }

  /// 全局快捷键只在有独立窗口服务的桌面（macOS / Windows）注册，
  /// 组合与 DesktopHotkeyService.defaults 的“唤起”一致。
  static String _emptyHint(BuildContext context) {
    if (AppScope.of(context).windows == null) return '今天还没有带时间的事。在上面写一句试试。';
    return defaultTargetPlatform == TargetPlatform.windows
        ? '今天还没有带时间的事。按 Alt+Shift+Space 随时记一笔。'
        : '今天还没有带时间的事。按 ⌥Space 随时记一笔。';
  }
}

class _UnorganizedCard extends StatelessWidget {
  const _UnorganizedCard({required this.notes, required this.onOpen});

  final List<WallNote> notes;
  final ValueChanged<Note> onOpen;

  @override
  Widget build(BuildContext context) => SeqCard(
        color: SeqTokens.accentSoft,
        borderColor: SeqTokens.accentRing.withValues(alpha: 0.40),
        shadows: SeqTokens.cardShadow,
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.auto_awesome_outlined,
                  size: 16,
                  color: SeqTokens.accentInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${notes.length} 张便签还没整理',
                    style: SeqFonts.serifStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: SeqTokens.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              '打开后点"整理"，把里面的事拆出来、排上时间。',
              style: TextStyle(
                fontSize: 12.5,
                color: SeqTokens.inkSoft,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 10),
            for (final entry in notes.take(3))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Material(
                  color: SeqTokens.raised.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(9),
                  child: InkWell(
                    onTap: () => onOpen(entry.note),
                    borderRadius: BorderRadius.circular(9),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: SeqTokens.accentRing.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Row(
                        children: [
                          _ColorSquare(colorKey: entry.note.color),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              _noteTitle(entry.note),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: SeqTokens.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}

class _ActiveNotes extends StatelessWidget {
  const _ActiveNotes({required this.notes, required this.onOpen});

  final List<WallNote> notes;
  final ValueChanged<Note> onOpen;

  @override
  Widget build(BuildContext context) => SeqCard(
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '进行中的便签',
                  style: SeqFonts.serifStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: SeqTokens.ink,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: SeqTokens.chrome,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${notes.length}',
                    style: SeqFonts.monoStyle(
                      fontSize: 11.5,
                      color: SeqTokens.inkMuted,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final entry in notes.take(6))
              _ActiveNoteRow(entry: entry, onTap: () => onOpen(entry.note)),
          ],
        ),
      );
}

class _ActiveNoteRow extends StatelessWidget {
  const _ActiveNoteRow({required this.entry, required this.onTap});

  final WallNote entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = SeqTokens.notePalette(entry.note.color);
    final complete = entry.done == entry.total;
    final progress = entry.total == 0 ? 0.0 : entry.done / entry.total;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _ColorSquare(colorKey: entry.note.color),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    _noteTitle(entry.note),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: SeqTokens.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                complete
                    ? const Text(
                        '可揭走',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: SeqTokens.syncDot,
                        ),
                      )
                    : Text(
                        '${entry.done}/${entry.total}',
                        style: SeqFonts.monoStyle(
                          fontSize: 11.5,
                          color: SeqTokens.inkMuted,
                        ),
                      ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: SeqTokens.chrome,
                color: complete
                    ? SeqTokens.syncDot
                    : palette.ink.withValues(alpha: 0.65),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorSquare extends StatelessWidget {
  const _ColorSquare({this.colorKey});

  final String? colorKey;

  @override
  Widget build(BuildContext context) {
    final palette = SeqTokens.notePalette(colorKey);
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(3.5),
        border: Border.all(color: palette.border),
      ),
    );
  }
}

String _noteTitle(Note note) => note.title?.trim().isNotEmpty == true
    ? note.title!.trim()
    : note.lines
        .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '（空便签）')
        .trim();

class _DigestCard extends StatefulWidget {
  const _DigestCard();

  @override
  State<_DigestCard> createState() => _DigestCardState();
}

class _DigestCardState extends State<_DigestCard> {
  ReminderPolicy _policy = const ReminderPolicy();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final store = await ReminderPolicyStore.open();
      if (mounted) setState(() => _policy = store.read());
    } catch (_) {}
  }

  static String _fmt(TimeOfDayValue t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) => SeqCard(
        color: SeqTokens.chrome,
        borderColor: SeqTokens.line,
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.notifications_none,
                size: 16,
                color: SeqTokens.inkMuted,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _policy.digestEnabled
                        ? '${_fmt(_policy.digestAt)} 晚间汇总会再提醒你未完成的事'
                        : '晚间汇总提醒已关闭',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: SeqTokens.inkSoft,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '勿扰 ${_fmt(_policy.quietStart)}–${_fmt(_policy.quietEnd)}',
                    style: SeqFonts.monoStyle(
                      fontSize: 11,
                      color: SeqTokens.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}
