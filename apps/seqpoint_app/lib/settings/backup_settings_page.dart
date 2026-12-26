import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../theme/seq_tokens.dart';
import 'settings_scaffold.dart';

/// 备份与导出：每日自动滚动快照、手动本机快照、无损合并/替换双选恢复与导出。
class BackupSettingsPage extends StatefulWidget {
  const BackupSettingsPage({super.key});
  @override
  State<BackupSettingsPage> createState() => _BackupSettingsPageState();
}

class _BackupSettingsPageState extends State<BackupSettingsPage> {
  bool _busy = false;
  bool _dialogOpen = false;
  Future<List<Snapshot>>? _snapshotList;
  Future<List<Snapshot>>? _autoBackupList;
  SeqDatabase? _snapshotDatabase;

  Future<Directory> _snapshotDirectory() async {
    final directory = await getApplicationSupportDirectory();
    return Directory('${directory.path}/snapshots');
  }

  Future<Directory> _autoBackupDirectory() async {
    final directory = await getApplicationSupportDirectory();
    return Directory('${directory.path}/auto-backups');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final database = AppScope.of(context).database;
    if (database != _snapshotDatabase) {
      _snapshotDatabase = database;
      _snapshotList = database == null
          ? null
          : _snapshotDirectory().then(SnapshotService(database).list);
      _autoBackupList = database == null
          ? null
          : _autoBackupDirectory().then(SnapshotService(database).list);
    }
  }

  void _refreshLists() {
    final database = AppScope.of(context).database;
    if (database == null) return;
    setState(() {
      _snapshotList = _snapshotDirectory().then(SnapshotService(database).list);
      _autoBackupList =
          _autoBackupDirectory().then(SnapshotService(database).list);
    });
  }

