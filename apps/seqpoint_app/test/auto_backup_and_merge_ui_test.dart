import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/seq_app.dart';
import 'package:seqpoint_app/settings/backup_settings_page.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

class _TestPaths extends PathProviderPlatform {
  _TestPaths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}

void main() {
  late Directory root;
  late PathProviderPlatform prev;

  setUp(() async {
    prev = PathProviderPlatform.instance;
    root = await Directory.systemTemp.createTemp('seqpoint-autobackup-');
    PathProviderPlatform.instance = _TestPaths(root.path);
  });

  tearDown(() async {
    PathProviderPlatform.instance = prev;
    if (root.existsSync()) {
      try {
        await root.delete(recursive: true);
      } on PathAccessException {
        // Windows 测试进程卸载异步排空时句柄可能稍后释放。
      }
    }
  });

  testWidgets('SeqApp 在 2 秒触发前卸载不会抛异常', (tester) async {
    await tester.pumpWidget(const SeqApp());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('BackupSettingsPage 弹窗双选支持合并恢复并保留现有数据', (tester) async {
    final snapFile = File('${root.path}/source.snapshot.db');
    await tester.runAsync(() async {
      final src = SeqDatabase.open(snapFile.path)..migrate();
      NoteRepository(src).insert(
        Note(
          id: 'snap-note',
          kind: NoteKind.text,
          status: NoteStatus.active,
          rawContent: '从快照找回',
          createdAt: DateTime.utc(2026, 12, 26),
          updatedAt: DateTime.utc(2026, 12, 26),
        ),
      );
      src.close();
    });

    await tester.pumpWidget(const SeqApp());
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (find.byType(AppScope).evaluate().isEmpty) {
        if (DateTime.now().isAfter(deadline)) fail('SeqApp 未启动');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    final scope = tester.widget<AppScope>(find.byType(AppScope));
    scope.noteService.capture('本地已有便签');

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const picker = MethodChannel('miguelruivo.flutter.plugins.filepicker');
    messenger.setMockMethodCallHandler(picker, (call) async {
      return [
        {
          'name': 'source.snapshot.db',
          'path': snapFile.path,
          'size': snapFile.lengthSync(),
        }
      ];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    unawaited(
      nav.push<void>(
        MaterialPageRoute(builder: (_) => const BackupSettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('从本机快照恢复'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(FilledButton, '确认恢复'), findsOneWidget);
    expect(find.text('合并恢复'), findsOneWidget);

    await tester.tap(find.text('合并恢复'));
    await tester.pump();
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      while (find.byType(LinearProgressIndicator).evaluate().isNotEmpty) {
        if (DateTime.now().isAfter(deadline)) fail('合并恢复未结束');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();

    final contents = scope.notes.active().map((n) => n.rawContent).toSet();
    expect(contents, containsAll(['本地已有便签', '从快照找回']));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  test('createDailySync 轮转保留最近 7 份且不写入 snapshots 目录', () {
    final autoDir = Directory('${root.path}/auto-backups');
    final manualDir = Directory('${root.path}/snapshots');
    for (var day = 1; day <= 8; day++) {
      final db = SeqDatabase.inMemory()..migrate();
      SnapshotService(
        db,
        clock: FakeClock(DateTime.utc(2026, 12, day, 9)),
      ).createDailySync(autoDir, keep: 7);
      db.close();
    }
    expect(autoDir.listSync().whereType<File>(), hasLength(7));
    expect(manualDir.existsSync(), isFalse);
  });
}
