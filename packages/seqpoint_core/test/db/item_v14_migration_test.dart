import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('v13 迁移到 v14 保留旧数据并支持周期/挂起/强闹钟读写与约束', () {
    final db = SeqDatabase.inMemory();
    addTearDown(db.close);
    for (var version = 1; version <= 13; version++) {
      for (final sql in migrations[version]!) {
        db.raw.execute(sql);
      }
    }
    db.raw.execute('PRAGMA user_version = 13');
    final now = DateTime.utc(2026, 12, 26, 9, 0);
    db.raw.execute(
      'INSERT INTO items (id, title, status, priority, source, created_at, updated_at) '
      "VALUES ('old-1', '旧事项', 'todo', 'p4', 'manual', ?, ?)",
      [now.toIso8601String(), now.toIso8601String()],
    );

    db.migrate();
    expect(db.schemaVersion, latestSchemaVersion);
    expect(latestSchemaVersion, 14);

    final repo = ItemRepository(db, clock: FakeClock(now));
    final old = repo.byId('old-1')!;
    expect(old.recurrence, isNull);
    expect(old.suspendedUntil, isNull);
    expect(old.alarmOverride, AlarmOverride.inherit);
    expect(old.isRecurring, isFalse);

    expect(
      () => db.raw.execute(
        "UPDATE items SET alarm_override = 'bad' WHERE id = 'old-1'",
      ),
      throwsA(isA<SqliteException>()),
    );

    final wakeAt = DateTime.utc(2026, 12, 28, 1, 0);
    final pastDue = DateTime.utc(2026, 12, 25, 10, 0);
    final updated = old.copyWith(
      dueAt: pastDue,
      recurrence: 'weekly:1',
      suspendedUntil: wakeAt,
      alarmOverride: AlarmOverride.on,
    );
    repo.update(updated);

    final loaded = repo.byId('old-1')!;
    expect(loaded.recurrence, 'weekly:1');
    expect(loaded.suspendedUntil, wakeAt);
    expect(loaded.alarmOverride, AlarmOverride.on);
    expect(loaded.isRecurring, isTrue);
    expect(loaded.isSuspendedAt(now), isTrue);
    expect(loaded.isOverdue(now), isFalse);
    expect(loaded.isIndefinitelySuspended, isFalse);

    expect(repo.overdue(now), isEmpty);
    expect(repo.remindable(now: now), isEmpty);
    expect(repo.dueOn(now), isEmpty);
    expect(repo.dueThroughTodayCount(now), 0);
    expect(repo.listItems(suspendedOnly: true, now: now).map((e) => e.id), ['old-1']);
    expect(repo.listItems(includeSuspended: false, now: now), isEmpty);

    // 到了唤醒时间后自动恢复可见与逾期。
    final wakeLocal = DateTime(2026, 12, 29, 9, 0);
    final wokenDue = DateTime(2026, 12, 29, 12, 0);
    repo.update(loaded.copyWith(dueAt: wokenDue));
    expect(repo.dueOn(wakeLocal).map((e) => e.id), ['old-1']);
    expect(repo.overdue(wakeLocal).isEmpty, isTrue);

    final indef = loaded.copyWith(suspendedUntil: Item.indefiniteSuspendUtc);
    expect(indef.isIndefinitelySuspended, isTrue);
  });

  test('SyncProjector 更新同一 Item 时保留本机 v14 三列', () {
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final now = DateTime.utc(2026, 12, 26, 9, 0);
    final wakeAt = DateTime.utc(2026, 12, 30, 1, 0);
    final repo = ItemRepository(db, clock: FakeClock(now));
    repo.insert(
      Item(
        id: 'sync-item-1',
        title: '本地标题',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        recurrence: 'daily',
        suspendedUntil: wakeAt,
        alarmOverride: AlarmOverride.on,
        createdAt: now,
        updatedAt: now,
      ),
    );

    final fields = <String, Object?>{
      'note_id': null,
      'line_index': null,
      'title': '远端更新标题',
      'status': 'todo',
      'priority': 'p1',
      'source': 'manual',
      'due_at': null,
      'completed_at': null,
      'created_at': now.toIso8601String(),
      'updated_at': now.add(const Duration(minutes: 1)).toIso8601String(),
      'deleted_at': null,
    };
    var counter = 0;
    for (final entry in fields.entries) {
      final valueJson = entry.value == null
          ? 'null'
          : (entry.value is String ? '"${entry.value}"' : '${entry.value}');
      db.raw.execute(
        'INSERT INTO sync_operations '
        '(op_id, device_id, hlc_millis, hlc_counter, object_type, object_id, field, value_json, source) '
        "VALUES (?, 'remote-dev', ?, ?, 'item', 'sync-item-1', ?, ?, 'remote')",
        ['op-$counter', now.millisecondsSinceEpoch + 60000, counter, entry.key, valueJson],
      );
      counter++;
    }

    SyncProjector(db).project();
    final after = repo.byId('sync-item-1')!;
    expect(after.title, '远端更新标题');
    expect(after.recurrence, 'daily');
    expect(after.suspendedUntil, wakeAt);
    expect(after.alarmOverride, AlarmOverride.on);
  });

  test('saveEdits 对 recurrence/suspendedUntil/alarmOverride 执行乐观并发冲突检测', () {
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final now = DateTime.utc(2026, 12, 26, 9, 0);
    final repo = ItemRepository(db, clock: FakeClock(now));
    final original = repo.insert(
      Item(
        id: 'opt-1',
        title: '原任务',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        createdAt: now,
        updatedAt: now,
      ),
    );

    // 模拟另一窗口先改了 recurrence。
    repo.update(original.copyWith(recurrence: 'daily'));

    // 用旧 original 同时修改 recurrence 应返回 false。
    final conflict = repo.saveEdits(
      original,
      title: original.title,
      priority: original.priority,
      dueAt: original.dueAt,
      recurrence: 'weekly:1',
      updateRecurrence: true,
    );
    expect(conflict, isFalse);
    expect(repo.byId('opt-1')!.recurrence, 'daily');

    // 修改未冲突字段 alarmOverride 应保留对方 recurrence 并返回 true。
    final merged = repo.saveEdits(
      original,
      title: original.title,
      priority: original.priority,
      dueAt: original.dueAt,
      alarmOverride: AlarmOverride.on,
    );
    expect(merged, isTrue);
    final latest = repo.byId('opt-1')!;
    expect(latest.recurrence, 'daily');
    expect(latest.alarmOverride, AlarmOverride.on);

    // 再测试 suspendedUntil 并发冲突。
    final wake1 = DateTime.utc(2026, 12, 27, 1, 0);
    final wake2 = DateTime.utc(2026, 12, 28, 1, 0);
    repo.update(latest.copyWith(suspendedUntil: wake1));
    final suspendConflict = repo.saveEdits(
      latest,
      title: latest.title,
      priority: latest.priority,
      dueAt: latest.dueAt,
      suspendedUntil: wake2,
      updateSuspendedUntil: true,
    );
    expect(suspendConflict, isFalse);
  });
}
