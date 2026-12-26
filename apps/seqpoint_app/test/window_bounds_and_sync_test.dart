import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/desktop/sticky/sticky_window.dart';
import 'package:seqpoint_app/platform/desktop_windows.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';

void main() {
  test('屏外负坐标便签窗口会被拉回在线显示器工作区内', () {
    const workArea = Rect.fromLTRB(0, 0, 1920, 1032);
    const offscreen = WindowFrame(x: -1428, y: 443, width: 640, height: 480);
    final clamped = clampWindowFrameToBounds(offscreen, workArea);
    expect(clamped.x, 0);
    expect(clamped.y, 443);
    expect(clamped.width, 640);
    expect(clamped.height, 480);

    const farRight = WindowFrame(x: 1800, y: 900, width: 640, height: 480);
    final clampedRight = clampWindowFrameToBounds(farRight, workArea);
    expect(clampedRight.x, 1920 - 640);
    expect(clampedRight.y, 1032 - 480);

    const normal = WindowFrame(x: 240, y: 200, width: 360, height: 300);
    final unchanged = clampWindowFrameToBounds(normal, workArea);
    expect(unchanged.toJson(), normal.toJson());
  });

  testWidgets('跨窗口 syncRevision 变化后便签窗自动刷新最新内容', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final note = boot.noteService.capture('初始内容', title: '同步测试');
    final windows = _FakeWindows();
    addTearDown(windows.dispose);

    await tester.pumpWidget(AppScope(
      noteService: boot.noteService,
      notes: boot.notes,
      items: boot.items,
      tags: boot.tags,
      search: boot.search,
      windows: windows,
      syncRevision: 0,
      child: MaterialApp(home: StickyWindow(noteId: note.id)),
    ));
    expect(find.text('初始内容'), findsOneWidget);

    boot.noteService.editContent(note.id, '另一窗口更新的内容');
    await tester.pumpWidget(AppScope(
      noteService: boot.noteService,
      notes: boot.notes,
      items: boot.items,
      tags: boot.tags,
      search: boot.search,
      windows: windows,
      syncRevision: 1,
      child: MaterialApp(home: StickyWindow(noteId: note.id)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('另一窗口更新的内容'), findsOneWidget);
  });

  testWidgets('便签窗未点击激活时仍保留顶部关闭按钮', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final note = boot.noteService.capture('随手记', title: '待办');
    var closed = 0;
    await tester.pumpWidget(AppScope(
      noteService: boot.noteService,
      notes: boot.notes,
      items: boot.items,
      tags: boot.tags,
      search: boot.search,
      child: MaterialApp(home: StickyWindow(noteId: note.id, onClose: () => closed++)),
    ));
    expect(find.byTooltip('新建便签'), findsNothing);
    expect(find.byTooltip('关闭窗口'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭窗口'));
    expect(closed, 1);
  });
}

class _FakeWindows implements WindowService {
  final _changes = StreamController<void>.broadcast();
  @override
  Stream<void> get dataChanges => _changes.stream;
  @override
  Future<void> closeAllStickies() async {}
  @override
  Future<void> closeSticky(String windowId) async {}
  @override
  Future<void> hideMain() async {}
  @override
  Future<bool> isMainVisible() async => true;
  @override
  Future<WindowFrame?> loadFrame(String noteId) async => null;
  @override
  Future<void> notifyDataChanged() async => _changes.add(null);
  @override
  Future<String> openSticky(String noteId, {WindowFrame? frame}) async => 'w';
  @override
  Future<List<String>> otherWindowIds() async => const [];
  @override
  void pauseStickyOpening(bool paused) {}
  @override
  Future<void> saveFrame(String noteId, WindowFrame frame) async {}
  @override
  Future<void> setAlwaysOnTop(bool value) async {}
  @override
  Future<void> showMain() async {}
  void dispose() => unawaited(_changes.close());
}
