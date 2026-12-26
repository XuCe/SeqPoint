import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 12, 26, 10, 0); // 周六

  test('组合解析相对时间、优先级、标签、状态与剩余关键词', () {
    final q = SmartQueryParser.parse('下周 重要 #周报 已完成 迁移', now);
    expect(q.hasStructuredFilters, isTrue);
    expect(q.timeRange!.start, DateTime(2026, 12, 28));
    expect(q.timeRange!.end, DateTime(2027, 1, 4));
    expect(q.priority, Priority.p1);
    expect(q.tags, ['周报']);
    expect(q.status, ItemStatus.done);
    expect(q.keywords, ['迁移']);
    expect(q.summary, contains('下周'));
    expect(q.summary, contains('重要'));
  });

  test('解析已挂起、周期、近7天、未来3天与逾期', () {
    expect(SmartQueryParser.parse('已挂起', now).suspendedOnly, isTrue);
    expect(SmartQueryParser.parse('周期', now).recurringOnly, isTrue);
    expect(SmartQueryParser.parse('逾期', now).overdueOnly, isTrue);
    final recent = SmartQueryParser.parse('近7天', now).timeRange!;
    expect(recent.start, DateTime(2026, 12, 19));
    final next3 = SmartQueryParser.parse('未来3天', now).timeRange!;
    expect(next3.end, DateTime(2026, 12, 30));
  });

  test('filterItems 正确过滤挂起、标签、优先级、时间段与关键词', () {
    Item make(
      String id,
      String title, {
      Priority priority = Priority.p4,
      ItemStatus status = ItemStatus.todo,
      DateTime? dueAt,
      DateTime? suspendedUntil,
      String? recurrence,
    }) =>
        Item(
          id: id,
          title: title,
          status: status,
          priority: priority,
          source: ItemSource.manual,
          dueAt: dueAt,
          suspendedUntil: suspendedUntil,
          recurrence: recurrence,
          createdAt: now,
          updatedAt: now,
        );

    final items = [
      make('1', '数据库迁移演练',
          priority: Priority.p1,
          status: ItemStatus.done,
          dueAt: DateTime(2026, 12, 30, 10)),
      make('2', '普通整理', dueAt: DateTime(2026, 12, 30, 10)),
      make('3', '挂起的迁移', suspendedUntil: DateTime.utc(2026, 12, 30)),
      make('4', '每周回顾', recurrence: 'weekly:5'),
    ];
    final tagMap = {
      '1': ['周报'],
      '2': <String>[],
      '3': <String>[],
      '4': <String>[],
    };

    expect(
      SmartQueryParser.filterItems(
        items,
        SmartQueryParser.parse('下周 重要 #周报 已完成 迁移', now),
        itemTagNames: tagMap,
        now: now,
      ).map((e) => e.id),
      ['1'],
    );
    expect(
      SmartQueryParser.filterItems(
        items,
        SmartQueryParser.parse('已挂起', now),
        itemTagNames: tagMap,
        now: now,
      ).map((e) => e.id),
      ['3'],
    );
    expect(
      SmartQueryParser.filterItems(
        items,
        SmartQueryParser.parse('周期', now),
        itemTagNames: tagMap,
        now: now,
      ).map((e) => e.id),
      ['4'],
    );
  });
}
