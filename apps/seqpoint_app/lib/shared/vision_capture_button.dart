import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../app/app_scope.dart';
import '../settings/ai_settings_page.dart';
import '../settings/ai_settings_store.dart';
import 'organize_confirm_card.dart';

enum VisionCaptureMode { newNoteWithProposal, appendDraft }

/// 多图识图拆待办入口按钮。
///
/// - [VisionCaptureMode.newNoteWithProposal]：用于 `QuickComposer`，
///   识别完成后将转录原文完整保存为新便签，再弹出 `OrganizeConfirmCard` 供用户勾选。
/// - [VisionCaptureMode.appendDraft]：用于 `NoteEditor` / `QuickCapturePage`，
///   仅通过 [onTranscription] 追加到当前草稿编辑框，不静默自动保存或覆盖草稿。
class VisionCaptureButton extends StatefulWidget {
  const VisionCaptureButton({
    super.key,
    required this.mode,
    this.onTranscription,
    this.onCreated,
    this.compact = false,
    this.color,
    this.loadSettings = AiSettingsStore.open,
    this.providerFactory,
    this.pickImages,
  });

  final VisionCaptureMode mode;
  final ValueChanged<String>? onTranscription;
  final void Function(Note note, int itemCount)? onCreated;
  final bool compact;
  final Color? color;
  final Future<AiSettingsStore> Function() loadSettings;
  final AiProviderFactory? providerFactory;
  final Future<List<AiImageInput>> Function()? pickImages;

  @override
  State<VisionCaptureButton> createState() => _VisionCaptureButtonState();
}

class _VisionCaptureButtonState extends State<VisionCaptureButton> {
  bool _busy = false;

  void _notice(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  static Future<List<AiImageInput>> _defaultPickImages() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
      allowMultiple: true,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return const [];
    if (result.files.length > aiMaxVisionImages) {
      throw ArgumentError('单次最多选择 $aiMaxVisionImages 张图片');
    }
    final images = <AiImageInput>[];
    for (final file in result.files) {
      final path = file.path;
      if (path == null) throw StateError('无法读取所选图片');
      final f = File(path);
      final size = await f.length();
      if (size > aiMaxVisionImageBytes) {
        throw ArgumentError('单张图片不能超过 4 MB');
      }
      final chunks = <int>[];
      await for (final chunk in f.openRead()) {
        if (chunks.length + chunk.length > aiMaxVisionImageBytes) {
          throw ArgumentError('单张图片不能超过 4 MB');
        }
        chunks.addAll(chunk);
      }
      final bytes = Uint8List.fromList(chunks);
      final ext = (file.extension ?? '').toLowerCase();
      final mime = switch (ext) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      images.add(AiImageInput(bytes: bytes, mimeType: mime));
    }
    return images;
  }

