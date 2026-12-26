import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../theme/seq_tokens.dart';
import 'ai_settings_store.dart';
import 'settings_scaffold.dart';

typedef AiProviderFactory = AiProvider Function(
  AiProtocol protocol,
  bool enableCompatRetry,
);

/// AI 设置：隐私档位、国内/常用服务商预设、连接测速、兼容接口地址、模型与安全存储密钥。
class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({
    super.key,
    this.loadSettings = AiSettingsStore.open,
    this.providerFactory,
  });

  final Future<AiSettingsStore> Function() loadSettings;
  final AiProviderFactory? providerFactory;

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  AiMode _mode = AiMode.localRulesOnly;
  String _presetId = 'custom';
  AiProtocol _protocol = AiProtocol.openaiCompatible;
  bool _loading = true, _loadError = false;
  bool _saving = false;
  bool _testing = false;
  bool _hasKey = false;
  String? _testStatus;
  bool _testOk = false;
  AiSettingsStore? _store;
  final _base = TextEditingController();
  final _model = TextEditingController();
  final _vision = TextEditingController();
  final _key = TextEditingController();

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _vision.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = false;
    });
    try {
      final store = await widget.loadSettings();
      final hasKey = await store.hasKey();
      if (mounted) {
        setState(() {
          _store = store;
          _mode = store.mode;
          _presetId = store.presetId ?? _guessPreset(store.config.baseUrl);
          _protocol = store.protocol;
          _loading = false;
          _hasKey = hasKey;
          _base.text = store.config.baseUrl ?? '';
          _model.text = store.config.model ?? '';
          _vision.text = store.visionModel ?? '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = true;
        });
      }
    }
  }

  String _guessPreset(String? url) {
    final normalized = normalizeAiBaseUrl(url ?? '');
    if (normalized.isEmpty) return 'custom';
    for (final preset in aiProviderPresets) {
      if (preset.baseUrl.isNotEmpty &&
          normalizeAiBaseUrl(preset.baseUrl) == normalized) {
        return preset.id;
      }
    }
    return 'custom';
  }

  void _selectPreset(AiProviderPreset preset) {
    setState(() {
      _presetId = preset.id;
      _protocol = preset.protocol;
      if (preset.baseUrl.isNotEmpty) _base.text = preset.baseUrl;
      if (preset.models.isNotEmpty) _model.text = preset.models.first;
      // 不向视觉模型输入框硬写默认值，改以 hintText 提示推荐视觉模型。
      _testStatus = null;
    });
  }

  AiProvider _makeProvider() {
    final factory = widget.providerFactory;
    if (factory != null) return factory(_protocol, true);
    return _protocol == AiProtocol.anthropic
        ? AnthropicProvider()
        : OpenAiCompatibleProvider(enableCompatRetry: true);
  }

  Future<void> _testConnection() async {
    if (_store == null || _testing || _saving) return;
    final normalized = normalizeAiBaseUrl(_base.text);
    final model = _model.text.trim();
    if (normalized.isEmpty || model.isEmpty) {
      setState(() {
        _testOk = false;
        _testStatus = '请先填写服务地址与模型名';
      });
      return;
    }
    setState(() {
      _testing = true;
      _testStatus = null;
    });
    try {
      final target = ProviderConfig(
        id: _protocol == AiProtocol.anthropic ? 'anthropic' : 'openaiCompatible',
        baseUrl: normalized,
        model: model,
      );
      final apiKey = _key.text.trim().isNotEmpty
          ? _key.text.trim()
          : (await _store!.readApiKey(target) ?? '');
      if (!mounted) return;
      if (apiKey.isEmpty) {
        setState(() {
          _testOk = false;
          _testStatus = '请先填写 API Key';
        });
        return;
      }
      final provider = _makeProvider();
      final result = provider is AiLatencyProbe
          ? await (provider as AiLatencyProbe)
              .pingWithLatency(apiKey: apiKey, config: target)
          : await (() async {
              final sw = Stopwatch()..start();
              final res = await provider.ping(apiKey: apiKey, config: target);
              sw.stop();
              return res is Err<void>
                  ? Err<Duration>(res.code)
                  : Ok<Duration>(sw.elapsed);
            })();
      if (!mounted) return;
      if (result is Ok<Duration>) {
        setState(() {
          _testOk = true;
          _testStatus = '连接成功 · ${result.value.inMilliseconds} ms';
        });
      } else {
        final code = (result as Err<Duration>).code;
        setState(() {
          _testOk = false;
          _testStatus = switch (code) {
            'request_timeout' => '连接超时，请检查网络或服务地址',
            'invalid_config' => '服务地址或模型配置无效',
            'invalid_response' => '服务返回异常，请检查模型名是否兼容 JSON',
            _ => '连接失败，请核对 API Key 与额度',
          };
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _testOk = false;
          _testStatus = '连接失败，请重试';
        });
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (_store == null || _saving) return;
    setState(() => _saving = true);
    try {
      final normalized = normalizeAiBaseUrl(_base.text);
      final oldNormalized = normalizeAiBaseUrl(_store!.config.baseUrl ?? '');
      if (_mode == AiMode.cloud &&
          (_store!.mode != AiMode.cloud || oldNormalized != normalized)) {
        setState(() => _saving = false);
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: const Text('启用云端整理'),
            content: Text(
              '仅在你点击整理并再次确认后，当前已保存便签的原文才会发送到\n$normalized\n'
              '不发送其他便签或附件；密钥仅用于该地址的请求认证。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('启用并保存'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        setState(() => _saving = true);
      }
      await _store!.save(
        mode: _mode,
        baseUrl: _base.text,
        model: _model.text,
        apiKey: _key.text,
        presetId: _presetId,
        protocol: _protocol,
        visionModel: _vision.text,
      );
      if (!mounted) return;
      _key.clear();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(content: Text('配置已保存（未测试连接）')),
          );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(
            const SnackBar(content: Text('无法保存AI配置，请检查地址、模型和安全存储')),
          );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearKey() async {
    if (_store == null || _saving) return;
    final target = _store!.config;
    setState(() => _saving = true);
    try {
      await _store!.clearApiKey(target);
      if (mounted) {
        setState(() {
          _hasKey = false;
          _testStatus = null;
          _testOk = false;
          _key.clear();
        });
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(const SnackBar(content: Text('已清除当前服务密钥')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(const SnackBar(content: Text('无法清除密钥，请重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable = !_loading && !_loadError && !_saving;
    final activePreset = findAiPreset(_presetId);
    return SettingsScaffold(
      title: 'AI 整理',
      busy: _loading || _saving || _testing,
      footnote: '密钥只保存在这台设备的系统安全存储里，'
          '不会写进数据库、日志或导出文件。请求由本机直接发往模型服务，'
          '序点的服务器不经手。',
      children: [
        if (_loadError)
          ListTile(
            title: const Text('无法读取AI设置'),
            trailing: TextButton(onPressed: _load, child: const Text('重试')),
          ),
        const SettingsLabel('整理方式'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: RadioGroup<AiMode>(
            groupValue: _mode,
            onChanged: (v) {
              if (!editable) return;
              setState(() => _mode = v ?? _mode);
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 600;
                final tiles = [
                  for (final mode in AiMode.values)
                    _ModeTile(
                      mode: mode,
                      selected: _mode == mode,
                      enabled: editable,
                      title: _titleOf(mode),
                      subtitle: _subtitleOf(mode),
                      icon: _iconOf(mode),
                      compact: !wide,
                      onTap: () => setState(() => _mode = mode),
                    ),
                ];
                return wide
                    ? IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < tiles.length; i++) ...[
                              if (i > 0) const SizedBox(width: 10),
                              Expanded(child: tiles[i]),
                            ],
                          ],
                        ),
                      )
                    : Column(
                        children: [
                          for (var i = 0; i < tiles.length; i++) ...[
                            if (i > 0) const SizedBox(height: 8),
                            tiles[i],
                          ],
                        ],
                      );
              },
            ),
          ),
        ),
        if (_mode == AiMode.cloud) ...[
          SettingsCard(
            icon: Icons.hub_outlined,
            title: _protocol == AiProtocol.anthropic
                ? 'Anthropic 原生接口'
                : 'OpenAI 兼容接口',
            subtitle: '可选国内免费或常用服务商预设，地址自动归一化',
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                child: Row(
                  children: [
                    for (var i = 0; i < aiProviderPresets.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      ChoiceChip(
                        label: Text(
                          aiProviderPresets[i].name,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        visualDensity: VisualDensity.compact,
                        selected: _presetId == aiProviderPresets[i].id,
                        onSelected: editable
                            ? (_) => _selectPreset(aiProviderPresets[i])
                            : null,
                        selectedColor: SeqTokens.accentSoft,
                      ),
                    ],
                  ],
                ),
              ),
              if (activePreset?.freeTierNote != null ||
                  activePreset?.apiKeyUrl != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline,
                          size: 14, color: SeqTokens.accentInk),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          activePreset?.freeTierNote ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: SeqTokens.inkSoft,
                          ),
                        ),
                      ),
                      if (activePreset?.apiKeyUrl != null)
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: activePreset!.apiKeyUrl!),
                            );
                            ScaffoldMessenger.of(context)
                              ..clearSnackBars()
                              ..showSnackBar(
                                const SnackBar(content: Text('已复制 Key 获取链接')),
                              );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 13),
                          label: const Text('复制链接', style: TextStyle(fontSize: 12)),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      key: const ValueKey('ai-base-url'),
                      controller: _base,
                      enabled: editable,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: '服务地址（HTTPS Base URL）',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    LayoutBuilder(
                      builder: (context, c) {
                        final modelField = TextField(
                          key: const ValueKey('ai-model'),
                          controller: _model,
                          enabled: editable,
                          decoration: const InputDecoration(
                            labelText: '模型名',
                            isDense: true,
                          ),
                        );
                        final visionField = TextField(
                          key: const ValueKey('ai-vision-model'),
                          controller: _vision,
                          enabled: editable,
                          decoration: InputDecoration(
                            labelText: '视觉识图模型（可选）',
                            hintText: activePreset?.defaultVisionModel,
                            isDense: true,
                          ),
                        );
                        if (c.maxWidth < 460) {
                          return Column(
                            children: [
                              modelField,
                              const SizedBox(height: 10),
                              visionField,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: modelField),
                            const SizedBox(width: 10),
                            Expanded(child: visionField),
                          ],
                        );
                      },
                    ),
                    if (activePreset != null &&
                        activePreset.models.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final m in activePreset.models) ...[
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  m,
                                  style: SeqFonts.monoStyle(fontSize: 11),
                                ),
                                onPressed: editable
                                    ? () => setState(() => _model.text = m)
                                    : null,
                              ),
                              const SizedBox(width: 6),
                            ],
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('ai-key'),
                      controller: _key,
                      obscureText: true,
                      enabled: editable,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: 'API Key',
                        helperText: '留空保留该地址已保存的密钥',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: editable && !_testing ? _testConnection : null,
                          icon: _testing
                              ? const SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.network_check_rounded, size: 17),
                          label: const Text('测试连接'),
                        ),
                        if (_testStatus != null)
                          Text(
                            _testStatus!,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              color: _testOk
                                  ? SeqTokens.goodInk
                                  : SeqTokens.dangerInk,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              ListTile(
                dense: true,
                leading: Icon(
                  _hasKey ? Icons.key_rounded : Icons.key_off_outlined,
                  size: 20,
                  color: _hasKey ? SeqTokens.goodInk : SeqTokens.inkMuted,
                ),
                title: Text(_hasKey ? '已保存服务的密钥：已配置' : '已保存服务的密钥：未配置'),
                subtitle: Text(_store?.config.baseUrl ?? '尚未保存服务地址'),
                trailing: TextButton(
                  onPressed: _hasKey && editable ? _clearKey : null,
                  child: const Text('清除已保存密钥'),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: editable ? _save : null,
                style: FilledButton.styleFrom(
                  backgroundColor: SeqTokens.ink,
                  foregroundColor: SeqTokens.paper,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                ),
                child: const Text('保存配置'),
              ),
            ),
          ),
          const SettingsCard(
            icon: Icons.visibility_outlined,
            title: '会发送什么',
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(62, 0, 16, 12),
                child: Text(
                  '· 只在你点“整理”或“识图记一笔”并再次确认后发送，不会自动上传\n'
                  '· 只发送那一张便签已保存的原文或你选中的图片\n'
                  '· 不发送录音或其他便签\n'
                  '· 整理结果先给你看，采纳前不改动任何内容',
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.7,
                    color: SeqTokens.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ] else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: editable ? _save : null,
                style: FilledButton.styleFrom(
                  backgroundColor: SeqTokens.ink,
                  foregroundColor: SeqTokens.paper,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                ),
                child: const Text('保存配置'),
              ),
            ),
          ),
      ],
    );
  }

  static IconData _iconOf(AiMode m) => switch (m) {
        AiMode.off => Icons.do_not_disturb_on_outlined,
        AiMode.localRulesOnly => Icons.rule_rounded,
        AiMode.cloud => Icons.auto_awesome_outlined,
      };

  static String _titleOf(AiMode m) => switch (m) {
        AiMode.off => '关闭',
        AiMode.localRulesOnly => '仅本地规则',
        AiMode.cloud => '云端模型',
      };

  static String _subtitleOf(AiMode m) => switch (m) {
        AiMode.off => '完全手动，不做任何自动整理',
        AiMode.localRulesOnly => '时间、标签、优先级在本机解析，内容不出设备',
        AiMode.cloud => '手动确认后将当前已保存便签的原文或图片发送给指定服务',
      };
}

class _ModeTile extends StatelessWidget {
  const _ModeTile({
    required this.mode,
    required this.selected,
    required this.enabled,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.compact = false,
  });

  final AiMode mode;
  final bool selected, enabled, compact;
  final String title, subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? SeqTokens.accentSoft : SeqTokens.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: selected ? SeqTokens.accent : const Color(0xFFECE6D8),
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: compact
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 20,
                        color: selected
                            ? SeqTokens.accentInk
                            : SeqTokens.inkSoft,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              subtitle,
                              style: const TextStyle(
                                fontSize: 12.5,
                                height: 1.45,
                                color: SeqTokens.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Radio<AiMode>(value: mode, enabled: enabled),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 6, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            icon,
                            size: 20,
                            color: selected
                                ? SeqTokens.accentInk
                                : SeqTokens.inkSoft,
                          ),
                          const Spacer(),
                          Radio<AiMode>(value: mode, enabled: enabled),
                        ],
                      ),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          subtitle,
                          style: const TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: SeqTokens.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      );
}
