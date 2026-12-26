import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/app/reminder_coordinator.dart';
import 'package:seqpoint_app/platform/android_alarm_bridge.dart';
import 'package:seqpoint_app/settings/reminder_policy_store.dart';
import 'package:seqpoint_app/settings/reminder_settings_page.dart';
import 'package:seqpoint_app/shared/item_editor_page.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_support.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('ReminderSettingsPage 可修改策略、试响与显示 ROM 诊断卡', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final fakeNotif = TestNotifications();
    addTearDown(fakeNotif.events.close);
    final coord = ReminderCoordinator(db: boot.db, notifications: fakeNotif);
    final store = await ReminderPolicyStore.open();

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          reminders: coord,
          child: ReminderSettingsPage(
            loadPolicy: () async => store,
            loadRomDiagnostics: () async => const RomDiagnosticsInfo(
              manufacturer: 'Xiaomi',
              brand: 'Xiaomi',
              romLabel: '小米 HyperOS / MIUI',
              canExactAlarm: true,
              canFullScreenIntent: false,
              ignoringBatteryOptimizations: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('小米 HyperOS'), findsWidgets);
    await tester.ensureVisible(find.text('紧急事项穿透勿扰'));
    await tester.tap(find.text('紧急事项穿透勿扰'));
    await tester.pumpAndSettle();
    expect(store.read().allowP0Breakthrough, isTrue);

    await tester.ensureVisible(find.text('测试提醒（5 秒后试响）'));
    await tester.tap(find.text('测试提醒（5 秒后试响）'));
    await tester.pumpAndSettle();
    expect(fakeNotif.scheduled.any((e) => e.title == '序点测试提醒'), isTrue);
  });

  testWidgets('ItemEditorPage 保持 1 个 SwitchListTile 和 TextFormField，支持推荐阶段过滤过去项与取消准时',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final now = DateTime.now();
    final due = now.add(const Duration(minutes: 40));
    final item = boot.items.insert(
      Item(
        id: 'ed1',
        title: '40分钟后演示',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: due,
        createdAt: now,
        updatedAt: now,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          child: ItemEditorPage(itemId: item.id),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);

    await tester.ensureVisible(find.text('按重要度推荐'));
    await tester.tap(find.text('按重要度推荐'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    var saved = ReminderRepository(boot.db).forItem(item.id);
    expect(
      saved.where((r) => r.enabled).map((r) => r.offsetMinutes).toSet(),
      {-30, 0},
    );

    // 重新打开取消勾选「准时」并选强闹钟
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('reopen-app'),
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          child: ItemEditorPage(itemId: item.id, key: const ValueKey('reopen')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilterChip, '准时'));
    await tester.tap(find.widgetWithText(FilterChip, '准时'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('强闹钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    saved = ReminderRepository(boot.db).forItem(item.id);
    expect(
      saved.any((r) => r.offsetMinutes == 0 && !r.enabled),
      isTrue,
    );
    expect(boot.items.byId(item.id)!.alarmOverride, AlarmOverride.on);
  });
}
