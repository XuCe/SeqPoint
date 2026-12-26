import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/reminder_coordinator.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import 'notification_support.dart';

void main() {
  test('默认构造不生成 digest|；注入 digestEnabled 后生成晚间汇总且容量优先业务事项', () async {
    final now = DateTime(2026, 12, 26, 10, 0);
    final clock = FakeClock(now);
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final items = ItemRepository(db, clock: clock);
    items.insert(
      Item(
        id: 't1',
        title: '早间任务',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 11, 0),
        createdAt: now,
        updatedAt: now,
      ),
    );
    items.insert(
      Item(
        id: 't2',
        title: '晚间任务',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 21, 0),
        createdAt: now,
        updatedAt: now,
      ),
    );

    final notifDefault = TestNotifications();
    addTearDown(notifDefault.events.close);
    final defaultCoord = ReminderCoordinator(
      db: db,
      notifications: notifDefault,
      clock: clock,
    );
    await defaultCoord.reconcile();
    expect(
      defaultCoord.plans.active().any((p) => p.key.startsWith('digest|')),
      isFalse,
    );

    final db2 = SeqDatabase.inMemory()..migrate();
    addTearDown(db2.close);
    final items2 = ItemRepository(db2, clock: clock);
    items2.insert(
      Item(
        id: 'b1',
        title: '业务1',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 12, 0),
        createdAt: now,
        updatedAt: now,
      ),
    );
    items2.insert(
      Item(
        id: 'b2',
        title: '业务2',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 21, 0),
        createdAt: now,
        updatedAt: now,
      ),
    );
    final notifCap = TestNotifications();
    addTearDown(notifCap.events.close);
    final capCoord = ReminderCoordinator(
      db: db2,
      notifications: notifCap,
      clock: clock,
      capacity: 2,
      policyLoader: () async => const ReminderPolicy(digestEnabled: true),
    );
    await capCoord.reconcile();
    // capacity: 2 必须留给业务1与业务2，digest 不得挤占槽位
    expect(notifCap.scheduled.map((e) => e.itemId).toSet(), {'b1', 'b2'});
  });

  test('显式抑制准时提醒、旧 relative(-15m) 保留准时、挂起不调度、勿扰顺延、试响与强闹钟防双响', () async {
    final now = DateTime(2026, 12, 26, 10, 0);
    final clock = FakeClock(now);
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final items = ItemRepository(db, clock: clock);
    final reminders = ReminderRepository(db);

    final due1 = DateTime(2026, 12, 26, 15, 0);
    items.insert(
      Item(
        id: 'sup',
        title: '取消准时',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: due1,
        createdAt: now,
        updatedAt: now,
      ),
    );
    reminders.insert(
      Reminder(
        id: 'r0',
        itemId: 'sup',
        mode: ReminderMode.relative,
        offsetMinutes: 0,
        enabled: false,
      ),
    );
    reminders.insert(
      Reminder(
        id: 'r30',
        itemId: 'sup',
        mode: ReminderMode.relative,
        offsetMinutes: -30,
        enabled: true,
      ),
    );

    final due2 = DateTime(2026, 12, 26, 16, 0);
    items.insert(
      Item(
        id: 'legacy',
        title: '旧提前提醒',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: due2,
        createdAt: now,
        updatedAt: now,
      ),
    );
    reminders.insert(
      Reminder(
        id: 'rl',
        itemId: 'legacy',
        mode: ReminderMode.relative,
        offsetMinutes: -15,
        enabled: true,
      ),
    );

    items.insert(
      Item(
        id: 'susp',
        title: '已挂起事项',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 14, 0),
        suspendedUntil: DateTime.utc(2026, 12, 30),
        createdAt: now,
        updatedAt: now,
      ),
    );

    items.insert(
      Item(
        id: 'quiet',
        title: '深夜普通提醒',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 23, 0),
        createdAt: now,
        updatedAt: now,
      ),
    );

    items.insert(
      Item(
        id: 'strong',
        title: '强闹钟重要项',
        status: ItemStatus.todo,
        priority: Priority.p1,
        alarmOverride: AlarmOverride.on,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 26, 17, 0),
        createdAt: now,
        updatedAt: now,
      ),
    );

    final notif = TestNotifications();
    addTearDown(notif.events.close);
    final alarmScheduled = <(int, String, String, DateTime)>[];
    final alarmCanceled = <int>[];
    final coord = ReminderCoordinator(
      db: db,
      notifications: notif,
      clock: clock,
      policyLoader: () async => const ReminderPolicy(digestEnabled: false),
      alarmBridge: (
        schedule: (id, itemId, title, fireAt) async =>
            alarmScheduled.add((id, itemId, title, fireAt)),
        cancel: (id) async => alarmCanceled.add(id),
        cancelForItem: (_) async {},
      ),
    );

    await coord.reconcile();

    // 取消准时只排 -30m
    final supTimes = notif.scheduled
        .where((e) => e.itemId == 'sup')
        .map((e) => e.fireAt.toLocal())
        .toList();
    expect(supTimes, [DateTime(2026, 12, 26, 14, 30)]);

    // 旧 -15m 保留准时与 -15m
    final legacyTimes = notif.scheduled
        .where((e) => e.itemId == 'legacy')
        .map((e) => e.fireAt.toLocal())
        .toList()
      ..sort();
    expect(
      legacyTimes,
      [DateTime(2026, 12, 26, 15, 45), DateTime(2026, 12, 26, 16, 0)],
    );

    // 挂起不调度
    expect(notif.scheduled.any((e) => e.itemId == 'susp'), isFalse);
    expect(alarmScheduled.any((e) => e.$2 == 'susp'), isFalse);

    // 深夜普通提醒顺延至次日 08:00
    final quietFire =
        notif.scheduled.singleWhere((e) => e.itemId == 'quiet').fireAt.toLocal();
    expect(quietFire, DateTime(2026, 12, 27, 8, 0));

    // 强闹钟只走 alarmBridge，不走 notifications
    expect(alarmScheduled.map((e) => e.$2), ['strong']);
    expect(notif.scheduled.any((e) => e.itemId == 'strong'), isFalse);

    // 取消时两边都 cancel
    items.softDelete('strong');
    await coord.reconcile();
    expect(alarmCanceled, isNotEmpty);
    expect(notif.cancelled, contains(alarmScheduled.single.$1));

    // 5 秒试响
    await coord.scheduleTestReminder();
    expect(notif.scheduled.last.title, '序点测试提醒');
  });
}
