import 'dart:convert';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:seqpoint_platform/seqpoint_platform.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../platform/secure_secret_store.dart';

class AiSettingsStore {
  AiSettingsStore(this._preferences, this._secrets);

  static Future<AiSettingsStore> open() async {
    final preferences = await SharedPreferences.getInstance();
    // sticky 使用独立引擎，读取设置前刷新各自的 preferences 缓存。
    await preferences.reload();
    return AiSettingsStore(preferences, const SecureSecretStore());
  }

  final SharedPreferences _preferences;
  final SecretStore _secrets;
  static const _configKey = 'seqpoint.ai.config';

  Map<String, dynamic> get _data {
    try {
      final value = _preferences.getString(_configKey);
      final data = value == null
          ? <String, dynamic>{}
          : jsonDecode(value) as Map<String, dynamic>;
      if ((data['baseUrl'] != null && data['baseUrl'] is! String) ||
          (data['model'] != null && data['model'] is! String) ||
          (data['visionModel'] != null && data['visionModel'] is! String) ||
          (data['presetId'] != null && data['presetId'] is! String)) {
        return {};
      }
      return data;
    } catch (_) {
      return {};
    }
  }

  AiMode get mode => AiMode.values.firstWhere(
        (m) => m.name == _data['mode'],
        orElse: () => AiMode.localRulesOnly,
      );

  String? get presetId => _data['presetId'] as String?;

  AiProtocol get protocol => _data['protocol'] == AiProtocol.anthropic.name
      ? AiProtocol.anthropic
      : AiProtocol.openaiCompatible;

  String? get visionModel {
    final raw = (_data['visionModel'] as String?)?.trim();
    if (raw != null && raw.isNotEmpty) return raw;
    return findAiPreset(presetId)?.defaultVisionModel;
  }

  ProviderConfig get config => ProviderConfig(
        id: protocol == AiProtocol.anthropic ? 'anthropic' : 'openaiCompatible',
        baseUrl: _data['baseUrl'] as String?,
        model: _data['model'] as String?,
      );

  AiProvider createProvider({bool enableCompatRetry = true}) =>
      protocol == AiProtocol.anthropic
          ? AnthropicProvider()
          : OpenAiCompatibleProvider(enableCompatRetry: enableCompatRetry);

  String _keyFor(ProviderConfig target) {
    // 地址先做归一化再隔离，粘贴完整 /chat/completions 或 /messages 后缀不串键。
    final normalized = normalizeAiBaseUrl(target.baseUrl ?? '');
    final uri = Uri.parse(normalized);
    final path = uri.path.endsWith('/') ? uri.path : '${uri.path}/';
    return 'seqpoint.ai.key.${base64Url.encode(utf8.encode(uri.replace(path: path).toString()))}';
  }

  Future<bool> hasKey() async {
    if (config.baseUrl?.isNotEmpty != true) return false;
    try {
      return await _secrets.containsKey(_keyFor(config));
    } catch (_) {
      throw StateError('无法读取系统安全存储状态');
    }
  }

  Future<String?> readApiKey(ProviderConfig target) async {
    try {
      return await _secrets.read(_keyFor(target));
    } catch (_) {
      throw StateError('无法读取系统安全存储密钥');
    }
  }

  Future<void> clearApiKey(ProviderConfig target) async {
    try {
      await _secrets.delete(_keyFor(target));
    } catch (_) {
      throw StateError('无法清除系统安全存储密钥');
    }
  }

  static String _preserveSlashOrStripEndpoint(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();
    if (lower.endsWith('/chat/completions') || lower.endsWith('/messages')) {
      return normalizeAiBaseUrl(trimmed);
    }
    return trimmed;
  }

  Future<void> save({
    required AiMode mode,
    required String baseUrl,
    required String model,
    String? apiKey,
    String? presetId,
    AiProtocol? protocol,
    String? visionModel,
  }) async {
    final effectiveProtocol = protocol ?? this.protocol;
    final storedUrl = _preserveSlashOrStripEndpoint(baseUrl);
    final normalized = normalizeAiBaseUrl(baseUrl);
    final trimmedModel = model.trim();
    final trimmedVision = visionModel?.trim() ?? '';
    final target = ProviderConfig(
      id: effectiveProtocol == AiProtocol.anthropic
          ? 'anthropic'
          : 'openaiCompatible',
      baseUrl: normalized,
      model: trimmedModel,
    );
    final uri = Uri.tryParse(storedUrl);
    if ((mode == AiMode.cloud ||
            storedUrl.isNotEmpty ||
            apiKey?.isNotEmpty == true) &&
        (uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.hasQuery ||
            uri.hasFragment)) {
      throw const FormatException('请填写不含凭据、查询或片段的HTTPS服务地址');
    }
    if ((mode == AiMode.cloud && trimmedModel.isEmpty) ||
        (apiKey != null &&
            (apiKey.contains(RegExp(r'[\r\n]')) ||
                (apiKey.isNotEmpty && apiKey.trim().isEmpty)))) {
      throw const FormatException('请填写模型名及有效单行密钥');
    }
    if (apiKey != null && apiKey.isNotEmpty) {
      try {
        await _secrets.write(_keyFor(target), apiKey);
      } catch (_) {
        throw StateError('无法保存系统安全存储密钥');
      }
    }
    final payload = <String, Object?>{
      'mode': mode.name,
      'baseUrl': storedUrl,
      'model': trimmedModel,
      'protocol': effectiveProtocol.name,
      if (presetId != null && presetId.isNotEmpty) 'presetId': presetId,
      if (trimmedVision.isNotEmpty) 'visionModel': trimmedVision,
    };
    if (!await _preferences.setString(_configKey, jsonEncode(payload))) {
      throw StateError('无法保存AI配置');
    }
  }
}
