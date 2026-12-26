import '../db/database.dart';
import '../model/enums.dart';
import '../model/item.dart';
import '../repo/item_repository.dart';
import '../repo/tag_repository.dart';

/// 阶段复盘时间区间预设。
enum AnalyticsRangePreset {
  week,
  month,
  quarter,
  year,
  lastMonth,
  all,
  custom,
}

/// 阶段统计区间（左闭右开本地零点，[all] 为 null）。
class AnalyticsRange {
  const AnalyticsRange({
    required this.kind,
    required this.label,
    this.start,
    this.end,
  });

  final AnalyticsRangePreset kind;
  final String label;
  final DateTime? start;
  final DateTime? end;

  factory AnalyticsRange.preset(AnalyticsRangePreset preset, DateTime now) {
    final local = now.toLocal();
    final today = DateTime(local.year, local.month, local.day);
    final monday = DateTime(today.year, today.month, today.day - (today.weekday - 1));
    return switch (preset) {
      AnalyticsRangePreset.week => AnalyticsRange(
          kind: preset,
          label: '本周',
          start: monday,
          end: DateTime(monday.year, monday.month, monday.day + 7),
        ),
      AnalyticsRangePreset.month => AnalyticsRange(
          kind: preset,
          label: '本月',
          start: DateTime(today.year, today.month),
          end: DateTime(today.year, today.month + 1),
        ),
      AnalyticsRangePreset.quarter => AnalyticsRange(
          kind: preset,
          label: '本季度',
          start: DateTime(today.year, ((today.month - 1) ~/ 3) * 3 + 1),
          end: DateTime(today.year, ((today.month - 1) ~/ 3) * 3 + 4),
        ),
      AnalyticsRangePreset.year => AnalyticsRange(
          kind: preset,
          label: '本年度',
          start: DateTime(today.year),
          end: DateTime(today.year + 1),
        ),
      AnalyticsRangePreset.lastMonth => AnalyticsRange(
          kind: preset,
          label: '上月',
          start: DateTime(today.year, today.month - 1),
          end: DateTime(today.year, today.month),
        ),
      AnalyticsRangePreset.all => const AnalyticsRange(
          kind: AnalyticsRangePreset.all,
          label: '全部',
        ),
      AnalyticsRangePreset.custom => AnalyticsRange(
          kind: AnalyticsRangePreset.custom,
          label: '自定义',
          start: DateTime(today.year, today.month, today.day - 6),
          end: DateTime(today.year, today.month, today.day + 1),
        ),
    };
  }
}

class TagStat {
  const TagStat({
    required this.tagName,
    required this.total,
    required this.done,
  });

  final String tagName;
  final int total;
  final int done;

  double get completionRate => total == 0 ? 0 : done / total;
}

class TrendBucket {
  const TrendBucket({
    required this.label,
    required this.createdCount,
    required this.doneCount,
  });

  final String label;
  final int createdCount;
  final int doneCount;
}

class AnalyticsSummary {
  const AnalyticsSummary({
    required this.range,
    required this.asOf,
    required this.items,
    required this.itemTagNames,
    required this.total,
    required this.done,
    required this.todo,
    required this.suspended,
    required this.overdue,
    required this.completionRate,
    required this.onTimeRate,
    required this.avgTurnaroundHours,
    required this.priorityCounts,
    required this.tagStats,
    required this.trendBuckets,
  });

  final AnalyticsRange range;
  final DateTime asOf;
  final List<Item> items;
  final Map<String, List<String>> itemTagNames;
  final int total;
  final int done;
  final int todo;
  final int suspended;
  final int overdue;
  final double completionRate;
  final double onTimeRate;
  final double avgTurnaroundHours;
  final Map<Priority, int> priorityCounts;
  final List<TagStat> tagStats;
  final List<TrendBucket> trendBuckets;
}

/// 阶段复盘统计、UTF-8 BOM CSV/Markdown 导出与本地/云端 AI 周报提示构造。
class AnalyticsService {
  AnalyticsService(this._db);

  final SeqDatabase _db;

