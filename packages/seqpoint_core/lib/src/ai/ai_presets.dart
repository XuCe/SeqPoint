/// 模型调用协议。
enum AiProtocol { openaiCompatible, anthropic }

/// 内置 AI 服务商预设。
class AiProviderPreset {
  const AiProviderPreset({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    required this.models,
    this.defaultVisionModel,
    this.freeTierNote,
    this.apiKeyUrl,
  });

  final String id;
  final String name;
  final AiProtocol protocol;
  final String baseUrl;
  final List<String> models;
  final String? defaultVisionModel;
  final String? freeTierNote;
  final String? apiKeyUrl;
}

/// 11 个常用国内/国际模型服务商预设（按推荐免费门槛排序）。
const List<AiProviderPreset> aiProviderPresets = [
  AiProviderPreset(
    id: 'zhipu',
    name: '智谱 GLM',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    models: ['glm-4-flash', 'glm-4-flash-250414', 'glm-4-plus'],
    defaultVisionModel: 'glm-4v-flash',
    freeTierNote: 'glm-4-flash 与 glm-4v-flash 提供长期免费调用额度',
    apiKeyUrl: 'https://open.bigmodel.cn/usercenter/apikeys',
  ),
  AiProviderPreset(
    id: 'siliconflow',
    name: '硅基流动',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.siliconflow.cn/v1',
    models: ['Qwen/Qwen2.5-7B-Instruct', 'deepseek-ai/DeepSeek-V3', 'THUDM/glm-4-9b-chat'],
    defaultVisionModel: 'Qwen/Qwen2.5-VL-7B-Instruct',
    freeTierNote: '多款开源轻量模型长期免费，注册赠体验额度',
    apiKeyUrl: 'https://cloud.siliconflow.cn/account/ak',
  ),
  AiProviderPreset(
    id: 'deepseek',
    name: 'DeepSeek',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.deepseek.com',
    models: ['deepseek-chat', 'deepseek-reasoner'],
    freeTierNote: '高性价比中文理解，支持推理模型自动重试',
    apiKeyUrl: 'https://platform.deepseek.com/api_keys',
  ),
  AiProviderPreset(
    id: 'qwen',
    name: '通义千问',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    models: ['qwen-turbo', 'qwen-plus', 'qwen-max'],
    defaultVisionModel: 'qwen-vl-max',
    freeTierNote: '新开通百炼平台提供免费 Token 体验包',
    apiKeyUrl: 'https://bailian.console.aliyun.com/',
  ),
  AiProviderPreset(
    id: 'doubao',
    name: '豆包（火山方舟）',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    models: ['doubao-1-5-pro-32k-250115', 'doubao-1-5-lite-32k-250115'],
    defaultVisionModel: 'doubao-vision-pro-32k',
    freeTierNote: '火山方舟新用户有免费推理额度，模型名可填接入点 ID',
    apiKeyUrl: 'https://console.volcengine.com/ark',
  ),
  AiProviderPreset(
    id: 'hunyuan',
    name: '腾讯混元',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.hunyuan.cloud.tencent.com/v1',
    models: ['hunyuan-lite', 'hunyuan-turbo'],
    defaultVisionModel: 'hunyuan-vision',
    freeTierNote: 'hunyuan-lite 提供长期免费额度',
    apiKeyUrl: 'https://console.cloud.tencent.com/hunyuan',
  ),
  AiProviderPreset(
    id: 'kimi',
    name: 'Kimi（月之暗面）',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.moonshot.cn/v1',
    models: ['moonshot-v1-8k', 'moonshot-v1-32k'],
    defaultVisionModel: 'moonshot-v1-8k-vision-preview',
    freeTierNote: '适合长文本便签与会议纪要整理',
    apiKeyUrl: 'https://platform.moonshot.cn/console/api-keys',
  ),
  AiProviderPreset(
    id: 'openrouter',
    name: 'OpenRouter',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://openrouter.ai/api/v1',
    models: ['openai/gpt-4o-mini', 'google/gemini-2.0-flash-exp:free'],
    defaultVisionModel: 'openai/gpt-4o-mini',
    freeTierNote: '聚合并支持多种 :free 免费模型',
    apiKeyUrl: 'https://openrouter.ai/keys',
  ),
  AiProviderPreset(
    id: 'claude',
    name: 'Anthropic Claude',
    protocol: AiProtocol.anthropic,
    baseUrl: 'https://api.anthropic.com/v1',
    models: ['claude-3-5-haiku-20241022', 'claude-3-5-sonnet-20241022'],
    defaultVisionModel: 'claude-3-5-sonnet-20241022',
    freeTierNote: '使用原生 /v1/messages 协议',
    apiKeyUrl: 'https://console.anthropic.com/settings/keys',
  ),
  AiProviderPreset(
    id: 'openai',
    name: 'OpenAI',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: 'https://api.openai.com/v1',
    models: ['gpt-4o-mini', 'gpt-4o'],
    defaultVisionModel: 'gpt-4o-mini',
    freeTierNote: '原生支持结构化 JSON 与视觉识图',
    apiKeyUrl: 'https://platform.openai.com/api-keys',
  ),
  AiProviderPreset(
    id: 'custom',
    name: '自定义兼容接口',
    protocol: AiProtocol.openaiCompatible,
    baseUrl: '',
    models: [],
    freeTierNote: '填写任意兼容 OpenAI Chat Completions 的 HTTPS 地址',
  ),
];

AiProviderPreset? findAiPreset(String? id) {
  if (id == null || id.isEmpty) return null;
  for (final preset in aiProviderPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}

/// 归一化 AI 服务地址：去除末尾斜杠及误粘贴的 `/chat/completions`、`/messages` 后缀。
String normalizeAiBaseUrl(String rawUrl) {
  var value = rawUrl.trim();
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  for (final suffix in const ['/chat/completions', '/messages']) {
    if (value.toLowerCase().endsWith(suffix)) {
      value = value.substring(0, value.length - suffix.length);
      break;
    }
  }
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}
