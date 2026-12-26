import '../model/enums.dart';
import '../model/item.dart';

/// 自然语言组合检索解析结果。
class ParsedQuery {
  const ParsedQuery({
    this.timeRange,
    this.priority,
    this.tags = const [],
    this.status,
    this.suspendedOnly = false,
    this.recurringOnly = false,
    this.overdueOnly = false,
    this.keywords = const [],
  });

  final ({DateTime start, DateTime end, String label})? timeRange;
  final Priority? priority;
  final List<String> tags;
  final ItemStatus? status;
  final bool suspendedOnly;
  final bool recurringOnly;
  final bool overdueOnly;
  final List<String> keywords;

  bool get hasStructuredFilters =>
      timeRange != null ||
      priority != null ||
      tags.isNotEmpty ||
      status != null ||
      suspendedOnly ||
      recurringOnly ||
      overdueOnly;

  /// 用于筛选提示条与命令面板的可读摘要。
  String get summary {
    final parts = <String>[
      if (timeRange != null) timeRange!.label,
      if (priority != null)
        switch (priority!) {
          Priority.p0 => '紧急',
          Priority.p1 => '重要',
          Priority.p2 => 'P2',
          Priority.p3 => 'P3',
          Priority.p4 => '普通',
        },
      for (final tag in tags) '#$tag',
      if (status == ItemStatus.done) '已完成',
      if (status == ItemStatus.todo) '待办',
      if (suspendedOnly) '已挂起',
      if (recurringOnly) '周期',
      if (overdueOnly) '逾期',
      for (final kw in keywords) kw,
    ];
    return parts.join(' · ');
  }
}

/// 自然语言组合检索解析器。
///
/// 支持相对时间、优先级、`#标签`、状态、挂起/周期/逾期标记以及剩余关键词 AND 匹配。
class SmartQueryParser {
  const SmartQueryParser._();

  static final _whitespace = RegExp(r'\s+');
  static final _tagToken = RegExp(r'^#([^\s#]+)$');
  static final _recentDays = RegExp(r'^近(\d+)天$');
  static final _futureDays = RegExp(r'^未来(\d+)天$');

  static ParsedQuery parse(String raw, DateTime now) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const ParsedQuery();

    final localNow = now.toLocal();
    final today = DateTime(localNow.year, localNow.month, localNow.day);

    ({DateTime start, DateTime end, String label})? timeRange;
    Priority? priority;
    final tags = <String>[];
    ItemStatus? status;
    var suspendedOnly = false;
    var recurringOnly = false;
    var overdueOnly = false;
    final keywords = <String>[];

    for (final token in trimmed.split(_whitespace)) {
      if (token.isEmpty) continue;
      final tagMatch = _tagToken.firstMatch(token);
      if (tagMatch != null) {
        final name = tagMatch.group(1)!;
        if (!tags.contains(name)) tags.add(name);
        continue;
      }

      final parsedRange = _parseTimeRange(token, today);
      if (parsedRange != null) {
        // 多个时间词时由后者覆盖，避免第二个时间词静默落入关键词导致搜空。
        timeRange = parsedRange;
        continue;
      }

      final lower = token.toLowerCase();
      switch (lower) {
        case '紧急':
        case 'p0':
        case '!p0':
          priority = Priority.p0;
        case '重要':
        case '高优':
        case '高优先级':
        case 'p1':
        case '!p1':
          priority = Priority.p1;
        case 'p2':
        case '!p2':
          priority = Priority.p2;
        case 'p3':
        case '!p3':
          priority = Priority.p3;
        case 'p4':
        case '!p4':
          priority = Priority.p4;
        case '已完成':
        case '完成':
          status = ItemStatus.done;
        case '待办':
        case '未完成':
          status = ItemStatus.todo;
        case '已挂起':
        case '挂起':
        case '搁置':
          suspendedOnly = true;
        case '周期':
        case '重复':
        case '循环':
          recurringOnly = true;
        case '逾期':
        case '超期':
        case '过期':
          overdueOnly = true;
        default:
          keywords.add(token);
      }
    }