  AnalyticsSummary summarize(AnalyticsRange range, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final itemRepo = ItemRepository(_db);
    final tagRepo = TagRepository(_db);
    final allTags = {for (final t in tagRepo.all()) t.id: t};
    final ideaTagIds = {
      for (final t in allTags.values)
        if (t.builtin && (t.logicalName == '想法' || t.name == '想法')) t.id,
    };
    final itemTagRows = _db.raw.select('SELECT item_id, tag_id FROM item_tags');
    final itemTagIdMap = <String, List<String>>{};
    for (final row in itemTagRows) {
      itemTagIdMap
          .putIfAbsent(row['item_id'] as String, () => [])
          .add(row['tag_id'] as String);
    }
    final allItems = itemRepo.listItems(status: null, limit: -1);

    final start = range.start;
    final end = range.end;
    bool inRange(DateTime? t) {
      if (t == null) return false;
      if (start == null || end == null) return true;
      final local = t.toLocal();
      return !local.isBefore(start) && local.isBefore(end);
    }

    final scoped = <Item>[];
    for (final item in allItems) {
      if (start == null ||
          end == null ||
          inRange(item.createdAt) ||
          inRange(item.dueAt) ||
          inRange(item.completedAt)) {
        scoped.add(item);
      }
    }

    final tagMap = <String, List<String>>{};
    final tagTotals = <String, int>{};
    final tagDones = <String, int>{};
    final priorityCounts = <Priority, int>{
      for (final p in Priority.values) p: 0,
    };

    var done = 0;
    var todo = 0;
    var suspended = 0;
    var overdue = 0;
    var withDueAndDone = 0;
    var onTimeDone = 0;
    var turnaroundCount = 0;
    var turnaroundMinutes = 0.0;

    for (final item in scoped) {
      priorityCounts[item.priority] = (priorityCounts[item.priority] ?? 0) + 1;
      final tagIds = itemTagIdMap[item.id] ?? const <String>[];
      final isIdea = tagIds.any(ideaTagIds.contains);
      if (item.isDone) {
        done++;
        if (item.dueAt != null && item.completedAt != null) {
          withDueAndDone++;
          if (!item.completedAt!.isAfter(item.dueAt!)) onTimeDone++;
        }
        if (item.completedAt != null) {
          final diff =
              item.completedAt!.difference(item.createdAt).inMinutes.toDouble();
          if (diff >= 0) {
            turnaroundMinutes += diff;
            turnaroundCount++;
          }
        }
      } else {
        todo++;
        if (item.isSuspendedAt(current)) {
          suspended++;
        } else if (!isIdea && item.isOverdue(current)) {
          overdue++;
        }
      }

      final names = [
        for (final id in tagIds)
          if (allTags[id] case final tag?) tag.name,
      ];
      tagMap[item.id] = names;
      for (final name in names) {
        tagTotals[name] = (tagTotals[name] ?? 0) + 1;
        if (item.isDone) tagDones[name] = (tagDones[name] ?? 0) + 1;
      }
    }

    final tagStats = [
      for (final entry in tagTotals.entries)
        TagStat(
          tagName: entry.key,
          total: entry.value,
          done: tagDones[entry.key] ?? 0,
        ),
    ]..sort((a, b) {
        final cmp = b.total.compareTo(a.total);
        return cmp == 0 ? a.tagName.compareTo(b.tagName) : cmp;
      });

    final total = scoped.length;
    return AnalyticsSummary(
      range: range,
      asOf: current,
      items: scoped,
      itemTagNames: tagMap,
      total: total,
      done: done,
      todo: todo,
      suspended: suspended,
      overdue: overdue,
      completionRate: total == 0 ? 0 : done / total,
      onTimeRate: withDueAndDone == 0 ? 0 : onTimeDone / withDueAndDone,
      avgTurnaroundHours: turnaroundCount == 0
          ? 0
          : (turnaroundMinutes / turnaroundCount) / 60.0,
      priorityCounts: priorityCounts,
      tagStats: tagStats,
      trendBuckets: _buildBuckets(range, scoped, current),
    );
  }

