import 'dart:typed_data';

import '../util/result.dart';

/// 隐私档位。默认"仅本地规则"，云端需用户显式开启并告知去向。
enum AiMode { off, localRulesOnly, cloud }

/// 模型服务商配置。密钥不在此对象中，使用时从安全存储读取。
class ProviderConfig {
  const ProviderConfig({
    required this.id,
    this.baseUrl,
    this.model,
    this.timeout = const Duration(seconds: 30),
  });

  /// 'claude' | 'anthropic' | 'openaiCompatible' | 'local'
  final String id;

  /// 自定义 Base URL，国内访问必需。
  final String? baseUrl;
  final String? model;
  final Duration timeout;
}

/// 视觉识别输入的单张图片。
class AiImageInput {
  const AiImageInput({required this.bytes, required this.mimeType});

  final Uint8List bytes;
  final String mimeType;
}

/// 模型调用抽象。实现按服务商分文件，核心层只依赖这个接口。
abstract interface class AiProvider {
  String get id;

  /// 单轮结构化调用。[schemaHint] 描述期望的 JSON 形状。
  Future<Result<Map<String, Object?>>> complete({
    required String prompt,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config,
  });

  /// 连通性测试，设置页的"测试连接"按钮用。
  Future<Result<void>> ping({required String apiKey, ProviderConfig config});
}

/// 可选能力：返回连接测试延迟。
abstract interface class AiLatencyProbe {
  Future<Result<Duration>> pingWithLatency({
    required String apiKey,
    ProviderConfig config,
  });
}

/// 可选能力：多图视觉结构化提取。
abstract interface class AiVisionProvider {
  Future<Result<Map<String, Object?>>> completeVision({
    required String prompt,
    required List<AiImageInput> images,
    required String schemaHint,
    required String apiKey,
    ProviderConfig config,
  });
}

/// 可选能力：生成 Markdown 长文本（用于阶段总结/周报）。
abstract interface class AiMarkdownProvider {
  Future<Result<String>> completeMarkdown({
    required String systemPrompt,
    required String userPrompt,
    required String apiKey,
    ProviderConfig config,
  });
}