    return ParsedQuery(
      timeRange: timeRange,
      priority: priority,
      tags: tags,
      status: status,
      suspendedOnly: suspendedOnly,
      recurringOnly: recurringOnly,
      overdueOnly: overdueOnly,
      keywords: keywords,
    );
  }

  static ({DateTime start, DateTime end, String label})? _parseTimeRange(
    String token,
    DateTime today,
  ) {
    final monday = DateTime(today.year, today.month, today.day - (today.weekday - 1));
    switch (token) {
      case '今天':
      case '今日':
        return (
          start: today,
          end: DateTime(today.year, today.month, today.day + 1),
          label: '今天',
        );
      case '明天':
      case '明日':
        final d = DateTime(today.year, today.month, today.day + 1);
        return (
          start: d,
          end: DateTime(d.year, d.month, d.day + 1),
          label: '明天',
        );
      case '后天':
        final d = DateTime(today.year, today.month, today.day + 2);
        return (
          start: d,
          end: DateTime(d.year, d.month, d.day + 1),
          label: '后天',
        );
      case '昨天':
        final d = DateTime(today.year, today.month, today.day - 1);
        return (start: d, end: today, label: '昨天');
      case '本周':
        return (
          start: monday,
          end: DateTime(monday.year, monday.month, monday.day + 7),
          label: '本周',
        );
      case '下周':
        final nextMonday = DateTime(monday.year, monday.month, monday.day + 7);
        return (
          start: nextMonday,
          end: DateTime(nextMonday.year, nextMonday.month, nextMonday.day + 7),
          label: '下周',
        );
      case '上周':
        final prevMonday = DateTime(monday.year, monday.month, monday.day - 7);
        return (start: prevMonday, end: monday, label: '上周');
      case '周末':
        final sat = DateTime(monday.year, monday.month, monday.day + 5);
        return (
          start: sat,
          end: DateTime(sat.year, sat.month, sat.day + 2),
          label: '周末',
        );
      case '本月':
        return (
          start: DateTime(today.year, today.month),
          end: DateTime(today.year, today.month + 1),
          label: '本月',
        );
      case '上月':
        return (
          start: DateTime(today.year, today.month - 1),
          end: DateTime(today.year, today.month),
          label: '上月',
        );
    }
    final recent = _recentDays.firstMatch(token);
    if (recent != null) {
      final n = int.tryParse(recent.group(1)!) ?? 0;
      if (n > 0 && n <= 3650) {
        return (
          start: DateTime(today.year, today.month, today.day - n),
          end: DateTime(today.year, today.month, today.day + 1),
          label: '近$n天',
        );
      }
    }
    final future = _futureDays.firstMatch(token);
    if (future != null) {
      final n = int.tryParse(future.group(1)!) ?? 0;
      if (n > 0 && n <= 3650) {
        return (
          start: today,
          end: DateTime(today.year, today.month, today.day + n + 1),
          label: '未来$n天',
        );
      }
    }
    return null;
  }

  /// 对事项集合执行内存组合过滤。
  static List<Item> filterItems(
    List<Item> items,
    ParsedQuery query, {
    required Map<String, List<String>> itemTagNames,
    required DateTime now,
  }) {
    final result = <Item>[];
    for (final item in items) {
      if (query.status != null && item.status != query.status) continue;
      if (query.suspendedOnly && !item.isSuspendedAt(now)) continue;
      if (query.recurringOnly && !item.isRecurring) continue;
      if (query.overdueOnly && !item.isOverdue(now)) continue;

      if (query.priority != null) {
        final matchPriority = query.priority == Priority.p1
            ? item.isImportant
            : item.priority == query.priority;
        if (!matchPriority) continue;
      }

      if (query.timeRange != null) {
        // 筛选「已完成」且带时间范围时优先按完成时间匹配，否则按截止时间匹配。
        final anchor = (query.status == ItemStatus.done
                ? (item.completedAt ?? item.dueAt)
                : item.dueAt)
            ?.toLocal();
        if (anchor == null) continue;
        if (anchor.isBefore(query.timeRange!.start) ||
            !anchor.isBefore(query.timeRange!.end)) {
          continue;
        }
      }

      if (query.tags.isNotEmpty) {
        final names = (itemTagNames[item.id] ?? const <String>[])
            .map((e) => e.toLowerCase())
            .toSet();
        final allMatched =
            query.tags.every((t) => names.contains(t.toLowerCase()));
        if (!allMatched) continue;
      }

      if (query.keywords.isNotEmpty) {
        final lowerTitle = item.title.toLowerCase();
        final allKeywords =
            query.keywords.every((kw) => lowerTitle.contains(kw.toLowerCase()));
        if (!allKeywords) continue;
      }

      result.add(item);
    }
    return result;
  }
}
