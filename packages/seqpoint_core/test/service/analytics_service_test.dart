import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('AnalyticsService 计算指标、排行、趋势并导出 UTF-8 BOM CSV 与 Markdown', () {
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final now = DateTime(2026, 12, 26, 18, 0);
    final clock = FakeClock(now);
    final items = ItemRepository(db, clock: clock);
    final tags = TagRepository(db)..ensureBuiltins();
    final proj = tags.upsert(name: '迁移', kind: TagKind.project);

    final i1 = items.insert(
      Item(
        id: 'a1',
        title: '完成, "备份"\n验证',
        status: ItemStatus.done,
        priority: Priority.p1,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 25, 18),
        completedAt: DateTime(2026, 12, 25, 16),
        createdAt: DateTime(2026, 12, 25, 12),
        updatedAt: DateTime(2026, 12, 25, 16),
      ),
    );
    items.addTag(i1.id, proj.id);

    items.insert(
      Item(
        id: 'a2',
        title: '延迟上线',
        status: ItemStatus.done,
        priority: Priority.p0,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 24, 12),
        completedAt: DateTime(2026, 12, 24, 16),
        createdAt: DateTime(2026, 12, 24, 10),
        updatedAt: DateTime(2026, 12, 24, 16),
      ),
    );
    items.insert(
      Item(
        id: 'a3',
        title: '仍逾期任务',
        status: ItemStatus.todo,
        priority: Priority.p4,
        source: ItemSource.manual,
        dueAt: DateTime(2026, 12, 25, 9),
        createdAt: DateTime(2026, 12, 24, 9),
        updatedAt: DateTime(2026, 12, 24, 9),
      ),
    );

    final service = AnalyticsService(db);
    final summary = service.summarize(
      AnalyticsRange.preset(AnalyticsRangePreset.week, now),
      now: now,
    );
    expect(summary.total, 3);
    expect(summary.done, 2);
    expect(summary.todo, 1);
    expect(summary.overdue, 1);
    expect(summary.completionRate, closeTo(2 / 3, 0.001));
    expect(summary.onTimeRate, closeTo(0.5, 0.001));
    expect(summary.avgTurnaroundHours, closeTo(5.0, 0.01));
    expect(summary.tagStats.first.tagName, '迁移');
    expect(summary.trendBuckets, isNotEmpty);

    final csv = service.exportCsv(summary);
    expect(csv.startsWith('\uFEFF'), isTrue);
    expect(csv, contains('"完成, ""备份""\n验证"'));

    final md = service.exportMarkdown(summary);
    expect(md, contains('| 指标 | 数值 |'));
    expect(md, contains('#迁移'));

    final report = service.buildLocalReport(summary);
    expect(report, contains('阶段完成概览'));
    expect(report, contains('仍逾期任务'));
  });
}
