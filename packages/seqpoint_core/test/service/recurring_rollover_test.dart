import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('勾选完成周期事项自动幂等生成下一期并复制标签与提醒模板', () {
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final now = DateTime(2026, 12, 26, 10, 0);
    final clock = FakeClock(now);
    final notes = NoteRepository(db, clock: clock);
    final items = ItemRepository(db, clock: clock);
    final tags = TagRepository(db)..ensureBuiltins();
    final reminders = ReminderRepository(db);
    final service = NoteService(
      db: db,
      notes: notes,
      items: items,
      activities: ActivityRepository(db, clock: clock),
      clock: clock,
    );

    final note = service.capture('- [ ] 每天备份数据');
    final project = tags.upsert(name: '运维', kind: TagKind.project);
    final due = DateTime(2026, 12, 26, 18, 0);
    final first = items.insert(
      Item(
        id: 'rec-1',
        noteId: note.id,
        lineIndex: 0,
        title: '每天备份数据',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: due,
        recurrence: 'daily',
        alarmOverride: AlarmOverride.on,
        createdAt: now,
        updatedAt: now,
      ),
    );
    items.addTag(first.id, project.id);
    reminders.insert(
      Reminder(
        id: 'rem-1',
        itemId: first.id,
        mode: ReminderMode.relative,
        offsetMinutes: -30,
        isStrong: true,
        snoozeCount: 2,
        lastFiredAt: now.subtract(const Duration(hours: 1)),
        feedback: ReminderFeedback.snoozed,
      ),
    );

    final done = service.toggleItem(first.id);
    expect(done.isDone, isTrue);
    expect(notes.byId(note.id)!.rawContent, '- [x] 每天备份数据');

    final all = items.byNote(note.id);
    expect(all, hasLength(2));
    final next = all.firstWhere((e) => e.id != first.id);
    expect(next.isOpen, isTrue);
    expect(next.lineIndex, isNull);
    expect(next.recurrence, 'daily');
    expect(next.priority, Priority.p1);
    expect(next.alarmOverride, AlarmOverride.on);
    expect(next.dueAt!.toLocal(), DateTime(2026, 12, 27, 18, 0));
    expect(items.tagIdsOf(next.id), [project.id]);

    final nextRem = reminders.forItem(next.id).single;
    expect(nextRem.offsetMinutes, -30);
    expect(nextRem.lastFiredAt, isNull);
    expect(nextRem.snoozeCount, 0);
    expect(nextRem.feedback, isNull);

    // 撤销完成（done -> todo）不删除已生成的下一期。
    final undone = service.toggleItem(first.id);
    expect(undone.isOpen, isTrue);
    expect(items.byNote(note.id), hasLength(2));

    // 再次完成时幂等防重，不生成第三条。
    service.toggleItem(first.id);
    expect(items.byNote(note.id), hasLength(2));
  });
}