  Future<void> _run() async {
    final scope = AppScope.of(context);
    final database = scope.database;
    if (_busy || scope.restoring || database == null) return;
    setState(() => _busy = true);
    try {
      final store = await widget.loadSettings();
      if (!mounted) return;
      if (store.mode != AiMode.cloud) {
        _notice('请先在 AI 设置中启用云端模型后再使用识图');
        return;
      }
      final model = store.visionModel ?? store.config.model;
      final baseUrl = store.config.baseUrl;
      if (baseUrl == null || baseUrl.isEmpty || model == null || model.isEmpty) {
        _notice('请先在 AI 设置中配置服务地址和视觉模型');
        return;
      }
      final images = await (widget.pickImages ?? _defaultPickImages)();
      if (!mounted || images.isEmpty) return;

      final config = ProviderConfig(
        id: store.config.id,
        baseUrl: baseUrl,
        model: model,
      );
      final apiKey = await store.readApiKey(config);
      if (!mounted) return;
      if (apiKey == null || apiKey.isEmpty) {
        _notice('请先在 AI 设置中配置该服务的 API Key');
        return;
      }

      setState(() => _busy = false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('确认发送图片识图'),
          content: Text(
            '将把所选 ${images.length} 张图片发送至：\n'
            '${normalizeAiBaseUrl(baseUrl)}\n'
            '视觉模型：$model\n\n'
            '识别结果仅用于转录文字与建议待办，采纳前不会改动已有事项。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('发送并识图'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _busy = true);

      final provider = widget.providerFactory != null
          ? widget.providerFactory!(store.protocol, true)
          : store.createProvider(enableCompatRetry: true);
      final result = await OrganizeService(
        mode: AiMode.cloud,
        provider: provider,
        config: config,
      ).organizeImages(
        images,
        knownProjectTags:
            scope.tags.all(kind: TagKind.project).map((t) => t.name).toList(),
        apiKey: apiKey,
      );
      if (!mounted) return;
      if (result is Err<ImageOrganizeResult>) {
        _notice(switch (result.code) {
          'request_timeout' => '识图请求超时，请重试',
          'invalid_request' => '图片数量或大小超出限制',
          'invalid_proposal' || 'invalid_response' => '识图结果无效，请换用视觉模型重试',
          _ => '识图请求失败，请检查网络和密钥',
        });
        return;
      }
      final data = result.valueOrNull!;
      if (widget.mode == VisionCaptureMode.appendDraft) {
        widget.onTranscription?.call(data.transcription);
        _notice('已将识图文字追加至草稿');
        return;
      }

      final latest = AppScope.of(context);
      if (latest.restoring || !identical(latest.database, database)) {
        _notice('数据库已切换或正在恢复，请重试识图');
        return;
      }
      final note = latest.noteService.capture(
        data.transcription,
        title: data.suggestedTitle,
      );
      unawaited(latest.windows?.notifyDataChanged() ?? Future<void>.value());
      latest.sync?.requestSync();

      final proposal = OrganizeProposal(
        noteId: note.id,
        sourceContent: note.rawContent,
        noteTitle: data.suggestedTitle,
        items: data.proposal.items,
      );
      if (proposal.items.isEmpty) {
        widget.onCreated?.call(note, 0);
        _notice('已保存识图便签（未识别到明确待办）');
        return;
      }
      final acceptedCount = await Navigator.of(context).push<int>(
        MaterialPageRoute(
          builder: (preview) => Scaffold(
            appBar: AppBar(title: const Text('识图待办确认')),
            body: OrganizeConfirmCard(
              proposal: proposal,
              onCancel: () => Navigator.of(preview).pop(0),
              onAccept: (accepted) async {
                if (!mounted) return;
                final latest = AppScope.of(context);
                if (latest.restoring || !identical(latest.database, database)) {
                  _notice('数据库已切换或正在恢复，请重新打开便签再整理');
                  Navigator.of(preview).pop(0);
                  return;
                }
                final created = OrganizeApplier(database).apply(accepted);
                unawaited(
                  latest.windows?.notifyDataChanged() ?? Future<void>.value(),
                );
                latest.sync?.requestSync();
                Navigator.of(preview).pop(created.length);
              },
            ),
          ),
        ),
      );
      widget.onCreated?.call(note, acceptedCount ?? 0);
    } catch (e) {
      _notice(e is ArgumentError ? '${e.message}' : '识图失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return IconButton(
      tooltip: _busy ? '正在识图' : '识图记一笔',
      onPressed: _busy || scope.restoring || scope.database == null ? null : _run,
      icon: _busy
          ? SizedBox.square(
              dimension: widget.compact ? 14 : 18,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              Icons.document_scanner_outlined,
              size: widget.compact ? 18 : 20,
              color: widget.color,
            ),
      padding: widget.compact ? EdgeInsets.zero : null,
      constraints: widget.compact
          ? const BoxConstraints.tightFor(width: 32, height: 32)
          : null,
    );
  }
}
