import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../util/result.dart';
import 'ai_json_repair.dart';
import 'ai_presets.dart';
import 'ai_provider.dart';

const int aiMaxVisionImages = 4;
const int aiMaxVisionImageBytes = 4 * 1024 * 1024;
const Set<String> aiAllowedVisionMimes = {
  'image/png',
  'image/jpeg',
  'image/webp',
};

class OpenAiCompatibleProvider
    implements AiProvider, AiLatencyProbe, AiVisionProvider, AiMarkdownProvider {
  OpenAiCompatibleProvider({
    http.Client Function()? clientFactory,
    this.enableCompatRetry = false,
  }) : _clientFactory = clientFactory ?? http.Client.new;

  final http.Client Function() _clientFactory;

  /// 为 false 时保持严格 256KB / 零重试契约；生产调用入口设为 true 以兼容
  /// 不支持 `response_format` 的模型与输出被 `reasoning_content` 耗尽的推理模型。
  final bool enableCompatRetry;

  @override
  String get id => 'openaiCompatible';

  static const _strictLimit = 262144;
  static const _extendedLimit = 524288;

  Uri? _endpoint(ProviderConfig config, String apiKey) {
    final normalized = normalizeAiBaseUrl(config.baseUrl ?? '');
    final base = Uri.tryParse(normalized);
    if (config.id != id ||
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
    final path = base.path.endsWith('/') ? base.path : '${base.path}/';
    return base.replace(path: '${path}chat/completions');
  }

  @override
  Future<Result<Map<String, Object?>>> complete({
    required String prompt,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async {
    final endpoint = _endpoint(config, apiKey);
    if (endpoint == null) return const Err('invalid_config');
    if (utf8.encode(prompt).length > 65536) {
      return const Err('invalid_request');
    }
    final messages = [
      {'role': 'system', 'content': 'Return only JSON matching this shape: $schemaHint'},
      {'role': 'user', 'content': prompt},
    ];
    return _callJson(
      endpoint: endpoint,
      apiKey: apiKey,
      config: config,
      messages: messages,
      limit: _strictLimit,
      allowRetry: enableCompatRetry,
    );
  }

  @override
  Future<Result<Map<String, Object?>>> completeVision({
    required String prompt,
    required List<AiImageInput> images,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async {
    final endpoint = _endpoint(config, apiKey);
    if (endpoint == null) return const Err('invalid_config');
    if (utf8.encode(prompt).length > 65536) {
      return const Err('invalid_request');
    }
    if (images.isEmpty ||
        images.length > aiMaxVisionImages ||
        images.any((img) =>
            img.bytes.isEmpty ||
            img.bytes.length > aiMaxVisionImageBytes ||
            !aiAllowedVisionMimes.contains(img.mimeType))) {
      return const Err('invalid_request');
    }
    final parts = <Map<String, Object?>>[
      {'type': 'text', 'text': prompt},
      for (final img in images)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:${img.mimeType};base64,${base64Encode(img.bytes)}',
          },
        },
    ];
    final messages = [
      {'role': 'system', 'content': 'Return only JSON matching this shape: $schemaHint'},
      {'role': 'user', 'content': parts},
    ];
    return _callJson(
      endpoint: endpoint,
      apiKey: apiKey,
      config: config,
      messages: messages,
      limit: _extendedLimit,
      allowRetry: true,
    );
  }

  @override
  Future<Result<String>> completeMarkdown({
    required String systemPrompt,
    required String userPrompt,
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async {
    final endpoint = _endpoint(config, apiKey);
    if (endpoint == null) return const Err('invalid_config');
    if (utf8.encode(systemPrompt).length + utf8.encode(userPrompt).length > 65536) {
      return const Err('invalid_request');
    }
    http.Client? client;
    try {
      client = _clientFactory();
      final payload = {
        'model': config.model!.trim(),
        'stream': false,
        'messages': [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': userPrompt},
        ],
      };
      final response = await _post(client, endpoint, apiKey, payload, _extendedLimit)
          .timeout(config.timeout);
      if (response.statusCode != 200) return const Err('request_failed');
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      final choice = (body['choices'] as List).first as Map;
      final message = choice['message'] as Map;
      if (message['refusal'] != null) return const Err('invalid_response');
      if (choice['finish_reason'] == 'length') {
        return const Err('truncated_response', message: '模型输出达到长度上限被截断');
      }
      final content = (message['content'] as String? ?? '').trim();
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

  Future<Result<Map<String, Object?>>> _callJson({
    required Uri endpoint,
    required String apiKey,
    required ProviderConfig config,
    required List<Map<String, Object?>> messages,
    required int limit,
    required bool allowRetry,
  }) async {
    http.Client? client;
    try {
      client = _clientFactory();
      var includeResponseFormat = true;
      var downgradedFormat = false;
      var expandedTokens = false;
      int? maxTokens;
      // 降级移除 response_format 与推理模型截断扩 token 各拥有独立一次重试机会。
      for (var attempt = 0; attempt < (allowRetry ? 3 : 1); attempt++) {
        final payload = <String, Object?>{
          'model': config.model!.trim(),
          'stream': false,
          if (includeResponseFormat) 'response_format': {'type': 'json_object'},
          if (maxTokens != null) 'max_tokens': maxTokens,
          'messages': messages,
        };
        final response =
            await _post(client, endpoint, apiKey, payload, limit).timeout(config.timeout);
        if (response.statusCode == 400 && allowRetry && !downgradedFormat && includeResponseFormat) {
          includeResponseFormat = false;
          downgradedFormat = true;
          continue;
        }
        if (response.statusCode != 200) return const Err('request_failed');
        try {
          final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
          final choice = (body['choices'] as List).first as Map;
          final message = choice['message'] as Map;
          final finish = choice['finish_reason'];
          final content = message['content'] as String? ?? '';
          final reasoning = message['reasoning_content'] as String?;
          if (message['refusal'] != null) return const Err('invalid_response');
          if (allowRetry &&
              !expandedTokens &&
              (finish == 'length' || (content.trim().isEmpty && reasoning?.isNotEmpty == true))) {
            maxTokens = 4096;
            expandedTokens = true;
            continue;
          }
          if (finish != 'stop' || content.trim().isEmpty) {
            return const Err('invalid_response');
          }
          return Ok(extractModelJsonMap(content));
        } catch (_) {
          return const Err('invalid_response');
        }
      }
      return const Err('invalid_response');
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

  Future<http.Response> _post(
    http.Client client,
    Uri endpoint,
    String apiKey,
    Map<String, Object?> payload,
    int limit,
  ) async {
    final request = http.Request('POST', endpoint)
      ..followRedirects = false
      ..headers.addAll({
        'authorization': 'Bearer $apiKey',
        'content-type': 'application/json',
      })
      ..body = jsonEncode(payload);
    final response = await client.send(request);
    if (response.statusCode != 200) return http.Response('', response.statusCode);
    if ((response.contentLength ?? 0) > limit) throw const FormatException();
    final bytes = <int>[];
    await for (final chunk in response.stream) {
      if (bytes.length + chunk.length > limit) throw const FormatException();
      bytes.addAll(chunk);
    }
    return http.Response.bytes(bytes, response.statusCode);
  }

  @override
  Future<Result<void>> ping({
    required String apiKey,
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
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
    ProviderConfig config = const ProviderConfig(id: 'openaiCompatible'),
  }) async {
    final watch = Stopwatch()..start();
    final result = await ping(apiKey: apiKey, config: config);
    watch.stop();
    if (result is Err<void>) return Err(result.code);
    return Ok(watch.elapsed);
  }
}
