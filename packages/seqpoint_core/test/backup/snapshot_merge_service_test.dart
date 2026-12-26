import 'dart:io';

import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('SnapshotMergeService 兼容迁移 v13 旧快照、不改动源文件、按标签角色对齐并防行号错位', () async {
    final dir = await Directory.systemTemp.createTemp('seqpoint-merge-');
    addTearDown(() => dir.delete(recursive: true));
    final snapFile = File('${dir.path}/old-v13.snapshot.db');
    final now = DateTime.utc(2026, 12, 26, 9, 0);

    // 构造 v13 旧快照（手动执行 migrations 1..13）
    final legacy = SeqDatabase.open(snapFile.path);
    for (var v = 1; v <= 13; v++) {
      for (final sql in migrations[v]!) {
        legacy.raw.execute(sql);
      }
      legacy.raw.execute('PRAGMA user_version = $v');
    }
    legacy.raw.execute(
      'INSERT INTO tags (id, name, logical_name, kind, builtin, sort) '
      "VALUES ('src-builtin-0', '旧行动', '行动', 'type', 1, 0), "
      "('src-proj-1', '研发', NULL, 'project', 0, 999)",
    );
    legacy.raw.execute(
      'INSERT INTO notes (id, kind, status, raw_content, title, pinned, created_at, updated_at) '
      "VALUES ('n-live', 'text', 'active', '快照旧正文', '现有便签', 0, ?, ?), "
      "('n-missing', 'text', 'active', '丢失的便签', '缺失便签', 0, ?, ?)",
      [encodeTime(now), encodeTime(now), encodeTime(now), encodeTime(now)],
    );
    legacy.raw.execute(
      'INSERT INTO items (id, note_id, line_index, title, status, priority, source, created_at, updated_at) '
      "VALUES ('i-live-miss', 'n-live', 0, '旧便签缺失待办', 'todo', 'p1', 'manual', ?, ?), "
      "('i-miss', 'n-missing', 0, '缺失便签待办', 'todo', 'p4', 'manual', ?, ?)",
      [encodeTime(now), encodeTime(now), encodeTime(now), encodeTime(now)],
    );
    legacy.raw.execute(
      "INSERT INTO item_tags (item_id, tag_id) VALUES ('i-miss', 'src-builtin-0'), ('i-miss', 'src-proj-1')",
    );
    legacy.raw.execute(
      'INSERT INTO reminders (id, item_id, mode, offset_minutes, is_strong, enabled) '
      "VALUES ('r-miss', 'i-miss', 'relative', -30, 1, 1)",
    );
    legacy.close();
    final originalBytes = snapFile.readAsBytesSync();

    // 目标 v14 库
    final target = SeqDatabase.inMemory()..migrate();
    addTearDown(target.close);
    final tags = TagRepository(target)..ensureBuiltins();
    final existingProj = tags.upsert(name: '研发', kind: TagKind.project);
    final notes = NoteRepository(target);
    notes.insert(
      Note(
        id: 'n-live',
        kind: NoteKind.text,
        status: NoteStatus.active,
        rawContent: '本地最新正文，不应被覆盖',
        title: '现有便签',
        createdAt: now,
        updatedAt: now.add(const Duration(hours: 1)),
      ),
    );
    notes.insert(
      Note(
        id: 'n-deleted',
        kind: NoteKind.text,
        status: NoteStatus.active,
        rawContent: '已被软删',
        createdAt: now,
        updatedAt: now,
        deletedAt: now,
      ),
    );

    final result = await SnapshotMergeService(target).mergeFrom(snapFile);
    expect(snapFile.readAsBytesSync(), originalBytes);
    expect(result.notesAdded, 1);
    expect(result.itemsAdded, 2);
    expect(result.tagsAdded, 0);

    // 现有便签正文保留不被覆盖
    expect(notes.byId('n-live')!.rawContent, '本地最新正文，不应被覆盖');
    // 该便签下找回的缺失事项 lineIndex 必须置空为 null 防行号错位
    final items = ItemRepository(target);
    expect(items.byId('i-live-miss')!.lineIndex, isNull);
    // 缺失便签与事项、标签、提醒完整找回且未重复建标签
    expect(notes.byId('n-missing')!.rawContent, '丢失的便签');
    expect(items.tagIdsOf('i-miss'), contains(existingProj.id));
    expect(tags.all().where((t) => t.name == '研发'), hasLength(1));
    expect(ReminderRepository(target).forItem('i-miss'), hasLength(1));
  });
}
