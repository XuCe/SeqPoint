import 'dart:typed_data';

import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('isTrustedProjectTag 拦截模型凭空捏造的标签', () {
    expect(
      isTrustedProjectTag(
        '项目A',
        sourceText: '随便写写',
        knownProjectTags: const ['项目A'],
        occurrenceCount: 1,
      ),
      isTrue,
    );
    expect(
      isTrustedProjectTag(
        '迁移',
        sourceText: '下周做服务器迁移',
        knownProjectTags: const [],
        occurrenceCount: 1,
      ),
      isTrue,
    );
    expect(
      isTrustedProjectTag(
        '新项目',
        sourceText: '没有这个词',
        knownProjectTags: const [],
        occurrenceCount: 2,
      ),
      isTrue,
    );
    expect(
      isTrustedProjectTag(
        '脑补标签',
        sourceText: '没有这个词',
        knownProjectTags: const [],
        occurrenceCount: 1,
      ),
      isFalse,
    );
  });

  test('云端整理对显式相对时长强制使用本地时钟锚定 dueAt', () async {
    final now = DateTime(2026, 12, 26, 10, 0);
    final note = Note(
      id: 'n-rel',
      kind: NoteKind.text,
      status: NoteStatus.active,
      rawContent: '2小时后提交方案',
      createdAt: now,
      updatedAt: now,
    );
    final provider = _StubAiProvider(
      completeResult: {
        'items': [
          {
            'title': '提交方案',
            'lineIndex': 0,
            'important': false,
            'dueAt': '2026-12-27T09:00:00Z', // 模型算错
          },
        ],
      },
    );
    final res = await OrganizeService(
      mode: AiMode.cloud,
      provider: provider,
      config: const ProviderConfig(
        id: 'openaiCompatible',
        baseUrl: 'https://example.test/v1',
        model: 'm',
      ),
      clock: FakeClock(now),
    ).organize(note, apiKey: 'secret');
    final item = res.valueOrNull!.items.single;
    expect(item.dueAt, now.add(const Duration(hours: 2)));
  });

  test('organizeImages 提取完整转录并生成绑定行号的候选提案', () async {
    final now = DateTime(2026, 12, 26, 10, 0);
    final provider = _StubAiProvider(
      visionResult: {
        'title': '群聊待办',
        'transcription': '张三：明早9点发报价\n李四：收到，周五前确认合同',
        'items': [
          {'title': '发报价', 'lineIndex': 0, 'important': true},
          {'title': '确认合同', 'lineIndex': 1, 'important': false},
        ],
      },
    );
    final result = await OrganizeService(
      mode: AiMode.cloud,
      provider: provider,
      config: const ProviderConfig(
        id: 'openaiCompatible',
        baseUrl: 'https://example.test/v1',
        model: 'glm-4v-flash',
      ),
      clock: FakeClock(now),
    ).organizeImages(
      [AiImageInput(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/png')],
      hintText: '关注报价',
      knownProjectTags: const ['报价'],
      apiKey: 'secret',
    );
    final value = result.valueOrNull!;
    expect(value.suggestedTitle, '群聊待办');
    expect(value.transcription, '张三：明早9点发报价\n李四：收到，周五前确认合同');
    expect(value.proposal.sourceContent, value.transcription);
    expect(value.proposal.items.map((e) => e.lineIndex), [0, 1]);
  });
}

class _StubAiProvider implements AiProvider, AiVisionProvider {
  _StubAiProvider({this.completeResult, this.visionResult});
  final Map<String, Object?>? completeResult;
  final Map<String, Object?>? visionResult;

  @override
  String get id => 'openaiCompatible';

  @override
  Future<Result<Map<String, Object?>>> complete({
    required String prompt,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async =>
      Ok(completeResult ?? const {'items': []});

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
      Ok(visionResult ?? const {'transcription': '', 'items': []});
}
