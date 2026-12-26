import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/desktop/panel/command_palette.dart';
import 'package:seqpoint_app/desktop/panel/items_view.dart';
import 'package:seqpoint_app/shared/item_editor_page.dart';
import 'package:seqpoint_app/shared/item_tile.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

Widget _wrap(Bootstrap boot, Widget child) => AppScope(
      noteService: boot.noteService,
      notes: boot.notes,
      items: boot.items,
      tags: boot.tags,
      search: boot.search,
      child: MaterialApp(home: Scaffold(body: child)),
    );

void main() {
  testWidgets('挂起逾期事项落入已挂起分组而非逾期，支持恢复且仅保留 1 个 SwitchListTile 和 TextFormField',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final past = DateTime.now().subtract(const Duration(hours: 4));
    final note = boot.noteService.capture('旧逾期任务');
    final item = boot.noteService.lineToItem(note.id, 0);
    boot.items.update(item.copyWith(dueAt: past));

    await tester.pumpWidget(_wrap(boot, const ItemsView()));
    await tester.pumpAndSettle();
    expect(find.text('逾期'), findsOneWidget);

    await tester.tap(find.widgetWithText(ItemTile, '旧逾期任务'));
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsOneWidget);
    expect(find.byType(TextFormField), findsOneWidget);

    await tester.ensureVisible(find.text('明天 09:00'));
    await tester.tap(find.text('明天 09:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ItemTile, '旧逾期任务'), findsNothing);
    await tester.tap(find.text('已挂起'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ItemTile, '旧逾期任务'), findsOneWidget);
    expect(find.text('逾期'), findsNothing);

    await tester.tap(find.widgetWithText(ItemTile, '旧逾期任务'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('立即恢复'));
    await tester.tap(find.text('立即恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('待办'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ItemTile, '旧逾期任务'), findsOneWidget);
    expect(find.text('逾期'), findsOneWidget);
  });

  testWidgets('ItemsView 自然语言组合检索显示解析提示并正确过滤', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));
    final nextTue = DateTime(monday.year, monday.month, monday.day + 8, 10);

    final i1 = boot.items.insert(
      Item(
        id: 'q1',
        title: '数据库迁移演练',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: nextTue,
        createdAt: now,
        updatedAt: now,
      ),
    );
    boot.items.insert(
      Item(
        id: 'q2',
        title: '下周普通杂事',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: nextTue,
        createdAt: now,
        updatedAt: now,
      ),
    );

    await tester.pumpWidget(_wrap(boot, const ItemsView()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '下周 重要 迁移');
    await tester.pumpAndSettle();

    expect(find.textContaining('下周 · 重要 · 迁移'), findsOneWidget);
    expect(find.widgetWithText(ItemTile, i1.title), findsOneWidget);
    expect(find.widgetWithText(ItemTile, '下周普通杂事'), findsNothing);
  });

  testWidgets('CommandPalette 识别自然语言条件并返回 PaletteFilterCommand', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    PaletteChoice? result;

    await tester.pumpWidget(
      _wrap(
        boot,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showCommandPalette(
                context,
                commands: const [
                  PaletteCommand('today', '去今日', Icons.wb_sunny_outlined),
                ],
              );
            },
            child: const Text('打开面板'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开面板'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('palette-input')), '下周 重要');
    await tester.pumpAndSettle();

    final entry = find.textContaining('在「事项」中按条件筛选：');
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(result, isA<PaletteFilterCommand>());
    expect((result as PaletteFilterCommand).query, '下周 重要');
    // 确认未改动 ItemEditorPage 引用
    expect(ItemEditorPage, isNotNull);
  });
}