  List<TrendBucket> _buildBuckets(
    AnalyticsRange range,
    List<Item> items,
    DateTime now,
  ) {
    final localNow = now.toLocal();
    final effectiveStart = range.start ??
        (items.isEmpty
            ? DateTime(localNow.year, localNow.month, localNow.day - 6)
            : items
                .map((e) => e.createdAt.toLocal())
                .reduce((a, b) => a.isBefore(b) ? a : b));
    final effectiveEnd = range.end ??
        DateTime(localNow.year, localNow.month, localNow.day + 1);
    final startDay =
        DateTime(effectiveStart.year, effectiveStart.month, effectiveStart.day);
    final endDay =
        DateTime(effectiveEnd.year, effectiveEnd.month, effectiveEnd.day);
    final totalDays = DateTime.utc(endDay.year, endDay.month, endDay.day)
        .difference(DateTime.utc(startDay.year, startDay.month, startDay.day))
        .inDays
        .clamp(1, 3660);
    final stepDays = totalDays <= 14
        ? 1
        : totalDays <= 62
            ? 7
            : (totalDays / 10).ceil();

    final buckets = <TrendBucket>[];
    for (var offset = 0; offset < totalDays; offset += stepDays) {
      final bStart = DateTime(startDay.year, startDay.month, startDay.day + offset);
      final bEndCandidate = DateTime(
        startDay.year,
        startDay.month,
        startDay.day + offset + stepDays,
      );
      final bEnd = bEndCandidate.isAfter(endDay) ? endDay : bEndCandidate;
      var created = 0;
      var completed = 0;
      for (final item in items) {
        final c = item.createdAt.toLocal();
        if (!c.isBefore(bStart) && c.isBefore(bEnd)) created++;
        final d = item.completedAt?.toLocal();
        if (d != null && !d.isBefore(bStart) && d.isBefore(bEnd)) completed++;
      }
      buckets.add(TrendBucket(
        label: '${bStart.month}/${bStart.day}',
        createdCount: created,
        doneCount: completed,
      ));
    }
    return buckets;
  }

  /// 导出兼容 Excel 的 UTF-8 BOM CSV。
  String exportCsv(AnalyticsSummary summary) {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln('ID,标题,状态,优先级,截止时间,完成时间,创建时间,标签,周期');
    for (final item in summary.items) {
      final tags = (summary.itemTagNames[item.id] ?? const []).join(' ');
      final row = [
        item.id,
        item.title,
        item.isDone ? '已完成' : '待办',
        item.priority.name.toUpperCase(),
        _fmtTime(item.dueAt),
        _fmtTime(item.completedAt),
        _fmtTime(item.createdAt),
        tags,
        item.recurrence ?? '',
      ].map(_csvCell).join(',');
      buffer.writeln(row);
    }
    return buffer.toString();
  }

  /// 导出可读 Markdown 复盘表。
  String exportMarkdown(AnalyticsSummary summary) {
    final pct = (summary.completionRate * 100).toStringAsFixed(1);
    final onTimePct = (summary.onTimeRate * 100).toStringAsFixed(1);
    final avgH = summary.avgTurnaroundHours.toStringAsFixed(1);
    final b = StringBuffer()
      ..writeln('# 效率复盘 · ${summary.range.label}')
      ..writeln()
      ..writeln('| 指标 | 数值 |')
      ..writeln('| --- | --- |')
      ..writeln('| 总事项 | ${summary.total} |')
      ..writeln('| 已完成 | ${summary.done} |')
      ..writeln('| 待办 | ${summary.todo} |')
      ..writeln('| 已挂起 | ${summary.suspended} |')
      ..writeln('| 当前逾期 | ${summary.overdue} |')
      ..writeln('| 完成率 | $pct% |')
      ..writeln('| 按时完成率 | $onTimePct% |')
      ..writeln('| 平均耗时（小时） | $avgH |')
      ..writeln();

    if (summary.tagStats.isNotEmpty) {
      b
        ..writeln('## 标签完成排行')
        ..writeln();
      for (final stat in summary.tagStats) {
        b.writeln('- #${stat.tagName}：已完成 ${stat.done}/${stat.total}');
      }
      b.writeln();
    }

    b
      ..writeln('## 事项明细')
      ..writeln();
    for (final item in summary.items) {
      final box = item.isDone ? 'x' : ' ';
      final tags = [
        for (final name in summary.itemTagNames[item.id] ?? const <String>[])
          '#$name',
      ].join(' ');
      final suffix = tags.isEmpty ? '' : ' $tags';
      b.writeln('- [$box] ${item.title}$suffix');
    }
    return b.toString().trimRight();
  }

