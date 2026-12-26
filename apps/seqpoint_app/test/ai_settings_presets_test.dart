import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seqpoint_app/settings/ai_settings_page.dart';
import 'package:seqpoint_app/settings/ai_settings_store.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('AiSettingsStore 归一化 /chat/completions 后缀保证密钥键一致', () async {
    final prefs = await SharedPreferences.getInstance();
    final secrets = _MemorySecrets();
    final store = AiSettingsStore(prefs, secrets);
    await store.save(
      mode: AiMode.cloud,
      presetId: 'zhipu',
      protocol: AiProtocol.openaiCompatible,
      baseUrl: 'https://open.bigmodel.cn/api/paas/v4/chat/completions',
      model: 'glm-4-flash',
      visionModel: 'glm-4v-flash',
      apiKey: 'sk-zhipu-1',
    );
    expect(store.presetId, 'zhipu');
    expect(store.visionModel, 'glm-4v-flash');
    expect(
      await store.readApiKey(
        const ProviderConfig(
          id: 'openaiCompatible',
          baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
          model: 'glm-4-flash',
        ),
      ),
      'sk-zhipu-1',
    );

    await store.save(
      mode: AiMode.cloud,
      presetId: 'claude',
      protocol: AiProtocol.anthropic,
      baseUrl: 'https://api.anthropic.com/v1/messages',
      model: 'claude-3-5-sonnet-20241022',
      apiKey: 'sk-ant',
    );
    expect(store.config.id, 'anthropic');
    expect(store.protocol, AiProtocol.anthropic);
  });

  testWidgets('AiSettingsPage 预设填充、测速延迟与未测速保存文案', (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final prefs = await SharedPreferences.getInstance();
    final store = AiSettingsStore(prefs, _MemorySecrets());
    await tester.pumpWidget(
      MaterialApp(
        home: AiSettingsPage(
          loadSettings: () async => store,
          providerFactory: (_, _) => _FastLatencyProvider(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('云端模型'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('智谱 GLM'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('ai-base-url'))).controller!.text,
      'https://open.bigmodel.cn/api/paas/v4',
    );
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('ai-model'))).controller!.text,
      'glm-4-flash',
    );

    await tester.enterText(find.byKey(const ValueKey('ai-key')), 'sk-test');
    await tester.ensureVisible(find.text('测试连接'));
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(find.textContaining('连接成功'), findsOneWidget);
    expect(find.textContaining('ms'), findsOneWidget);

    await tester.ensureVisible(find.text('保存配置'));
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('启用并保存'));
    await tester.pumpAndSettle();
    expect(find.text('配置已保存（未测试连接）'), findsOneWidget);
  });
}

class _MemorySecrets implements SecretStore {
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

class _FastLatencyProvider implements AiProvider, AiLatencyProbe {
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
  Future<Result<Duration>> pingWithLatency({
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async =>
      const Ok(Duration(milliseconds: 128));
}
