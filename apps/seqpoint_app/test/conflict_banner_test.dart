import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/shared/conflict_banner.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

void main() {
  final now = DateTime(2026, 12, 26, 8, 0);

  Item make(String id, String title, DateTime due) => Item(
        id: id,
        title: title,
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: due,
        createdAt: now,
        updatedAt: now,
      );

  testWidgets('存在冲突时展示预警横幅且点击事项回调准确', (tester) async {
    Item? tapped;
    final items = [
      make('c1', '季度评审会', DateTime(2026, 12, 26, 10, 0)),
      make('c2', '客户汇报', DateTime(2026, 12, 26, 11, 0)),
    ];
    final conflicts = detectScheduleConflicts(items, now);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConflictBanner(
            conflicts: conflicts,
            onTapItem: (item) => tapped = item,
          ),
        ),
      ),
    );
    expect(find.textContaining('10:00–11:00'), findsOneWidget);
    await tester.tap(find.text('客户汇报'));
    expect(tapped?.id, 'c2');
  });

  testWidgets('无冲突时不渲染预警横幅', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConflictBanner(
            conflicts: const [],
            onTapItem: (_) {},
          ),
        ),
      ),
    );
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
  });
}
