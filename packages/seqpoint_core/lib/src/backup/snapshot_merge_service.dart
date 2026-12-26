import 'dart:io';

import 'package:path/path.dart' as p;

import '../db/database.dart';
import '../model/enums.dart';
import '../model/item.dart';
import '../model/note.dart';
import '../model/reminder.dart';
import '../model/tag.dart';
import '../repo/item_repository.dart';
import '../repo/mappers.dart';
import '../repo/note_repository.dart';
import '../repo/reminder_repository.dart';
import '../repo/tag_repository.dart';
import '../util/clock.dart';
import '../util/ids.dart';
import 'snapshot_service.dart';

/// 无损合并恢复的结果统计。
class SnapshotMergeResult {
  const SnapshotMergeResult({
    required this.tagsAdded,
    required this.notesAdded,
    required this.notesRestored,
    required this.itemsAdded,
    required this.itemsRestored,
  });

  final int tagsAdded;
  final int notesAdded;
  final int notesRestored;
  final int itemsAdded;
  final int itemsRestored;
}

/// 无损合并恢复服务。
///
/// 在临时副本上将 `v1..v13` 旧快照升级到当前格式后只读提取，不改动源快照字节；
/// 仅找回目标库缺失或已软删的数据，绝不覆盖目标库当前活跃的便签与事项。
///
/// 同步传播边界：`notes`/`items`（不含 `v14` 本机扩展列）/`tags`/`item_tags`
/// 会通过正常仓储层经 `SyncOutbox` 同步至已配对设备；`reminders` 表与
/// `recurrence`/`suspended_until`/`alarm_override` 仅在本机生效。
class SnapshotMergeService {
  SnapshotMergeService(this._targetDb, {Clock clock = const SystemClock()})
      : _clock = clock;

  final SeqDatabase _targetDb;
  final Clock _clock;

