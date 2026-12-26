import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime(2026, 12, 26, 8, 0);

  Item make(
    String id,
    DateTime due, {
    Priority priority = Priority.p1,
    ItemStatus status = ItemStatus.todo,
    DateTime? suspendedUntil,
  }) =>
      Item(
        id: id,
        title: '任务$id',
        status: status,
        priority: priority,
        source: ItemSource.manual,
        dueAt: due,
        suspendedUntil: suspendedUntil,
        createdAt: now,
        updatedAt: now,
      );

  test('2 小时内 2 个 P0/P1 事项聚成冲突，且支持连锁聚类', () {
    final conflicts = detectScheduleConflicts(
      [
        make('a', DateTime(2026, 12, 26, 10, 0)),
        make('b', DateTime(2026, 12, 26, 11, 30)),
        make('c', DateTime(2026, 12, 26, 13, 0), priority: Priority.p0),
        make('d', DateTime(2026, 12, 26, 16, 0)),
        make('e', DateTime(2026, 12, 26, 18, 1)), // 间隔 121 分钟不冲突
      ],
      now,
    );
    expect(conflicts, hasLength(1));
    expect(conflicts.single.items.map((e) => e.id), ['a', 'b', 'c']);
  });

  test('挂起、已完成或普通优先级不触发冲突', () {
    final conflicts = detectScheduleConflicts(
      [
        make('a', DateTime(2026, 12, 26, 10, 0)),
        make('b', DateTime(2026, 12, 26, 10, 30),
            suspendedUntil: DateTime.utc(2026, 12, 29)),
        make('c', DateTime(2026, 12, 26, 10, 45), status: ItemStatus.done),
        make('d', DateTime(2026, 12, 26, 11, 0), priority: Priority.p4),
      ],
      now,
    );
    expect(conflicts, isEmpty);
  });
}
