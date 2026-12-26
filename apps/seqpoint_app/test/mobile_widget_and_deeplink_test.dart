import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/seq_app.dart';
import 'package:seqpoint_app/platform/mobile_capture.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

void main() {
  test('MobileWidgetService.syncBoardWidget 序列化最多 5 条未挂起待办与 2 张活跃便签并触发更新',
      () async {
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final now = DateTime(2026, 12, 26, 9, 0);
    final notes = NoteRepository(db);
    final items = ItemRepository(db);
    for (var i = 0; i < 3; i++) {
      notes.insert(
        Note(
          id: 'n$i',
          kind: NoteKind.text,
          status: NoteStatus.active,
          rawContent: '便签内容$i',
          title: '便签$i',
          pinned: i == 0,
          createdAt: now.add(Duration(minutes: i)),
          updatedAt: now.add(Duration(minutes: i)),
        ),
      );
    }
    for (var i = 0; i < 6; i++) {
      items.insert(
        Item(
          id: 'i$i',
          title: '待办$i',
          status: ItemStatus.todo,
          priority: i == 0 ? Priority.p1 : Priority.p4,
          source: ItemSource.manual,
          dueAt: now.add(Duration(hours: i)),
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    items.insert(
      Item(
        id: 'isusp',
        title: '已挂起不进小组件',
        status: ItemStatus.todo,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: now,
        suspendedUntil: now.add(const Duration(days: 3)).toUtc(),
        createdAt: now,
        updatedAt: now,
      ),
    );

    final saved = <String, Object?>{};
    String? updatedProvider;
    final svc = MobileWidgetService(
      saveData: (key, value) async => saved[key] = value,
      updateProvider: ({androidName, iOSName}) async {
        updatedProvider = androidName;
      },
    );

    await svc.syncBoardWidget(db, now: now);
    expect(updatedProvider, 'BoardWidgetProvider');
    final payload = jsonDecode(saved['board_payload']! as String) as Map<String, Object?>;
    final widgetItems = payload['items']! as List<Object?>;
    final pinnedNotes = payload['pinnedNotes']! as List<Object?>;
    expect(widgetItems, hasLength(5));
    expect(pinnedNotes, hasLength(2));
    expect(payload['board_has_suspended'], isNull);
    expect(widgetItems.toString(), isNot(contains('已挂起不进小组件')));
  });

  test('SeqApp 深链匹配 seqpoint://open/capture', () {
    expect(SeqApp.isCaptureDeepLink('seqpoint://open/capture'), isTrue);
    expect(SeqApp.isCaptureDeepLink('/capture'), isTrue);
    expect(SeqApp.isCaptureDeepLink('/invite#abc'), isFalse);
  });
}
