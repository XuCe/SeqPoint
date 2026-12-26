import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/app/app_scope.dart';
import 'package:seqpoint_app/app/bootstrap.dart';
import 'package:seqpoint_app/settings/ai_settings_store.dart';
import 'package:seqpoint_app/shared/organize_confirm_card.dart';
import 'package:seqpoint_app/shared/vision_capture_button.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<AiSettingsStore> configuredStore() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = AiSettingsStore(prefs, _Secrets());
    await store.save(
      mode: AiMode.cloud,
      presetId: 'zhipu',
      protocol: AiProtocol.openaiCompatible,
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
      model: 'glm-4-flash',
      visionModel: 'glm-4v-flash',
      apiKey: 'sk-vision',
    );
    return store;
  }

  testWidgets('newNoteWithProposal 弹出隐私确认后保存转录并进入确认卡', (tester) async {
    final boot = await Bootstrap.run();
    addTearDown(boot.dispose);
    final store = await configuredStore();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          child: Scaffold(
            body: VisionCaptureButton(
              mode: VisionCaptureMode.newNoteWithProposal,
              loadSettings: () async => store,
              providerFactory: (_, _) => _FakeVisionProvider(),
              pickImages: () async => [
                AiImageInput(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/png'),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('识图记一笔'));
    await tester.pumpAndSettle();
    expect(find.textContaining('glm-4v-flash'), findsOneWidget);
    expect(find.textContaining('1 张图片'), findsOneWidget);
    await tester.tap(find.text('发送并识图'));
    await tester.pumpAndSettle();
    expect(find.byType(OrganizeConfirmCard), findsOneWidget);
    expect(
      boot.notes.active().any((n) => n.rawContent == '发报价给张三'),
      isTrue,
    );
  });

  testWidgets('appendDraft 仅回调追加转录不新建便签', (tester) async {
    final boot = await Bootstrap.run();
    addTearDown(boot.dispose);
    final beforeCount = boot.notes.active().length;
    String? appended;
    final store = await configuredStore();
    await tester.pumpWidget(
      MaterialApp(
        home: AppScope(
          noteService: boot.noteService,
          notes: boot.notes,
          items: boot.items,
          tags: boot.tags,
          search: boot.search,
          database: boot.db,
          child: Scaffold(
            body: VisionCaptureButton(
              mode: VisionCaptureMode.appendDraft,
              loadSettings: () async => store,
              providerFactory: (_, _) => _FakeVisionProvider(),
              pickImages: () async => [
                AiImageInput(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/png'),
              ],
              onTranscription: (text) => appended = text,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('识图记一笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送并识图'));
    await tester.pumpAndSettle();
    expect(appended, '发报价给张三');
    expect(boot.notes.active(), hasLength(beforeCount));
  });
}

class _Secrets implements SecretStore {
  final _map = <String, String>{};
  @override
  Future<bool> containsKey(String key) async => _map.containsKey(key);
  @override
  Future<void> delete(String key) async => _map.remove(key);
  @override
  Future<String?> read(String key) async => _map[key];
  @override
  Future<void> write(String key, String value) async => _map[key] = value;
}

class _FakeVisionProvider implements AiProvider, AiVisionProvider {
  @override
  String get id => 'openaiCompatible';
  @override
  Future<Result<Map<String, Object?>>> complete({
    required String prompt,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async =>
      const Ok({});
  @override
  Future<Result<void>> ping({
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async =>
      const Ok(null);
  @override
  Future<Result<Map<String, Object?>>> completeVision({
    required String prompt,
    required List<AiImageInput> images,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async =>
      const Ok({
        'title': '识图笔记',
        'transcription': '发报价给张三',
        'items': [
          {'title': '发报价给张三', 'lineIndex': 0, 'important': true},
        ],
      });
}
