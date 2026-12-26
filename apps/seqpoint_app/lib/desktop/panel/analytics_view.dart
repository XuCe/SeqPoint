import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../app/app_scope.dart';
import '../../settings/ai_settings_page.dart';
import '../../settings/ai_settings_store.dart';
import '../../shared/open_note.dart';
import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';

/// 阶段复盘统计、趋势条形图、UTF-8 BOM CSV/Markdown 导出与本地/云端 AI 周报视图。
class AnalyticsView extends StatefulWidget {
  const AnalyticsView({
    super.key,
    this.revision = 0,
    this.showHeader = true,
    this.loadSettings = AiSettingsStore.open,
    this.providerFactory,
  });

  final int revision;
  final bool showHeader;
  final Future<AiSettingsStore> Function() loadSettings;
  final AiProviderFactory? providerFactory;

  @override
  State<AnalyticsView> createState() => _AnalyticsViewState();
}

class _AnalyticsViewState extends State<AnalyticsView> {
  AnalyticsRangePreset _preset = AnalyticsRangePreset.week;
  DateTimeRange? _customRange;
  String? _reportMarkdown;
  bool _generating = false;

  AnalyticsRange _currentRange(DateTime now) {
    if (_preset == AnalyticsRangePreset.custom && _customRange != null) {
      final start = DateTime(
        _customRange!.start.year,
        _customRange!.start.month,
        _customRange!.start.day,
      );
      final end = DateTime(
        _customRange!.end.year,
        _customRange!.end.month,
        _customRange!.end.day + 1,
      );
      return AnalyticsRange(
        kind: AnalyticsRangePreset.custom,
        label: '${start.month}/${start.day}–${_customRange!.end.month}/${_customRange!.end.day}',
        start: start,
        end: end,
      );
    }
    return AnalyticsRange.preset(_preset, now);
  }

