import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/desktop/panel/main_panel.dart';
import 'package:seqpoint_app/updates/app_relaunch.dart';
import 'package:seqpoint_app/updates/full_update_installer.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';

import 'desktop_residency_support.dart';
import 'global_hotkey_support.dart';

void main() {
  late Bootstrap boot;
  late TestHotkeys hotkeys;
  late TestTray tray;
  late List<String> calls;

  setUp(() async {
    boot = await Bootstrap.run(dbPath: ':memory:');
    hotkeys = TestHotkeys();
    tray = TestTray();
    calls = [];
  });

  Future<void> mount(
    WidgetTester tester, {
    Future<void> Function()? beforeQuit,
    AppRelauncher? relauncher,
    WindowService? windows,
  }) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'isMinimized' ? false : null;
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      boot.dispose();
      await hotkeys.events.close();
    });
    await tester.pumpWidget(AppScope(
      noteService: boot.noteService, notes: boot.notes, items: boot.items,
      tags: boot.tags, search: boot.search, beforeQuit: beforeQuit,
      windows: windows,
      child: MaterialApp(home: MainPanel(
        hotkeys: hotkeys, tray: tray, relauncher: relauncher)),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('托盘退出立即隐藏主窗与托盘图标，同步卡住时最多等几秒', (tester) async {
    final stuck = Completer<void>();
    await mount(tester, beforeQuit: () => stuck.future);
    tray.quit!();
    await tester.pump();
    expect(calls, contains('hide'));
    expect(tray.disposals, 1);
    expect(calls, isNot(contains('destroy')));
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(calls.where((call) => call == 'destroy'), hasLength(1));
    expect(hotkeys.bound, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('同步关闭失败时恢复托盘与主窗，可再次退出', (tester) async {
    var reject = true;
    await mount(tester, beforeQuit: () async {
      if (reject) throw StateError('sync');
    });
    tray.quit!();
    await tester.pumpAndSettle();
    expect(calls, containsAllInOrder(['hide', 'show']));
    expect(calls, isNot(contains('destroy')));
    expect(find.text('同步仍在关闭中，请稍后重试退出'), findsOneWidget);
    reject = false;
    tray.quit!();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(calls.where((call) => call == 'destroy'), hasLength(1));
    expect(tray.disposals, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('立即重启：收尾完成后再拉起新进程并退出，普通退出不拉起', (tester) async {
    final spawned = <bool>[];
    final relauncher = AppRelauncher(supported: true, spawn: () async {
      spawned.add(hotkeys.bound.isEmpty && tray.disposals == 1 &&
          !calls.contains('destroy'));
    });
    await mount(tester, relauncher: relauncher);
    expect(relauncher.available, isTrue);
    unawaited(relauncher.restart());
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(spawned, [true]);
    expect(calls.where((call) => call == 'destroy'), hasLength(1));
    tray.quit!();
    await tester.pumpAndSettle();
    expect(spawned, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(relauncher.available, isFalse);
  });

  testWidgets('安装更新请求退出时，正在编辑则不打断', (tester) async {
    await mount(tester);
    final navigator = Navigator.of(tester.element(find.byType(MainPanel)));
    unawaited(navigator.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('编辑中')))));
    await tester.pumpAndSettle();
    await expectLater(fullUpdateInstaller.onQuit!(), throwsStateError);
    expect(calls, isNot(contains('destroy')));
    expect(tray.disposals, 0);
    navigator.pop();
    await tester.pumpAndSettle();
    final quit = fullUpdateInstaller.onQuit!();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    await quit;
    expect(calls.where((call) => call == 'destroy'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  test('不支持的平台不提供重启', () async {
    final relauncher = AppRelauncher(supported: false, spawn: () async {})
      ..onRestart = () async {};
    expect(relauncher.available, isFalse);
    await expectLater(relauncher.restart(), throwsStateError);
  });

  testWidgets('有已打开便签子窗口时，托盘退出先关闭子窗口再销毁', (tester) async {
    final windows = _StubWindows(stickies: ['sticky-1']);
    await mount(tester, windows: windows);
    tray.quit!();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(windows.paused, isTrue);
    expect(windows.closedAllCalls, 1);
    expect(calls.where((call) => call == 'destroy'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('有已打开便签子窗口时，系统原生退出不再拒绝而是关闭子窗口后退出', (tester) async {
    final windows = _StubWindows(stickies: ['sticky-1']);
    await mount(tester, windows: windows);
    final observer = tester.state(find.byType(MainPanel)) as WidgetsBindingObserver;
    final exitFuture = observer.didRequestAppExit();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    final response = await exitFuture;
    expect(response, AppExitResponse.exit);
    expect(windows.paused, isTrue);
    expect(windows.closedAllCalls, 1);
    expect(tray.disposals, 1);
    expect(hotkeys.bound, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('侧栏和设置页退出按钮均可触发安全退出', (tester) async {
    final windows1 = _StubWindows(stickies: ['sticky-a']);
    await mount(tester, windows: windows1);
    await tester.tap(find.byKey(const ValueKey('nav-quit')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {});
    await tester.pumpAndSettle();
    expect(windows1.closedAllCalls, 1);
    expect(calls.where((call) => call == 'destroy'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

class _StubWindows implements WindowService {
  _StubWindows({required this.stickies});
  final List<String> stickies;
  final _changes = StreamController<void>.broadcast();
  bool paused = false;
  int closedAllCalls = 0;

  @override
  Future<void> closeAllStickies() async {
    closedAllCalls++;
    stickies.clear();
  }

  @override
  Future<void> closeSticky(String windowId) async => stickies.remove(windowId);

  @override
  Stream<void> get dataChanges => _changes.stream;

  @override
  Future<void> hideMain() async {}

  @override
  Future<bool> isMainVisible() async => true;

  @override
  Future<WindowFrame?> loadFrame(String noteId) async => null;

  @override
  Future<void> notifyDataChanged() async {}

  @override
  Future<String> openSticky(String noteId, {WindowFrame? frame}) async => 'new';

  @override
  Future<List<String>> otherWindowIds() async => List.of(stickies);

  @override
  void pauseStickyOpening(bool paused) => this.paused = paused;

  @override
  Future<void> saveFrame(String noteId, WindowFrame frame) async {}

  @override
  Future<void> setAlwaysOnTop(bool value) async {}

  @override
  Future<void> showMain() async {}
}
