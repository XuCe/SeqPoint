import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/desktop/panel/calendar_view.dart';
import 'package:seqpoint_app/mobile/today_page.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

Widget _wrap(Bootstrap boot, Widget child) => MaterialApp(
      home: AppScope(
        noteService: boot.noteService,
        notes: boot.notes,
        items: boot.items,
        tags: boot.tags,
        search: boot.search,
        child: Scaffold(body: child),
      ),
    );

void main() {
  testWidgets('CalendarView 支持折叠月历并正确联动跨年 7 日周日程', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final crossYear = DateTime(2027, 1, 1, 10, 0);
    boot.items.insert(
      Item(
        id: 'ny1',
        title: '元旦发布检查',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: crossYear,
        createdAt: DateTime(2026, 12, 26),
        updatedAt: DateTime(2026, 12, 26),
      ),
    );

    await tester.pumpWidget(
      _wrap(
        boot,
        CalendarView(initialDate: DateTime(2026, 12, 26)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('周一'), findsOneWidget);
    expect(find.text('收起月历'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('cal-day-2026-12-31')));
    await tester.pumpAndSettle();
    expect(find.text('元旦发布检查'), findsOneWidget);

    await tester.tap(find.text('收起月历'));
    await tester.pumpAndSettle();
    expect(find.text('展开月历'), findsOneWidget);
    expect(find.text('元旦发布检查'), findsOneWidget);

    await tester.tap(find.text('展开月历'));
    await tester.pumpAndSettle();
    expect(find.text('收起月历'), findsOneWidget);
  });

  testWidgets('移动端 TodayPage 顶栏包含日历入口按钮', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    await tester.pumpWidget(_wrap(boot, const TodayPage()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('日历'), findsOneWidget);
  });
}
