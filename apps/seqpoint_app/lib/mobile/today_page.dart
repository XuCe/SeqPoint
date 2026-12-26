import 'dart:async';

import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../desktop/panel/calendar_view.dart';
import '../settings/reminder_policy_store.dart';
import '../settings/reminder_settings_page.dart';
import '../shared/conflict_banner.dart';
import '../shared/item_tile.dart';
import '../shared/item_editor_page.dart';
import '../shared/note_search.dart';
import '../shared/seq_widgets.dart';
import '../theme/seq_tokens.dart';

/// 移动端今日页（简约版定稿）。
///
/// 结构：日期与问候 → AI 建议卡（便签纸样式）→ 今天 → 逾期 → 晚间汇总提示。
/// 卡片版已弃用：白卡叠在深底上层次太重，与"轻"的定位相冲。
class TodayPage extends StatefulWidget {
  const TodayPage({super.key});

  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  List<Item> _due = const [];
  List<Item> _overdue = const [];
  List<Item> _completed = const [];
  bool _snoozing = false;

  Future<void> _search() async {
    await openNoteSearch(context);
    if (mounted) _reload();
  }

  Future<void> _openCalendar() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('日历')),
          body: const CalendarView(showHeader: false),
        ),
      ),
    );
    if (mounted) _reload();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reload();
  }

  void _reload() {
    final scope = AppScope.of(context);
    final now = DateTime.now();
    final overdue = scope.items.overdue(now);
    final overdueIds = overdue.map((i) => i.id).toSet();
    setState(() {
      // 今天到期但时刻已过的事项属于"逾期"，两个区必须互斥。
      _due = scope.items
          .dueOn(now)
          .where((i) => !overdueIds.contains(i.id))
          .toList();
      _overdue = overdue;
      _completed = scope.items.completedOn(now);
    });
  }

  void _toggle(Item item) {
    final res = AppScope.of(context).noteService.toggleItemWithRollover(item.id);
    _reload();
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

  Future<void> _edit(Item item) async {
    if (await ItemEditorPage.open(context, item.id) == true && mounted) {
      _reload();
    }
  }

  Future<void> _snooze(Item item) async {
    final scope = AppScope.of(context);
    if (_snoozing || scope.restoring) return;
    final reminders = scope.reminders;
    final messenger = ScaffoldMessenger.of(context);
    if (reminders == null) {
      messenger.showSnackBar(const SnackBar(content: Text('提醒服务不可用，请检查提醒设置。')));
      return;
    }
    setState(() => _snoozing = true);
    try {
      await reminders.snooze(item.id);
      if (!mounted) return;
      final current = AppScope.of(context);
      if (current.restoring || !identical(current.reminders, reminders)) return;
      _reload();
      messenger..clearSnackBars()..showSnackBar(SnackBar(content: Text(
        reminders.error == null ? '已稍后 1 小时提醒（仅本机）'
          : '已保存稍后提醒，请检查提醒设置（仅本机）')));
    } catch (_) {
      if (mounted) messenger.showSnackBar(const SnackBar(content: Text('稍后提醒失败，请重试。')));
    } finally {
      if (mounted) setState(() => _snoozing = false);
    }
  }

  /// 建议优先处理的那一件：先看逾期，再看今天最早到期的。
  Item? get _suggestion {
    if (_overdue.isNotEmpty) return _overdue.first;
    final open = _due.where((i) => i.isOpen).toList();
    return open.isEmpty ? null : open.first;
  }

  List<Widget> _timeline(DateTime now) {
    final entries = [..._overdue, ..._due];
    final rows = <Widget>[];
    var markerPlaced = false;
    for (var i = 0; i < entries.length; i++) {
      final item = entries[i];
      final overdue = item.isOverdue(now);
      if (!markerPlaced && !overdue && item.dueAt!.isAfter(now)) {
        rows.add(NowMarker(now: now));
        markerPlaced = true;
      }
      final due = item.dueAt!.toLocal();
      final sameDay = due.year == now.year && due.month == now.month && due.day == now.day;
      rows.add(ItemTile(
        item: item,
        timeline: true,
        first: i == 0,
        last: i == entries.length - 1,
        timeLabel: sameDay ? formatClock(due) : '${due.month}/${due.day}',
        onToggle: () => _toggle(item),
        onTap: () => _edit(item),
      ));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scope = AppScope.of(context);
    final now = DateTime.now();
    final remaining = _due.where((i) => i.isOpen).length + _overdue.length;
    final suggestion = _suggestion;

    return SafeArea(
      child: RefreshIndicator(
        onRefresh: () async => _reload(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 104),
          children: [
            _Greeting(
              now: now,
              remaining: remaining,
              onSearch: _search,
              onCalendar: _openCalendar,
            ),
            if (suggestion != null) ...[
              const SizedBox(height: 18),
              _SuggestionNote(
                item: suggestion,
                overdue: _overdue.contains(suggestion),
                onStart: () => _toggle(suggestion),
                onSnooze: _snoozing || scope.restoring ? null : () => _snooze(suggestion),
              ),
            ],
            if (_due.isNotEmpty || _overdue.isNotEmpty) ...[
              const SizedBox(height: 22),
              ConflictBanner(
                conflicts: detectScheduleConflicts([..._overdue, ..._due], now),
                onTapItem: _edit,
              ),
              Row(children: [
                Text('接下来', style: theme.textTheme.titleMedium?.copyWith(
                    fontFamily: SeqFonts.serif.first, fontFamilyFallback: SeqFonts.serif,
                    fontWeight: FontWeight.w700, fontSize: 16)),
                const SizedBox(width: 8),
                if (_overdue.isNotEmpty)
                  SeqBadge('逾期 ${_overdue.length}', tone: SeqBadgeTone.danger),
              ]),
              const SizedBox(height: 6),
              ..._timeline(now),
            ],
            if (_completed.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text('今日已完成', style: theme.textTheme.labelSmall),
              const SizedBox(height: 2),
              for (final item in _completed)
                ItemTile(
                  item: item,
                  onToggle: () => _toggle(item),
                  onTap: () => _edit(item),
                ),
            ],
            if (_due.isEmpty && _overdue.isEmpty && _completed.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 64),
                child: Center(
                  child: Text(
                    '今天还没有事项。点下面的“记一笔”写一句。',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ),
            const SizedBox(height: 24),
            const _MobileDigestCard(),
          ],
        ),
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  const _Greeting({
    required this.now,
    required this.remaining,
    required this.onSearch,
    required this.onCalendar,
  });

  final DateTime now;
  final int remaining;
  final VoidCallback onSearch;
  final VoidCallback onCalendar;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${now.month} 月 ${now.day} 日 ${weekdayName(now)}',
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                greetingOf(now),
                style: theme.textTheme.displaySmall?.copyWith(fontSize: 28),
              ),
              const SizedBox(height: 2),
              Text(
                remaining == 0 ? '今天没有待办了' : '今天还有 $remaining 件事',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: SeqTokens.inkMuted,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onCalendar,
          icon: const Icon(Icons.calendar_month_outlined),
          color: SeqTokens.inkMuted,
          tooltip: '日历',
        ),
        IconButton(
          onPressed: onSearch,
          icon: const Icon(Icons.search),
          color: SeqTokens.inkMuted,
          tooltip: '搜索',
        ),
      ],
    );
  }
}

