import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/desktop/panel/analytics_view.dart';
import 'package:seqpoint_app/mobile/me_page.dart';
import 'package:seqpoint_app/settings/ai_settings_store.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _wrap(Bootstrap boot, Widget child) => MaterialApp(
      home: AppScope(
        noteService: boot.noteService,
        notes: boot.notes,
        items: boot.items,
        tags: boot.tags,
        search: boot.search,
        database: boot.db,
        child: Scaffold(body: child),
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('AnalyticsView 切换区间、本地生成阶段总结并存为便签', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 960));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    final now = DateTime.now();
    boot.items.insert(
      Item(
        id: 'an1',
        title: '完成季度复盘',
        status: ItemStatus.done,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: now,
        completedAt: now,
        createdAt: now.subtract(const Duration(hours: 2)),
        updatedAt: now,
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    final store = AiSettingsStore(prefs, _DummySecrets());

    await tester.pumpWidget(
      _wrap(
        boot,
        AnalyticsView(loadSettings: () async => store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('完成率'), findsOneWidget);
    await tester.tap(find.text('本月'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('生成阶段总结'));
    await tester.tap(find.text('生成阶段总结'));
    await tester.pumpAndSettle();
    expect(find.textContaining('阶段完成概览'), findsOneWidget);
    expect(find.text('复制 Markdown'), findsOneWidget);

    await tester.ensureVisible(find.text('存为便签'));
    await tester.tap(find.text('存为便签'));
    await tester.pumpAndSettle();
    expect(
      boot.notes.active().any((n) => n.rawContent.contains('阶段完成概览')),
      isTrue,
    );
  });

  testWidgets('移动端 MePage 包含效率复盘与周报入口', (tester) async {
    final boot = await Bootstrap.run(dbPath: ':memory:');
    addTearDown(boot.dispose);
    await tester.pumpWidget(_wrap(boot, const MePage()));
    await tester.pumpAndSettle();
    expect(find.text('效率复盘与周报'), findsOneWidget);
  });
}

class _DummySecrets implements SecretStore {
  @override
  Future<bool> containsKey(String key) async => false;
  @override
  Future<void> delete(String key) async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}