  bool get _mobile =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  Future<void> _backup() async {
    final database = AppScope.of(context).database;
    if (_busy || database == null) return;
    setState(() => _busy = true);
    String message;
    try {
      final directory = await _snapshotDirectory();
      final service = SnapshotService(database);
      final snapshot = await service.createManual(directory);
      final all = await service.list(directory);
      if (mounted) {
        setState(() {
          _snapshotList = Future.value(all);
        });
      }
      message = '已生成未加密本机快照：${snapshot.file.path}';
    } catch (error) {
      message = '备份失败：$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _pickRestore() async {
    if (_busy || AppScope.of(context).restoring) return;
    File? source;
    setState(() => _busy = true);
    try {
      final selected = await FilePicker.pickFiles(dialogTitle: '选择本机快照');
      if (selected == null || selected.files.isEmpty) return;
      final path = selected.files.single.path;
      if (path == null) throw StateError('无法读取所选快照文件');
      source = File(path);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text('选择快照失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (source != null && mounted) await _confirmRestore(source);
  }

  Future<void> _confirmRestore(File source) async {
    final scope = AppScope.of(context);
    final restore = scope.restoreSnapshot;
    final merge = scope.mergeSnapshot;
    if (_busy || _dialogOpen || scope.restoring || (restore == null && merge == null)) return;
    _dialogOpen = true;
    String? choice;
    try {
      final version = SnapshotService.validate(source);
      choice = await showDialog<String>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('确认恢复本机快照'),
          content: SingleChildScrollView(
            child: Text(
              '${source.path}\n'
              '${(source.lengthSync() / 1024).toStringAsFixed(1)} KB · 格式 v$version · 校验通过\n'
              '文件修改时间：${source.lastModifiedSync().toLocal()}\n\n'
              '· 合并恢复（推荐）：仅找回缺失或已删除的便签与事项，不覆盖本地新数据，不断开同步。'
              '找回的便签与事项会经同步队列发送至已配对设备；提醒与本机周期/挂起/强闹钟设置仅保留在本机。\n\n'
              '· 确认恢复（替换恢复）：替换当前数据库，恢复前先保留一份未加密保护快照，并断开同步（需重新配对）。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(),
              child: const Text('取消'),
            ),
            if (merge != null)
              OutlinedButton(
                onPressed: () => Navigator.of(dialog).pop('merge'),
                child: const Text('合并恢复'),
              ),
            if (restore != null)
              FilledButton(
                onPressed: () => Navigator.of(dialog).pop('replace'),
                child: const Text('确认恢复'),
              ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text('恢复失败，当前数据已保留：$error')));
      }
      return;
    } finally {
      _dialogOpen = false;
    }
    if (choice == null || !mounted) return;
    setState(() => _busy = true);
    try {
      if (choice == 'merge' && merge != null) {
        await merge(source);
      } else if (choice == 'replace' && restore != null) {
        await restore(source);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text('恢复失败，当前数据已保留：$error')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(bool markdown) async {
    final database = AppScope.of(context).database;
    if (_busy || database == null) return;
    setState(() => _busy = true);
    String message;
    try {
      if (_mobile) {
        message = await _saveMobile(database, markdown);
      } else {
        final path = await FilePicker.getDirectoryPath(dialogTitle: '选择导出位置');
        if (path == null) {
          message = '未选择或无法访问导出位置';
        } else {
          final Exporter exporter =
              markdown ? MarkdownExporter(database) : JsonExporter(database);
          final result = await exporter.export(Directory(path));
          message = '已导出至 ${markdown ? result.parent.path : result.path}';
        }
      }
    } catch (error) {
      message = '导出失败：$error';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<String> _saveMobile(SeqDatabase database, bool markdown) async {
    final archive = Archive();
    if (markdown) {
      for (final entry in MarkdownExporter(database).build().entries) {
        archive.addFile(ArchiveFile.string(entry.key, entry.value));
      }
    }
    final bytes = Uint8List.fromList(
      markdown
          ? ZipEncoder().encode(archive)
          : utf8.encode(
              const JsonEncoder.withIndent('  ')
                  .convert(JsonExporter(database).build()),
            ),
    );
    final name = 'seqpoint-export-${newId()}.${markdown ? 'zip' : 'json'}';
    final copy = defaultTargetPlatform == TargetPlatform.iOS
        ? File('${(await getApplicationDocumentsDirectory()).path}/$name')
        : null;
    if (copy != null && await copy.exists()) throw StateError('导出副本已存在');
    try {
      final result = await FilePicker.saveFile(fileName: name, bytes: bytes);
      return result == null ? '未选择或未完成系统保存' : '已交由系统保存，请在文件应用中确认';
    } finally {
      if (copy != null && await copy.exists()) await copy.delete();
    }
  }

  Widget _snapshotRows(
    Future<List<Snapshot>>? future, {
    required bool enabled,
    required bool canRestore,
    required String emptyText,
    bool useFileModifiedTime = false,
    String errorText = '无法读取本机快照',
  }) =>
      FutureBuilder<List<Snapshot>>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ListTile(
              title: Text(errorText),
              subtitle: Text('${snapshot.error}'),
            );
          }
          final all = snapshot.data;
          if (all == null) {
            return ListTile(
              title: Text(enabled ? '正在读取本机快照' : '本机数据未就绪'),
            );
          }
          if (all.isEmpty) {
            return ListTile(
              leading: const Icon(
                Icons.inbox_outlined,
                size: 20,
                color: SeqTokens.inkFaint,
              ),
              title: Text(emptyText),
            );
          }
          return Column(
            children: [
              for (final entry in all)
                ListTile(
                  leading: const Icon(
                    Icons.inventory_2_outlined,
                    size: 20,
                    color: SeqTokens.inkSoft,
                  ),
                  title: Text(_stamp(
                    useFileModifiedTime
                        ? entry.file.lastModifiedSync()
                        : entry.createdAt,
                  )),
                  subtitle: Text(
                    'SQLite · 未校验（恢复前校验）\n'
                    '${(entry.bytes / 1024).toStringAsFixed(1)} KB\n${entry.file.path}',
                    style: const TextStyle(fontSize: 12.5, height: 1.5),
                  ),
                  isThreeLine: true,
                  trailing:
                      canRestore ? const Icon(Icons.restore, size: 18) : null,
                  onTap: _busy || !canRestore
                      ? null
                      : () => _confirmRestore(entry.file),
                ),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final enabled = scope.database != null && !scope.restoring;
    final canRestore =
        enabled && (scope.restoreSnapshot != null || scope.mergeSnapshot != null);
    return SettingsScaffold(
      title: '备份与恢复',
      busy: _busy,
      footnote: 'JSON / Markdown 为未加密的可读导出，含未删除便签（含已揭走）、'
          '事项及关联标签，不含密钥，不能用于快照恢复。'
          '本机快照不包含系统安全存储中的可用凭据及外部附件。',
      children: [
        SettingsCard(
          icon: Icons.history_rounded,
          title: '未加密本机快照',
          subtitle: '把整个数据库另存一份独立副本，不覆盖、不自动删除。'
              '恢复前先校验，可选无损合并恢复或完整替换恢复。',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(62, 4, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy || !enabled ? null : _backup,
                    style: FilledButton.styleFrom(
                      backgroundColor: SeqTokens.ink,
                      foregroundColor: SeqTokens.paper,
                    ),
                    icon: const Icon(Icons.save_outlined, size: 18),
                    label: const Text('立即备份'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy || !canRestore ? null : _pickRestore,
                    icon: const Icon(Icons.folder_open_outlined, size: 18),
                    label: const Text('从本机快照恢复'),
                  ),
                  IconButton(
                    tooltip: '刷新快照列表',
                    onPressed: _busy || !enabled ? null : _refreshLists,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(62, 0, 16, 6),
              child: Text(
                '点击快照可选择“合并恢复”或“确认恢复”；JSON 和 Markdown 不能用于恢复',
                style: TextStyle(fontSize: 12.5, color: SeqTokens.inkMuted),
              ),
            ),
            const Divider(height: 1, color: SeqTokens.lineSoft),
            _snapshotRows(
              _snapshotList,
              enabled: enabled,
              canRestore: canRestore,
              emptyText: '尚无本机快照',
            ),
          ],
        ),
        SettingsCard(
          icon: Icons.ios_share_rounded,
          title: '导出',
          subtitle: '导出成别的软件也能读的格式。未加密，只用于迁移和查看，不能用于恢复。',
          children: [
            ListTile(
              contentPadding: const EdgeInsets.fromLTRB(62, 0, 16, 0),
              title: const Text('导出为 Markdown'),
              subtitle: Text(
                _mobile
                    ? 'ZIP压缩包，内含便签和独立事项的Markdown文件'
                    : '一张便签一个文件，别的笔记软件也能读',
              ),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: _busy || !enabled ? null : () => _export(true),
            ),
            ListTile(
              contentPadding: const EdgeInsets.fromLTRB(62, 0, 16, 4),
              title: const Text('导出为 JSON'),
              subtitle: const Text('完整的结构化数据，包含已揭走的便签'),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: _busy || !enabled ? null : () => _export(false),
            ),
          ],
        ),
        SettingsCard(
          icon: Icons.autorenew_rounded,
          title: '每日自动备份（保留最近 7 天）',
          subtitle: '应用启动后若当日尚未备份，将自动在独立的 auto-backups/ 目录生成一致性快照并轮转保留最近 7 份。',
          children: [
            _snapshotRows(
              _autoBackupList,
              enabled: enabled,
              canRestore: canRestore,
              emptyText: '尚无每日自动备份',
              useFileModifiedTime: true,
              errorText: '无法读取每日自动备份',
            ),
          ],
        ),
      ],
    );
  }

  static String _stamp(DateTime t) {
    t = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }
}
