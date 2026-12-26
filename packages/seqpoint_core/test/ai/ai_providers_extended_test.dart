import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  const openAiConfig = ProviderConfig(
    id: 'openaiCompatible',
    baseUrl: 'https://example.test/v1/chat/completions',
    model: 'test-model',
  );

  test('enableCompatRetry=true 时 HTTP 400 自动去掉 response_format 重试', () async {
    final bodies = <Map<String, dynamic>>[];
    final provider = OpenAiCompatibleProvider(
      enableCompatRetry: true,
      clientFactory: () => MockClient((request) async {
        expect(request.url.path, '/v1/chat/completions');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        bodies.add(body);
        if (bodies.length == 1) {
          return http.Response('{"error":"response_format unsupported"}', 400);
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{"items":[]}'},
              },
            ],
          }),
          200,
        );
      }),
    );

    final result = await provider.complete(
      prompt: 'hi',
      schemaHint: '{"items":[]}',
      apiKey: 'k',
      config: openAiConfig,
    );
    expect(result.valueOrNull, {'items': []});
    expect(bodies, hasLength(2));
    expect(bodies[0].containsKey('response_format'), isTrue);
    expect(bodies[1].containsKey('response_format'), isFalse);
  });

  test('enableCompatRetry=true 时 reasoning 截断或空 content 自动加大 max_tokens 重试', () async {
    final bodies = <Map<String, dynamic>>[];
    final provider = OpenAiCompatibleProvider(
      enableCompatRetry: true,
      clientFactory: () => MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (bodies.length == 1) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {'content': '', 'reasoning_content': 'thinking...'},
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '```json\n{"ok":true,}\n```'},
              },
            ],
          }),
          200,
        );
      }),
    );

    final result = await provider.complete(
      prompt: 'hi',
      schemaHint: '{}',
      apiKey: 'k',
      config: openAiConfig,
    );
    expect(result.valueOrNull, {'ok': true});
    expect(bodies, hasLength(2));
    expect(bodies[1]['max_tokens'], 4096);
  });

  test('pingWithLatency、completeVision 图片校验与 512KB 上限', () async {
    var calls = 0;
    final provider = OpenAiCompatibleProvider(
      enableCompatRetry: true,
      clientFactory: () => MockClient((request) async {
        calls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final content = (body['messages'] as List).last['content'];
        if (content is List) {
          expect(content.any((e) => e['type'] == 'image_url'), isTrue);
          final pad = 'x' * 300000;
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'stop',
                  'message': {
                    'content': jsonEncode({'transcription': pad, 'items': []}),
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{}'},
              },
            ],
          }),
          200,
        );
      }),
    );

    final latency = await provider.pingWithLatency(apiKey: 'k', config: openAiConfig);
    expect(latency.valueOrNull, isNotNull);
    expect(latency.valueOrNull!.isNegative, isFalse);

    final tooMany = List.generate(
      5,
      (_) => AiImageInput(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/png'),
    );
    final beforeCalls = calls;
    expect(
      ((await provider.completeVision(
        prompt: 'ocr',
        images: tooMany,
        schemaHint: '{}',
        apiKey: 'k',
        config: openAiConfig,
      )) as Err<Map<String, Object?>>)
          .code,
      'invalid_request',
    );
    expect(
      ((await provider.completeVision(
        prompt: 'ocr',
        images: [AiImageInput(bytes: Uint8List(4 * 1024 * 1024 + 1), mimeType: 'image/png')],
        schemaHint: '{}',
        apiKey: 'k',
        config: openAiConfig,
      )) as Err<Map<String, Object?>>)
          .code,
      'invalid_request',
    );
    expect(
      ((await provider.completeVision(
        prompt: 'ocr',
        images: [AiImageInput(bytes: Uint8List.fromList([1]), mimeType: 'image/svg+xml')],
        schemaHint: '{}',
        apiKey: 'k',
        config: openAiConfig,
      )) as Err<Map<String, Object?>>)
          .code,
      'invalid_request',
    );
    expect(calls, beforeCalls);

    final visionRes = await provider.completeVision(
      prompt: 'ocr',
      images: [AiImageInput(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/png')],
      schemaHint: '{}',
      apiKey: 'k',
      config: openAiConfig,
    );
    expect(visionRes.valueOrNull, isNotNull);
    expect((visionRes.valueOrNull!['transcription'] as String).length, 300000);
  });

  test('AnthropicProvider 发送正确头与 base64 image source', () async {
    final provider = AnthropicProvider(
      clientFactory: () => MockClient((request) async {
        expect(request.url.path, '/v1/messages');
        expect(request.headers['x-api-key'], 'sk-ant');
        expect(request.headers['anthropic-version'], '2023-06-01');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final content = (body['messages'] as List).first['content'] as List;
        expect(content.any((e) => e['type'] == 'image' && e['source']['type'] == 'base64'), isTrue);
        return http.Response(
          jsonEncode({
            'stop_reason': 'end_turn',
            'content': [
              {'type': 'text', 'text': '{"transcription":"ok","items":[]}'},
            ],
          }),
          200,
        );
      }),
    );

    const cfg = ProviderConfig(
      id: 'anthropic',
      baseUrl: 'https://api.anthropic.com/v1/messages',
      model: 'claude-3-5-sonnet-20241022',
    );
    final res = await provider.completeVision(
      prompt: 'ocr',
      images: [AiImageInput(bytes: Uint8List.fromList([4, 5, 6]), mimeType: 'image/jpeg')],
      schemaHint: '{}',
      apiKey: 'sk-ant',
      config: cfg,
    );
    expect(res.valueOrNull, {'transcription': 'ok', 'items': []});
  });
}
