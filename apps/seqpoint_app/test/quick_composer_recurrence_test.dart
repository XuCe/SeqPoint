import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/desktop/panel/today_view.dart';
import 'package:seqpoint_app/shared/quick_composer.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

void main() {
  test('previewComposerLines 识别周期事项并清理标题残词', () {
    final now = DateTime(2026, 12, 26, 10, 0);
    final lines = previewComposerLines('每周五下午5点发周报\n提醒我明天前交材料 !alarm', now);
    expect(lines, hasLength(2));
    expect(lines[0].isItem, isTrue);
    expect(lines[0].recurrence, 'weekly:5');
    expect(lines[0].title, '发周报');
    expect(lines[1].isItem, isTrue);
    expect(lines[1].title, '交材料');
    expect(lines[1].alarmOverride, AlarmOverride.on);
  });

  testWidgets('QuickComposer 渲染周期徽标与强闹钟提示', (tester) async {
    final boot = await Bootstrap.run();
    addTearDown(boot.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          child: Scaffold(body: QuickComposer(onSaved: (_, _) {})),
        ),
      ),
    );
    await tester.enterText(find.byKey(const ValueKey('quick-composer')), '每周五下午5点发周报 !alarm');
    await tester.pump();
    expect(find.text('每周五'), findsOneWidget);
    expect(find.text('发周报'), findsOneWidget);
    expect(find.byIcon(Icons.alarm), findsOneWidget);
  });

  testWidgets('TodayView 勾选周期事项后弹出下期提示', (tester) async {
    final boot = await Bootstrap.run();
    addTearDown(boot.dispose);
    final now = DateTime.now();
    final note = boot.noteService.capture('每日复盘');
    final item = boot.items.insert(
      Item(
        id: 'daily-1',
        noteId: note.id,
        lineIndex: 0,
        title: '每日复盘',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(now.year, now.month, now.day, 18),
        recurrence: 'daily',
        createdAt: now,
        updatedAt: now,
      ),
    );
    final nextDue = RecurrenceCalculator.nextOccurrence('daily', item.dueAt!.toLocal(), afterLocal: now)!;

    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          child: const Scaffold(body: TodayView()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final tile = find.ancestor(
      of: find.text('每日复盘'),
      matching: find.byType(InkWell),
    ).first;
    await tester.tap(
      find.descendant(
        of: tile,
        matching: find.bySemanticsLabel('标记为完成'),
      ).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('已生成下期事项：${nextDue.month}/${nextDue.day}'), findsOneWidget);
  });
}
