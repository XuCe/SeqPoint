import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../util/result.dart';
import 'ai_json_repair.dart';
import 'ai_presets.dart';
import 'ai_provider.dart';
import 'openai_compatible_provider.dart';

/// Anthropic Messages 协议实现（`/v1/messages`）。
class AnthropicProvider
    implements AiProvider, AiLatencyProbe, AiVisionProvider, AiMarkdownProvider {
  AnthropicProvider({http.Client Function()? clientFactory})
      : _clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() _clientFactory;
  static const _maxResponseBytes = 524288;

  @override
  String get id => 'anthropic';

  Uri? _endpoint(ProviderConfig config, String apiKey) {
    final normalized = normalizeAiBaseUrl(config.baseUrl ?? '');
    final base = Uri.tryParse(normalized);
    if ((config.id != id && config.id != 'claude') ||
        base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        apiKey.contains(RegExp(r'[\r\n]')) ||
        config.model?.trim().isNotEmpty != true ||
        apiKey.trim().isEmpty ||
        config.timeout <= Duration.zero) {
      return null;
    }
    if (base.path.isEmpty || base.path == '/') {
      return base.replace(path: '/v1/messages');
    }
    final path = base.path.endsWith('/') ? base.path : '${base.path}/';
    return base.replace(path: '${path}messages');
  }

  @override
  Future<Result<Map<String, Object?>>> complete({
    required String prompt,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'anthropic'),
  }) async {
    final endpoint = _endpoint(config, apiKey);
    if (endpoint == null) return const Err('invalid_config');
    if (utf8.encode(prompt).length > 65536) return const Err('invalid_request');
    final text = await _callText(
      endpoint: endpoint,
      apiKey: apiKey,
      config: config,
      systemPrompt: 'Return only JSON matching this shape: $schemaHint',
      contentBlocks: [
        {'type': 'text', 'text': prompt},
      ],
    );
    if (text is Err<String>) return Err(text.code);
    try {
      return Ok(extractModelJsonMap(text.valueOrNull!));
    } catch (_) {
      return const Err('invalid_response');
    }
  }

  @override
  Future<Result<Map<String, Object?>>> completeVision({
    required String prompt,
    required List<AiImageInput> images,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'anthropic'),
  }) async {
    final endpoint = _endpoint(config, apiKey);
    if (endpoint == null) return const Err('invalid_config');
    if (utf8.encode(prompt).length > 65536) return const Err('invalid_request');
    if (images.isEmpty ||
        images.length > aiMaxVisionImages ||
        images.any((img) =>
            img.bytes.isEmpty ||
            img.bytes.length > aiMaxVisionImageBytes ||
            !aiAllowedVisionMimes.contains(img.mimeType))) {
      return const Err('invalid_request');
    }
    final blocks = <Map<String, Object?>>[
      for (final img in images)
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': img.mimeType,
            'data': base64Encode(img.bytes),
          },
        },
      {'type': 'text', 'text': prompt},
    ];
    final text = await _callText(
      endpoint: endpoint,
      apiKey: apiKey,
      config: config,
      systemPrompt: 'Return only JSON matching this shape: $schemaHint',
      contentBlocks: blocks,
    );
    if (text is Err<String>) return Err(text.code);
    try {
      return Ok(extractModelJsonMap(text.valueOrNull!));
    } catch (_) {
      return const Err('invalid_response');
    }
  }

  @override
  Future<Result<String>> completeMarkdown({
    required String systemPrompt,
    required String userPrompt,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'anthropic'),
  }) async {
    final endpoint = _endpoint(config, apiKey);
    if (endpoint == null) return const Err('invalid_config');
    if (utf8.encode(systemPrompt).length + utf8.encode(userPrompt).length > 65536) {
      return const Err('invalid_request');
    }
    return _callText(
      endpoint: endpoint,
      apiKey: apiKey,
      config: config,
      systemPrompt: systemPrompt,
      contentBlocks: [
        {'type': 'text', 'text': userPrompt},
      ],
    );
  }

  Future<Result<String>> _callText({
    required Uri endpoint,
    required String apiKey,
    required ProviderConfig config,
    required String systemPrompt,
    required List<Map<String, Object?>> contentBlocks,
  }) async {
    http.Client? client;
    try {
      client = _clientFactory();
      final request = http.Request('POST', endpoint)
        ..followRedirects = false
        ..headers.addAll({
          'x-api-key': apiKey,
          'anthropic-version': '2023-06-01',
          'content-type': 'application/json',
        })
        ..body = jsonEncode({
          'model': config.model!.trim(),
          'max_tokens': 4096,
          'system': systemPrompt,
          'messages': [
            {'role': 'user', 'content': contentBlocks},
          ],
        });
      final response = await client.send(request).timeout(config.timeout);
      if (response.statusCode != 200) return const Err('request_failed');
      if ((response.contentLength ?? 0) > _maxResponseBytes) {
        throw const FormatException();
      }
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        if (bytes.length + chunk.length > _maxResponseBytes) {
          throw const FormatException();
        }
        bytes.addAll(chunk);
      }
      final body = jsonDecode(utf8.decode(bytes)) as Map;
      if (body['stop_reason'] == 'max_tokens') {
        return const Err('truncated_response', message: '模型输出达到长度上限被截断');
      }
      final content = (body['content'] as List)
          .whereType<Map>()
          .where((b) => b['type'] == 'text')
          .map((b) => b['text'] as String? ?? '')
          .join('\n')
          .trim();
      if (content.isEmpty) return const Err('invalid_response');
      return Ok(content);
    } on TimeoutException {
      return const Err('request_timeout');
    } on FormatException {
      return const Err('invalid_response');
    } catch (_) {
      return const Err('request_failed');
    } finally {
      client?.close();
    }
  }

  @override
  Future<Result<void>> ping({
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'anthropic'),
  }) async {
    final result = await complete(
      prompt: 'Return JSON {}.',
      schemaHint: '{}',
      apiKey: apiKey,
      config: config,
    );
    return result is Err<Map<String, Object?>> ? Err(result.code) : const Ok(null);
  }

  @override
  Future<Result<Duration>> pingWithLatency({
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'anthropic'),
  }) async {
    final watch = Stopwatch()..start();
    final result = await ping(apiKey: apiKey, config: config);
    watch.stop();
    if (result is Err<void>) return Err(result.code);
    return Ok(watch.elapsed);
  }
}
