import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/app/reminder_coordinator.dart';
import 'package:seqpoint_app/app/seq_app.dart';
import 'package:seqpoint_app/shared/item_editor_page.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import 'notification_support.dart';

void main() {
  test('多阶段强闹钟在前序阶段过期退休时不连坐取消同事项后续强闹钟', () async {
    final db = SeqDatabase.inMemory()..migrate();
    final notifications = TestNotifications();
    addTearDown(() {
      db.close();
      return notifications.events.close();
    });
    final clock = FakeClock(DateTime.utc(2026, 12, 26, 10, 0));
    final items = ItemRepository(db);
    final reminders = ReminderRepository(db);
    final item = items.insert(
      Item(
        id: 'strong-multi',
        title: '重要汇报',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        alarmOverride: AlarmOverride.on,
        dueAt: clock.now().add(const Duration(hours: 1)),
        createdAt: clock.now(),
        updatedAt: clock.now(),
      ),
    );
    // 提前 30 分钟强闹钟 + 正点强闹钟
    final earlyReminder = reminders.insert(
      Reminder(
        id: '',
        itemId: item.id,
        mode: ReminderMode.relative,
        offsetMinutes: -30,
        isStrong: true,
      ),
    );

    final scheduledIds = <int>[];
    final cancelledForItem = <String>[];
    final coordinator = ReminderCoordinator(
      db: db,
      notifications: notifications,
      clock: clock,
      alarmBridge: (
        schedule: (id, itemId, title, fireAt) async => scheduledIds.add(id),
        cancel: (id) async {},
        cancelForItem: (itemId) async => cancelledForItem.add(itemId),
      ),
    );
    addTearDown(coordinator.dispose);

    await coordinator.reconcile();
    expect(scheduledIds, hasLength(2));
    expect(cancelledForItem, isEmpty);

    // 模拟用户关闭/移除了前序提醒阶段，但正点强闹钟仍未到期。
    reminders.delete(earlyReminder.id);
    await coordinator.reconcile();
    expect(cancelledForItem, isEmpty);

    // 事项完成后才允许调用 cancelForItem 清理原生重排项。
    items.update(item.copyWith(status: ItemStatus.done));
    await coordinator.reconcile();
    expect(cancelledForItem, contains(item.id));
  });

  testWidgets('ItemEditorPage 打开不存在或已删除事项时安全返回而不崩溃', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          database: boot.db,
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          child: const ItemEditorPage(itemId: 'missing-item-id'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('事项不存在或已删除'), findsOneWidget);
    expect(find.text('返回'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ItemEditorPage 清除截止时间并保存时同步清理残留 relative 提醒', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final now = DateTime.now();
    final item = boot.items.insert(
      Item(
        id: 'clear-due-rel',
        title: '带提前提醒',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: now.add(const Duration(hours: 2)),
        createdAt: now,
        updatedAt: now,
      ),
    );
    ReminderRepository(boot.db).insert(
      Reminder(
        id: '',
        itemId: item.id,
        mode: ReminderMode.relative,
        offsetMinutes: -30,
      ),
    );
    expect(ReminderRepository(boot.db).forItem(item.id), hasLength(1));

    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => AppScope(
          database: boot.db,
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => ItemEditorPage.open(context, item.id),
            child: const Text('打开'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除截止时间'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(boot.items.byId(item.id)!.dueAt, isNull);
    expect(ReminderRepository(boot.db).forItem(item.id), isEmpty);
  });

  test('SeqApp.isCaptureDeepLink 精确识别合法与非法深链', () {
    expect(SeqApp.isCaptureDeepLink('/capture'), isTrue);
    expect(SeqApp.isCaptureDeepLink('seqpoint://open/capture'), isTrue);
    expect(SeqApp.isCaptureDeepLink('seqpoint://capture'), isTrue);
    expect(SeqApp.isCaptureDeepLink('https://example.com/capture'), isFalse);
    expect(SeqApp.isCaptureDeepLink('seqpoint://open/invite'), isFalse);
    expect(SeqApp.isCaptureDeepLink('not-a-link'), isFalse);
  });
}