  /// 本地模式零网络生成结构化阶段总结报告。
  String buildLocalReport(AnalyticsSummary summary) {
    final pct = (summary.completionRate * 100).toStringAsFixed(1);
    final onTimePct = (summary.onTimeRate * 100).toStringAsFixed(1);
    final avgH = summary.avgTurnaroundHours.toStringAsFixed(1);
    final overdueItems = summary.items
        .where((i) =>
            !i.isDone &&
            !i.isSuspendedAt(summary.asOf) &&
            i.isOverdue(summary.asOf))
        .toList();
    final completedItems = summary.items.where((i) => i.isDone).toList();

    final b = StringBuffer()
      ..writeln('## 阶段完成概览（${summary.range.label}）')
      ..writeln()
      ..writeln(
        '本阶段共涉及 **${summary.total}** 项事务，完成 **${summary.done}** 项'
        '（完成率 **$pct%**，按时完成率 **$onTimePct%**，平均耗时 **$avgH** 小时）。'
        '当前待办 ${summary.todo} 项，已挂起 ${summary.suspended} 项，逾期 ${summary.overdue} 项。',
      )
      ..writeln()
      ..writeln('### 重点成果');
    if (completedItems.isEmpty) {
      b.writeln('- 本阶段暂无已完成事项，可从最紧迫的一件小事开始推进。');
    } else {
      for (final item in completedItems.take(8)) {
        b.writeln('- ${item.title}');
      }
    }

    b
      ..writeln()
      ..writeln('### 延期与关注项');
    if (overdueItems.isEmpty) {
      b.writeln('- 当前没有逾期事项，节奏保持稳定。');
    } else {
      for (final item in overdueItems.take(8)) {
        b.writeln('- ${item.title}');
      }
    }

    b
      ..writeln()
      ..writeln('### 下阶段建议')
      ..writeln(
        overdueItems.isNotEmpty
            ? '- 优先处理或重新规划 ${overdueItems.length} 项逾期事务，暂不紧急的可先挂起减轻心智负担。'
            : '- 保持当前节奏，继续用周期事项与晚间汇总稳住重点产出。',
      );
    return b.toString().trimRight();
  }

  /// 构造云端 AI 生成周报的系统与用户提示词。
  ({String systemPrompt, String userPrompt}) buildAiReportPrompts(
    AnalyticsSummary summary,
  ) {
    final pct = (summary.completionRate * 100).toStringAsFixed(1);
    final onTimePct = (summary.onTimeRate * 100).toStringAsFixed(1);
    final avgH = summary.avgTurnaroundHours.toStringAsFixed(1);
    final doneTitles = summary.items
        .where((i) => i.isDone)
        .take(30)
        .map((i) => '- ${i.title}')
        .join('\n');
    final openTitles = summary.items
        .where((i) => !i.isDone)
        .take(30)
        .map((i) => '- ${i.title}')
        .join('\n');
    return (
      systemPrompt:
          '你是一位克制、务实的个人效率复盘助手。请仅依据提供的统计与标题输出简洁的简体中文 Markdown 报告，'
          '包含「## 阶段概览」「## 重点成果」「## 延期与瓶颈」「## 下阶段建议」四个小节，不要编造未出现的事实。',
      userPrompt:
          '统计区间：${summary.range.label}\n'
          '总事项：${summary.total}，已完成：${summary.done}，待办：${summary.todo}，'
          '已挂起：${summary.suspended}，逾期：${summary.overdue}\n'
          '完成率：$pct%，按时完成率：$onTimePct%，平均耗时：$avgH 小时\n\n'
          '已完成事项：\n${doneTitles.isEmpty ? '（无）' : doneTitles}\n\n'
          '未完成事项：\n${openTitles.isEmpty ? '（无）' : openTitles}',
    );
  }

  static String _fmtTime(DateTime? t) {
    if (t == null) return '';
    final l = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  static String _csvCell(String raw) {
    if (raw.contains(',') || raw.contains('"') || raw.contains('\n') || raw.contains('\r')) {
      return '"${raw.replaceAll('"', '""')}"';
    }
    return raw;
  }
}
