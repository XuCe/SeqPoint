import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../app/app_scope.dart';
import '../../shared/item_editor_page.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';

/// 可折叠月/周联动日历视图（周一为首列）。
class CalendarView extends StatefulWidget {
  const CalendarView({
    super.key,
    this.revision = 0,
    this.onChanged,
    this.showHeader = true,
    this.initialDate,
  });

  final int revision;
  final VoidCallback? onChanged;
  final bool showHeader;
  final DateTime? initialDate;

  @override
  State<CalendarView> createState() => _CalendarViewState();
}

class _CalendarViewState extends State<CalendarView> {
  late DateTime _selected;
  late DateTime _month;
  bool _monthExpanded = true;

  @override
  void initState() {
    super.initState();
    final seed = (widget.initialDate ?? DateTime.now()).toLocal();
    _selected = DateTime(seed.year, seed.month, seed.day);
    _month = DateTime(_selected.year, _selected.month);
  }

  static DateTime _dayOnly(DateTime d) {
    final l = d.toLocal();
    return DateTime(l.year, l.month, l.day);
  }

  static String _dayKey(DateTime d) {
    final l = _dayOnly(d);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }

  void _shiftMonth(int delta) {
    setState(() {
      if (_monthExpanded) {
        _month = DateTime(_month.year, _month.month + delta);
      } else {
        // 月历收起时顶栏左右箭头改为按周翻页。
        _selected = DateTime(_selected.year, _selected.month, _selected.day + delta * 7);
        _month = DateTime(_selected.year, _selected.month);
      }
    });
  }

  void _goToday() {
    final today = _dayOnly(DateTime.now());
    setState(() {
      _selected = today;
      _month = DateTime(today.year, today.month);
    });
  }

  void _selectDay(DateTime day) {
    setState(() {
      _selected = _dayOnly(day);
      _month = DateTime(day.year, day.month);
    });
  }