  void _notice(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 2),
      initialDateRange: _customRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 6)),
            end: now,
          ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _preset = AnalyticsRangePreset.custom;
      _customRange = picked;
    });
  }

  Future<void> _exportFile(AnalyticsSummary summary, {required bool csv}) async {
    final db = AppScope.of(context).database;
    if (db == null) return;
    final service = AnalyticsService(db);
    final content = csv ? service.exportCsv(summary) : service.exportMarkdown(summary);
    final ext = csv ? 'csv' : 'md';
    final name = 'seqpoint-analytics-${DateTime.now().millisecondsSinceEpoch}.$ext';
    final mobile = defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    try {
      if (mobile) {
        final saved = await FilePicker.saveFile(
          fileName: name,
          bytes: Uint8List.fromList(utf8.encode(content)),
        );
        _notice(saved == null ? '未保存导出文件' : '已交由系统保存 $ext 文件');
      } else {
        final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择导出目录');
        if (dir == null) {
          _notice('未选择导出目录');
          return;
        }
        final file = File('$dir${Platform.pathSeparator}$name');
        await file.writeAsString(content, encoding: utf8);
        _notice('已导出至 ${file.path}');
      }
    } catch (e) {
      _notice('导出失败：$e');
    }
  }

  Future<void> _generateReport(AnalyticsSummary summary) async {
    final db = AppScope.of(context).database;
    if (db == null || _generating) return;
    setState(() => _generating = true);
    try {
      final service = AnalyticsService(db);
      final store = await widget.loadSettings();
      if (!mounted) return;
      if (store.mode != AiMode.cloud) {
        setState(() => _reportMarkdown = service.buildLocalReport(summary));
        return;
      }
      final baseUrl = store.config.baseUrl ?? '';
      final model = store.config.model ?? '';
      final apiKey = await store.readApiKey(store.config);
      if (!mounted) return;
      if (baseUrl.isEmpty || model.isEmpty || apiKey == null || apiKey.isEmpty) {
        setState(() => _reportMarkdown = service.buildLocalReport(summary));
        _notice('云端 AI 未配置完整，已切换为本地模板生成');
        return;
      }
      setState(() => _generating = false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('确认发送复盘数据至云端'),
          content: Text(
            '将把「${summary.range.label}」的汇总指标与最多 60 条事项标题发送至：\n'
            '${normalizeAiBaseUrl(baseUrl)}\n模型：$model\n\n'
            '不发送便签正文、附件或密钥以外的敏感凭据。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('发送并生成'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _generating = true);
      final prompts = service.buildAiReportPrompts(summary);
      final provider = widget.providerFactory != null
          ? widget.providerFactory!(store.protocol, true)
          : store.createProvider(enableCompatRetry: true);
      if (provider is! AiMarkdownProvider) {
        setState(() => _reportMarkdown = service.buildLocalReport(summary));
        return;
      }
      final result = await (provider as AiMarkdownProvider).completeMarkdown(
        systemPrompt: prompts.systemPrompt,
        userPrompt: prompts.userPrompt,
        apiKey: apiKey,
        config: store.config,
      );
      if (!mounted) return;
      if (result is Ok<String>) {
        setState(() => _reportMarkdown = result.value);
      } else {
        _notice('云端生成失败，已保留本地模板');
        setState(() => _reportMarkdown = service.buildLocalReport(summary));
      }
    } catch (e) {
      _notice('生成报告失败：$e');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  void _saveAsNote() {
    final report = _reportMarkdown;
    if (report == null || report.trim().isEmpty) return;
    final scope = AppScope.of(context);
    final label = _currentRange(DateTime.now()).label;
    final note = scope.noteService.capture(report, title: '效率复盘 · $label');
    unawaited(scope.windows?.notifyDataChanged() ?? Future<void>.value());
    scope.sync?.requestSync();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('已存为新便签'),
          action: SnackBarAction(
            label: '查看',
            onPressed: () => unawaited(openNote(context, note.id)),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final db = scope.database;
    if (db == null) {
      return const Center(child: Text('数据库未就绪'));
    }
    final now = DateTime.now();
    final summary = AnalyticsService(db).summarize(_currentRange(now), now: now);

    return ListView(
      padding: widget.showHeader
          ? const EdgeInsets.fromLTRB(36, 30, 36, 32)
          : const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        if (widget.showHeader) ...[
          const SeqPageHeader(
            title: '复盘',
            subtitle: '按区间看完成节奏、标签分布与延期项，一键生成周报或导出 CSV。',
          ),
          const SizedBox(height: 18),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final (preset, label) in const [
              (AnalyticsRangePreset.week, '本周'),
              (AnalyticsRangePreset.month, '本月'),
              (AnalyticsRangePreset.quarter, '本季度'),
              (AnalyticsRangePreset.year, '本年度'),
              (AnalyticsRangePreset.lastMonth, '上月'),
              (AnalyticsRangePreset.all, '全部'),
            ])
              FilterPill(
                label: label,
                selected: _preset == preset,
                onTap: () => setState(() => _preset = preset),
              ),
            FilterPill(
              label: _preset == AnalyticsRangePreset.custom && _customRange != null
                  ? _currentRange(now).label
                  : '自定义',
              selected: _preset == AnalyticsRangePreset.custom,
              onTap: _pickCustomRange,
            ),
          ],
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            final cards = [
              _MetricCard(
                label: '完成率',
                value: '${(summary.completionRate * 100).toStringAsFixed(0)}%',
                detail: '${summary.done}/${summary.total} 项',
              ),
              _MetricCard(
                label: '按时完成率',
                value: '${(summary.onTimeRate * 100).toStringAsFixed(0)}%',
                detail: '仅统计有截止日期项',
              ),
              _MetricCard(
                label: '平均耗时',
                value: '${summary.avgTurnaroundHours.toStringAsFixed(1)}h',
                detail: '创建至完成均值',
              ),
              _MetricCard(
                label: '待办 / 挂起 / 逾期',
                value: '${summary.todo}',
                detail: '挂起 ${summary.suspended} · 逾期 ${summary.overdue}',
              ),
            ];
            if (constraints.maxWidth < 640) {
              return Column(
                children: [
                  Row(children: [
                    Expanded(child: cards[0]),
                    const SizedBox(width: 10),
                    Expanded(child: cards[1]),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: cards[2]),
                    const SizedBox(width: 10),
                    Expanded(child: cards[3]),
                  ]),
                ],
              );
            }
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final c in cards) SizedBox(width: 196, child: c),
              ],
            );
          },
        ),
        const SizedBox(height: 18),
        SeqCard(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '趋势分布（已完成）',
                style: SeqFonts.serifStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: SeqTokens.ink,
                ),
              ),
              const SizedBox(height: 14),
              _TrendChart(buckets: summary.trendBuckets),
            ],
          ),
        ),
        if (summary.tagStats.isNotEmpty) ...[
          const SizedBox(height: 14),
          SeqCard(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '标签完成排行',
                  style: SeqFonts.serifStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: SeqTokens.ink,
                  ),
                ),
                const SizedBox(height: 10),
                for (final stat in summary.tagStats.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 96,
                          child: Text(
                            '#${stat.tagName}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: stat.completionRate,
                              minHeight: 8,
                              backgroundColor: SeqTokens.chrome,
                              color: SeqTokens.accentRing,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '${stat.done}/${stat.total}',
                          style: SeqFonts.monoStyle(
                            fontSize: 12,
                            color: SeqTokens.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _generating ? null : () => _generateReport(summary),
              style: FilledButton.styleFrom(
                backgroundColor: SeqTokens.ink,
                foregroundColor: SeqTokens.paper,
              ),
              icon: _generating
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: SeqTokens.paper,
                      ),
                    )
                  : const Icon(Icons.auto_awesome_outlined, size: 17),
              label: const Text('生成阶段总结'),
            ),
            OutlinedButton.icon(
              onPressed: () => _exportFile(summary, csv: true),
              icon: const Icon(Icons.table_chart_outlined, size: 17),
              label: const Text('导出 CSV'),
            ),
            OutlinedButton.icon(
              onPressed: () => _exportFile(summary, csv: false),
              icon: const Icon(Icons.description_outlined, size: 17),
              label: const Text('导出 Markdown'),
            ),
          ],
        ),
        if (_reportMarkdown != null) ...[
          const SizedBox(height: 16),
          SeqCard(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      '阶段总结草稿',
                      style: SeqFonts.serifStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _reportMarkdown!));
                        _notice('已复制 Markdown');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('复制 Markdown'),
                    ),
                    TextButton.icon(
                      onPressed: _saveAsNote,
                      icon: const Icon(Icons.sticky_note_2_outlined, size: 16),
                      label: const Text('存为便签'),
                    ),
                  ],
                ),
                const Divider(height: 12, color: SeqTokens.lineSoft),
                SelectableText(
                  _reportMarkdown!,
                  style: const TextStyle(fontSize: 13.5, height: 1.65),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.label,
    required this.value,
    required this.detail,
  });

  final String label;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return SeqCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12.5, color: SeqTokens.inkMuted),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: SeqFonts.monoStyle(
              fontSize: 26,
              fontWeight: FontWeight.w700,
              color: SeqTokens.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            detail,
            style: const TextStyle(fontSize: 12, color: SeqTokens.inkSoft),
          ),
        ],
      ),
    );
  }
}

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.buckets});

  final List<TrendBucket> buckets;

  @override
  Widget build(BuildContext context) {
    if (buckets.isEmpty) {
      return const Text(
        '暂无趋势数据',
        style: TextStyle(fontSize: 12.5, color: SeqTokens.inkMuted),
      );
    }
    var maxCount = 1;
    for (final b in buckets) {
      if (b.doneCount > maxCount) maxCount = b.doneCount;
    }
    return SizedBox(
      height: 156,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final bucket in buckets)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      '${bucket.doneCount}',
                      style: SeqFonts.monoStyle(
                        fontSize: 10.5,
                        color: SeqTokens.inkMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: Container(
                        height: (bucket.doneCount / maxCount) * 84 +
                            (bucket.doneCount == 0 ? 4 : 0),
                        width: double.infinity,
                        constraints: const BoxConstraints(maxWidth: 28),
                        decoration: BoxDecoration(
                          color: bucket.doneCount == 0
                              ? SeqTokens.chrome
                              : SeqTokens.accentRing,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(6),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      bucket.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SeqFonts.monoStyle(
                        fontSize: 10,
                        color: SeqTokens.inkMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