/// "下一件"：做成一张贴上去的便签纸，是页面的视觉重点。
class _SuggestionNote extends StatelessWidget {
  const _SuggestionNote({
    required this.item,
    required this.overdue,
    required this.onStart,
    required this.onSnooze,
  });

  final Item item;
  final bool overdue;
  final VoidCallback onStart;
  final VoidCallback? onSnooze;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: -0.014,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: SeqTokens.noteYellow,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(4),
            topRight: Radius.circular(4),
            bottomRight: Radius.circular(6),
            bottomLeft: Radius.circular(16),
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF5A460A).withValues(alpha: 0.28),
              blurRadius: 24,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.radio_button_checked, size: 15, color: Color(0xFF7A6620)),
                SizedBox(width: 8),
                Text(
                  '下一件',
                  style: TextStyle(
                    fontSize: 11.5,
                    letterSpacing: 1.2,
                    color: Color(0xFF7A6620),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.title,
              style: SeqFonts.serifStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: SeqTokens.noteInk,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              _subtitle(),
              style: SeqFonts.monoStyle(
                fontSize: 12.5,
                color: const Color(0xFF735E1E),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton(
                  onPressed: onStart,
                  style: FilledButton.styleFrom(
                    backgroundColor: SeqTokens.noteInk,
                    foregroundColor: SeqTokens.noteYellow,
                  ),
                  child: const Text('完成'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: onSnooze,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF7A6620),
                    side: const BorderSide(color: Color(0xFFB39A3C)),
                  ),
                  child: const Text('1 小时后'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _subtitle() {
    final due = item.dueAt?.toLocal();
    if (due == null) return '还没开始';
    if (overdue) return '已经过了截止时间';
    final hh = due.hour.toString().padLeft(2, '0');
    final mm = due.minute.toString().padLeft(2, '0');
    return '今天 $hh:$mm 到期，还没开始';
  }
}

class _MobileDigestCard extends StatefulWidget {
  const _MobileDigestCard();

  @override
  State<_MobileDigestCard> createState() => _MobileDigestCardState();
}

class _MobileDigestCardState extends State<_MobileDigestCard> {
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
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => const ReminderSettingsPage()),
        ),
        child: SeqCard(
          color: SeqTokens.chrome,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            children: [
              const Icon(Icons.notifications_none, size: 16, color: SeqTokens.inkMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _policy.digestEnabled
                      ? '${_fmt(_policy.digestAt)} 晚间汇总会再提醒你未完成的事'
                      : '晚间汇总提醒已关闭',
                  style: const TextStyle(fontSize: 12.5, color: SeqTokens.inkSoft),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, size: 16, color: SeqTokens.inkFaint),
            ],
          ),
        ),
      );
}
