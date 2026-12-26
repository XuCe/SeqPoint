import '../model/item.dart';

/// 同一自然日内彼此间隔过近的重要事项冲突簇。
class ScheduleConflict {
  const ScheduleConflict({
    required this.start,
    required this.end,
    required this.items,
  });

  final DateTime start;
  final DateTime end;
  final List<Item> items;
}

/// 检测同一自然日内未完成、未挂起、`P0/P1` 重要且相邻间隔 `<= window` 的日程冲突。
List<ScheduleConflict> detectScheduleConflicts(
  List<Item> items,
  DateTime now, {
  Duration window = const Duration(hours: 2),
}) {
  final byDay = <DateTime, List<Item>>{};
  for (final item in items) {
    if (!item.isOpen || item.isSuspendedAt(now) || !item.isImportant) continue;
    final due = item.dueAt?.toLocal();
    if (due == null) continue;
    // 排除仅日期默认 09:00 且无明确分秒的占位项，避免无具体时刻的任务互相误报冲突。
    if (due.hour == 9 && due.minute == 0 && due.second == 0 && due.millisecond == 0) {
      continue;
    }
    final day = DateTime(due.year, due.month, due.day);
    byDay.putIfAbsent(day, () => []).add(item);
  }

  final conflicts = <ScheduleConflict>[];
  final sortedDays = byDay.keys.toList()..sort();
  for (final day in sortedDays) {
    final list = byDay[day]!
      ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
    if (list.length < 2) continue;

    var cluster = <Item>[list.first];
    for (var i = 1; i < list.length; i++) {
      final prev = cluster.last.dueAt!.toLocal();
      final curr = list[i].dueAt!.toLocal();
      if (curr.difference(prev) <= window) {
        cluster.add(list[i]);
      } else {
        if (cluster.length >= 2) {
          conflicts.add(ScheduleConflict(
            start: cluster.first.dueAt!.toLocal(),
            end: cluster.last.dueAt!.toLocal(),
            items: List.unmodifiable(cluster),
          ));
        }
        cluster = <Item>[list[i]];
      }
    }
    if (cluster.length >= 2) {
      conflicts.add(ScheduleConflict(
        start: cluster.first.dueAt!.toLocal(),
        end: cluster.last.dueAt!.toLocal(),
        items: List.unmodifiable(cluster),
      ));
    }
  }
  return conflicts;
}