  Future<void> _quickAdd(DateTime day) async {
    final title = await showDialog<String>(
      context: context,
      builder: (_) => _QuickAddItemDialog(day: day),
    );
    if (title == null || title.isEmpty || !mounted) return;
    final scope = AppScope.of(context);
    final now = DateTime.now();
    final parsedSyntax = const SyntaxParser().parse(title);
    final parsedTime = parsedSyntax.cleanTitle.isEmpty
        ? null
        : const TimeParser().parse(parsedSyntax.cleanTitle, day);
    final cleanTitle = polishTaskTitle(
      parsedSyntax.cleanTitle,
      matchedTimeText: parsedTime?.matchedText,
    );
    final finalTitle = cleanTitle.isEmpty ? title : cleanTitle;
    final dueAt = parsedTime?.dateTime ??
        DateTime(day.year, day.month, day.day, 9);
    scope.items.insert(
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
        dueAt: dueAt,
        recurrence: parsedTime?.recurrence,
        alarmOverride: parsedSyntax.alarmOverride,
        createdAt: now,
        updatedAt: now,
      ),
    );
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    setState(() {});
    widget.onChanged?.call();
  }

  Future<void> _editItem(Item item) async {
    if (await ItemEditorPage.open(context, item.id) == true && mounted) {
      setState(() {});
      widget.onChanged?.call();
    }
  }

  void _toggleItem(Item item) {
    final scope = AppScope.of(context);
    final res = scope.noteService.toggleItemWithRollover(item.id);
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    setState(() {});
    widget.onChanged?.call();
    final next = res.nextRecurring;
    if (next != null && next.dueAt != null && mounted) {
      final d = next.dueAt!.toLocal();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('已自动生成下一期：${d.month}/${d.day}')),
        );
    }
  }

  List<DateTime> _monthCells() {
    final first = DateTime(_month.year, _month.month);
    final start = first.subtract(Duration(days: first.weekday - 1));
    return [
      for (var i = 0; i < 42; i++) DateTime(start.year, start.month, start.day + i),
    ];
  }

  List<DateTime> _weekDays() {
    final monday = _selected.subtract(Duration(days: _selected.weekday - 1));
    return [
      for (var i = 0; i < 7; i++) DateTime(monday.year, monday.month, monday.day + i),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final allItems = scope.items.listItems(
      status: null,
      limit: -1,
      includeSuspended: true,
    );
    final byDay = <String, List<Item>>{};
    for (final item in allItems) {
      final due = item.dueAt;
      if (due == null) continue;
      byDay.putIfAbsent(_dayKey(due), () => []).add(item);
    }
    for (final list in byDay.values) {
      list.sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    }

    final today = _dayOnly(DateTime.now());
    final weekDays = _weekDays();
    final weekTitle =
        '${weekDays.first.month}/${weekDays.first.day} – ${weekDays.last.month}/${weekDays.last.day}';

    return Padding(
      padding: widget.showHeader
          ? const EdgeInsets.fromLTRB(32, 28, 32, 24)
          : const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHeader) ...[
            SeqPageHeader(
              title: '日历',
              subtitle: '月历俯瞰与 7 日周程联动，跨月跨年无缝衔接。',
              trailing: _controls(),
            ),
            const SizedBox(height: 16),
          ] else ...[
            _controls(),
            const SizedBox(height: 10),
          ],
          if (_monthExpanded) ...[
            _buildMonthGrid(byDay, today),
            const SizedBox(height: 16),
          ],
          Row(
            children: [
              Text(
                '周日程 · $weekTitle',
                style: SeqFonts.serifStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                  color: SeqTokens.ink,
                ),
              ),
              const Spacer(),
              Text(
                '已选 ${_selected.year}/${_selected.month}/${_selected.day}',
                style: SeqFonts.monoStyle(
                  fontSize: 12,
                  color: SeqTokens.inkMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => c.maxWidth >= 980
                  ? _buildWeekBoard(weekDays, byDay, today)
                  : _buildWeekList(weekDays, byDay, today),
            ),
          ),
        ],
      ),
    );
  }

  Widget _controls() => Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${_month.year} 年 ${_month.month} 月',
            style: SeqFonts.serifStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: SeqTokens.ink,
            ),
          ),
          IconButton(
            tooltip: _monthExpanded ? '上月' : '上周',
            visualDensity: VisualDensity.compact,
            onPressed: () => _shiftMonth(-1),
            icon: const Icon(Icons.chevron_left_rounded),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            onPressed: _goToday,
            child: const Text('今天'),
          ),
          IconButton(
            tooltip: _monthExpanded ? '下月' : '下周',
            visualDensity: VisualDensity.compact,
            onPressed: () => _shiftMonth(1),
            icon: const Icon(Icons.chevron_right_rounded),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: () => setState(() => _monthExpanded = !_monthExpanded),
            icon: Icon(
              _monthExpanded
                  ? Icons.unfold_less_rounded
                  : Icons.unfold_more_rounded,
              size: 18,
            ),
            label: Text(_monthExpanded ? '收起月历' : '展开月历'),
          ),
        ],
      );

  Widget _buildMonthGrid(Map<String, List<Item>> byDay, DateTime today) {
    final cells = _monthCells();
    const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return SeqCard(
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: Column(
        children: [
          Row(
            children: [
              for (final name in weekdays)
                Expanded(
                  child: Center(
                    child: Text(
                      name,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: SeqTokens.inkMuted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          for (var row = 0; row < 6; row++)
            Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(
                    child: _dayCell(
                      cells[row * 7 + col],
                      byDay[_dayKey(cells[row * 7 + col])] ?? const [],
                      today,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _dayCell(DateTime day, List<Item> dayItems, DateTime today) {
    final key = _dayKey(day);
    final inMonth = day.month == _month.month && day.year == _month.year;
    final selected = day == _selected;
    final isToday = day == today;
    final dots = <Color>[];
    for (final item in dayItems) {
      if (dots.length >= 3) break;
      dots.add(
        item.isDone
            ? SeqTokens.syncDot
            : item.isImportant
                ? SeqTokens.dangerInk
                : SeqTokens.accentRing,
      );
    }

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        color: selected
            ? SeqTokens.accentSoft
            : isToday
                ? SeqTokens.chrome
                : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          key: ValueKey('cal-day-$key'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => _selectDay(day),
          child: Container(
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: selected
                    ? SeqTokens.accentRing
                    : Colors.transparent,
                width: 1.2,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${day.day}',
                  style: SeqFonts.monoStyle(
                    fontSize: 12.5,
                    fontWeight:
                        selected || isToday ? FontWeight.w700 : FontWeight.w500,
                    color: !inMonth
                        ? SeqTokens.inkFaint
                        : selected
                            ? SeqTokens.accentInk
                            : SeqTokens.ink,
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  height: 12,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final c in dots.take(2))
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 1.5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: c,
                          ),
                        ),
                      if (dayItems.length > 2)
                        Text(
                          '+${dayItems.length - 2}',
                          style: SeqFonts.monoStyle(
                            fontSize: 9,
                            color: SeqTokens.inkMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWeekBoard(
    List<DateTime> days,
    Map<String, List<Item>> byDay,
    DateTime today,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < days.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: _WeekDayColumn(
              day: days[i],
              items: byDay[_dayKey(days[i])] ?? const [],
              selected: days[i] == _selected,
              isToday: days[i] == today,
              onAdd: () => _quickAdd(days[i]),
              onToggle: _toggleItem,
              onEdit: _editItem,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildWeekList(
    List<DateTime> days,
    Map<String, List<Item>> byDay,
    DateTime today,
  ) {
    return ListView.separated(
      itemCount: days.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final day = days[index];
        return _WeekDayColumn(
          day: day,
          items: byDay[_dayKey(day)] ?? const [],
          selected: day == _selected,
          isToday: day == today,
          compact: true,
          onAdd: () => _quickAdd(day),
          onToggle: _toggleItem,
          onEdit: _editItem,
        );
      },
    );
  }
}

class _WeekDayColumn extends StatelessWidget {
  const _WeekDayColumn({
    required this.day,
    required this.items,
    required this.selected,
    required this.isToday,
    required this.onAdd,
    required this.onToggle,
    required this.onEdit,
    this.compact = false,
  });

  final DateTime day;
  final List<Item> items;
  final bool selected;
  final bool isToday;
  final bool compact;
  final VoidCallback onAdd;
  final ValueChanged<Item> onToggle;
  final ValueChanged<Item> onEdit;

  @override
  Widget build(BuildContext context) {
    final header = Row(
      children: [
        Expanded(
          child: Text(
            '${weekdayName(day)} ${day.month}/${day.day}',
            style: SeqFonts.monoStyle(
              fontSize: 12,
              fontWeight: selected || isToday ? FontWeight.w700 : FontWeight.w500,
              color: selected ? SeqTokens.accentInk : SeqTokens.inkSoft,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        IconButton(
          tooltip: '添加 ${day.month}月${day.day}日 事项',
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 26, height: 26),
          padding: EdgeInsets.zero,
          icon: const Icon(Icons.add_rounded, size: 16),
          onPressed: onAdd,
        ),
      ],
    );

    final body = items.isEmpty
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '无到期事项',
              style: TextStyle(fontSize: 11.5, color: SeqTokens.inkFaint),
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in items)
                () {
                  final localDue = item.dueAt?.toLocal();
                  final showClock = localDue != null &&
                      !(localDue.hour == 23 && localDue.minute == 59);
                  final suspended = !item.isDone && item.isSuspendedAt(DateTime.now());
                  final clock = showClock
                      ? '${localDue.hour.toString().padLeft(2, '0')}:${localDue.minute.toString().padLeft(2, '0')} '
                      : '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(7),
                      onTap: () => onEdit(item),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: item.isDone
                              ? SeqTokens.chrome
                              : SeqTokens.paper,
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: item.isImportant && !item.isDone
                                ? SeqTokens.accentRing.withValues(alpha: 0.5)
                                : SeqTokens.lineSoft,
                          ),
                        ),
                        child: Row(
                          children: [
                            GestureDetector(
                              onTap: () => onToggle(item),
                              child: SeqDot(done: item.isDone, size: 14),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: compact ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: item.isDone
                                      ? SeqTokens.inkMuted
                                      : SeqTokens.ink,
                                  decoration: item.isDone
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            if (suspended)
                              const Padding(
                                padding: EdgeInsets.only(left: 4),
                                child: Text(
                                  '挂起',
                                  style: TextStyle(fontSize: 10, color: SeqTokens.inkMuted),
                                ),
                              ),
                            if (showClock)
                              Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: Text(
                                  clock.trim(),
                                  style: SeqFonts.monoStyle(
                                    fontSize: 10,
                                    color: SeqTokens.inkMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }(),
            ],
          );

    return SeqCard(
      padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
      color: selected
          ? SeqTokens.accentSoft.withValues(alpha: 0.55)
          : SeqTokens.raised,
      borderColor: selected ? SeqTokens.accentRing.withValues(alpha: 0.6) : SeqTokens.line,
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: 6),
                body,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const Divider(height: 10, color: SeqTokens.lineSoft),
                Expanded(child: SingleChildScrollView(child: body)),
              ],
            ),
    );
  }
}

class _QuickAddItemDialog extends StatefulWidget {
  const _QuickAddItemDialog({required this.day});

  final DateTime day;

  @override
  State<_QuickAddItemDialog> createState() => _QuickAddItemDialogState();
}

class _QuickAddItemDialogState extends State<_QuickAddItemDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('在 ${widget.day.month}月${widget.day.day}日 添加事项'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: '输入事项标题'),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('添加'),
        ),
      ],
    );
  }
}