  Future<SnapshotMergeResult> mergeFrom(File snapshot) async {
    SnapshotService.validate(snapshot);
    final staging = await Directory.systemTemp.createTemp('seqpoint-merge-');
    final copyFile = File(p.join(staging.path, 'source.db'));

    late final List<Tag> srcTags;
    late final List<Note> srcNotes;
    late final List<Item> srcItems;
    late final List<({String itemId, String tagId})> srcItemTags;
    late final List<Reminder> srcReminders;

    try {
      await snapshot.copy(copyFile.path);
      final srcDb = SeqDatabase.open(copyFile.path);
      try {
        srcDb.migrate();
        srcTags = srcDb.raw.select('SELECT * FROM tags').map(RowMappers.tag).toList();
        srcNotes = srcDb.raw.select('SELECT * FROM notes').map(RowMappers.note).toList();
        srcItems = srcDb.raw.select('SELECT * FROM items').map(RowMappers.item).toList();
        srcItemTags = [
          for (final row in srcDb.raw.select('SELECT item_id, tag_id FROM item_tags'))
            (
              itemId: row['item_id'] as String,
              tagId: row['tag_id'] as String,
            ),
        ];
        srcReminders = srcDb.raw
            .select('SELECT * FROM reminders')
            .map(RowMappers.reminder)
            .toList();
      } finally {
        srcDb.close();
      }
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }

    return _targetDb.transaction(() {
      final now = _clock.now();
      final tagRepo = TagRepository(_targetDb);
      final noteRepo = NoteRepository(_targetDb, clock: _clock);
      final itemRepo = ItemRepository(_targetDb, clock: _clock);
      final reminderRepo = ReminderRepository(_targetDb);

      var tagsAdded = 0;
      var notesAdded = 0;
      var notesRestored = 0;
      var itemsAdded = 0;
      var itemsRestored = 0;

      // 1. 全量读取本地标签，按内置角色与 (kind, logical_name ?? name) 对齐。
      final localTags = tagRepo.all();
      final localTagIds = localTags.map((t) => t.id).toSet();
      final byBuiltinRole = <int, Tag>{};
      final byKindLogical = <(TagKind, String), Tag>{};
      for (final tag in localTags) {
        final role = builtinTypeRole(
          tag.id,
          kind: tag.kind.dbValue,
          builtin: tag.builtin ? 1 : 0,
          sort: tag.sort,
        );
        if (role != null) byBuiltinRole[role] = tag;
        byKindLogical[(tag.kind, tag.logicalName ?? tag.name)] = tag;
      }

      final tagIdMap = <String, String>{};
      for (final srcTag in srcTags) {
        final role = builtinTypeRole(
          srcTag.id,
          kind: srcTag.kind.dbValue,
          builtin: srcTag.builtin ? 1 : 0,
          sort: srcTag.sort,
        );
        Tag? matched = role == null ? null : byBuiltinRole[role];
        final logicalKey = (srcTag.kind, srcTag.logicalName ?? srcTag.name);
        matched ??= byKindLogical[logicalKey];
        if (matched == null && srcTag.kind == TagKind.type) {
          final builtinIdx = builtinTypeTags.indexOf(srcTag.logicalName ?? srcTag.name);
          if (builtinIdx >= 0) matched = byBuiltinRole[builtinIdx];
        }
        if (matched != null) {
          tagIdMap[srcTag.id] = matched.id;
          continue;
        }
        final created = tagRepo.upsert(
          name: srcTag.logicalName ?? srcTag.name,
          kind: srcTag.kind,
          color: srcTag.color,
        );
        byKindLogical[logicalKey] = created;
        tagIdMap[srcTag.id] = created.id;
        if (localTagIds.add(created.id)) {
          tagsAdded++;
        }
      }

      // 2. 直接查询全部未删除便签 ID（规避 closed() 默认 limit: 200 截断导致丢事项）。
      final keptLiveNotes = <String>{};
      final liveNoteIds = <String>{
        for (final row in _targetDb.raw.select(
          'SELECT id FROM notes WHERE deleted_at IS NULL',
        ))
          row['id'] as String,
      };

      for (final srcNote in srcNotes) {
        if (srcNote.deletedAt != null) continue;
        final existing = noteRepo.byId(srcNote.id);
        if (existing == null) {
          noteRepo.insert(srcNote);
          liveNoteIds.add(srcNote.id);
          notesAdded++;
        } else if (existing.deletedAt != null) {
          noteRepo.update(existing.copyWith(clearDeletedAt: true, updatedAt: now));
          liveNoteIds.add(existing.id);
          notesRestored++;
        } else {
          keptLiveNotes.add(existing.id);
          liveNoteIds.add(existing.id);
        }
      }

      // 3. 合并未删除的事项及其关联标签与本机提醒。
      final tagsBySrcItem = <String, List<String>>{};
      for (final link in srcItemTags) {
        final mapped = tagIdMap[link.tagId];
        if (mapped != null) {
          (tagsBySrcItem[link.itemId] ??= []).add(mapped);
        }
      }
      final remindersBySrcItem = <String, List<Reminder>>{};
      for (final r in srcReminders) {
        (remindersBySrcItem[r.itemId] ??= []).add(r);
      }

      for (final srcItem in srcItems) {
        if (srcItem.deletedAt != null) continue;
        final noteId = srcItem.noteId;
        if (noteId != null && !liveNoteIds.contains(noteId)) continue;

        final existing = itemRepo.byId(srcItem.id);
        if (existing == null) {
          // 所属便签在本地保留了新正文时，强制置空 lineIndex 防止行号错位绑定。
          final detachLine = noteId != null && keptLiveNotes.contains(noteId);
          itemRepo.insert(
            detachLine ? srcItem.copyWith(clearLineIndex: true) : srcItem,
          );
          for (final mappedTagId in tagsBySrcItem[srcItem.id] ?? const <String>[]) {
            itemRepo.addTag(srcItem.id, mappedTagId);
          }
          for (final r in remindersBySrcItem[srcItem.id] ?? const <Reminder>[]) {
            final safeId = reminderRepo.byId(r.id) == null ? r.id : newId();
            reminderRepo.insert(
              Reminder(
                id: safeId,
                itemId: r.itemId,
                mode: r.mode,
                triggerAt: r.triggerAt,
                offsetMinutes: r.offsetMinutes,
                isStrong: r.isStrong,
                snoozeCount: r.snoozeCount,
                lastFiredAt: r.lastFiredAt,
                feedback: r.feedback,
                enabled: r.enabled,
                hlc: r.hlc,
              ),
            );
          }
          itemsAdded++;
        } else if (existing.deletedAt != null &&
            (existing.noteId == null || liveNoteIds.contains(existing.noteId))) {
          final shouldClearLine = existing.noteId != null &&
              keptLiveNotes.contains(existing.noteId);
          itemRepo.update(existing.copyWith(
            clearDeletedAt: true,
            clearLineIndex: shouldClearLine,
            updatedAt: now,
          ));
          itemsRestored++;
        }
      }

      return SnapshotMergeResult(
        tagsAdded: tagsAdded,
        notesAdded: notesAdded,
        notesRestored: notesRestored,
        itemsAdded: itemsAdded,
        itemsRestored: itemsRestored,
      );
    });
  }
}
