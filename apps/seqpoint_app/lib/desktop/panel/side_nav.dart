import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../../shared/seq_widgets.dart';
import '../../theme/seq_tokens.dart';
import 'main_panel.dart';

/// 左侧导航（236px 亚麻纸色栏）：品牌 → 记一笔 → 搜索 → 四个去处 → 标签 → 同步与设置卡片。
///
/// 同步状态块同时是设置入口，诚实展示"仅本机 / 自动同步已关闭 / 已自动同步"。
class SideNav extends StatelessWidget {
  const SideNav({
    super.key,
    required this.current,
    required this.onSelect,
    this.todayCount = 0,
    this.noteCount = 0,
    this.closedCount = 0,
    this.onSearch,
    this.onCreate,
    this.createHint,
    this.tags = const [],
    this.selectedTagId,
    this.onTag,
    this.syncLabel = '仅本机',
    this.synced = false,
    this.onQuit,
  });

  final PanelSection current;
  final ValueChanged<PanelSection> onSelect;
  final int todayCount;
  final int noteCount;
  final int closedCount;
  final VoidCallback? onSearch;
  final VoidCallback? onCreate;

  /// "记一笔"全局快捷键的提示，未注册全局快捷键时为空。
  final String? createHint;
  final List<(Tag, int)> tags;
  final String? selectedTagId;
  final ValueChanged<Tag>? onTag;
  final String syncLabel;
  final bool synced;
  final VoidCallback? onQuit;

  static bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  Widget build(BuildContext context) {
    final entries = <(PanelSection, IconData, String, int)>[
      (PanelSection.today, Icons.wb_sunny_outlined, '今日', todayCount),
      (PanelSection.notes, Icons.sticky_note_2_outlined, '便签', noteCount),
      (PanelSection.items, Icons.checklist_rounded, '事项', 0),
      (PanelSection.calendar, Icons.calendar_month_outlined, '日历', 0),
      (PanelSection.analytics, Icons.insights_outlined, '复盘', 0),
      (PanelSection.closed, Icons.inventory_2_outlined, '已关闭', 0),
    ];
    return Container(
      width: 236,
      color: SeqTokens.chrome,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Brand(),
          if (onCreate != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(11),
                child: InkWell(
                  onTap: onCreate,
                  borderRadius: BorderRadius.circular(11),
                  child: Ink(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [SeqTokens.accentSheen, SeqTokens.accent],
                      ),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: SeqTokens.accentRing.withValues(alpha: 0.65),
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x12221E17),
                          blurRadius: 4,
                          offset: Offset(0, 1.5),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.edit_outlined,
                          size: 17,
                          color: SeqTokens.ink,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '记一笔',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: SeqTokens.ink,
                            ),
                          ),
                        ),
                        if (createHint != null) KbdHint(createHint!, dark: true),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (onSearch != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Material(
                color: SeqTokens.raised,
                borderRadius: BorderRadius.circular(11),
                child: InkWell(
                  onTap: onSearch,
                  borderRadius: BorderRadius.circular(11),
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: SeqTokens.line),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.search,
                          size: 16,
                          color: SeqTokens.inkMuted,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            '搜索',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: SeqTokens.inkMuted,
                            ),
                          ),
                        ),
                        KbdHint(_mac ? '⌘K' : 'Ctrl+K'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          for (final (section, icon, label, count) in entries)
            _NavItem(
              icon: icon,
              label: label,
              selected: current == section,
              badge: count > 0 ? '$count' : null,
              accentBadge: section == PanelSection.today,
              onTap: () => onSelect(section),
            ),
          if (tags.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 16, 14, 10),
              child: Divider(height: 1, color: SeqTokens.line),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 20, 6),
              child: Text(
                '标签',
                style: TextStyle(
                  fontSize: 11.5,
                  letterSpacing: 0.6,
                  fontWeight: FontWeight.w500,
                  color: SeqTokens.inkMuted,
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  for (final (tag, count) in tags)
                    _NavItem(
                      icon: Icons.tag,
                      label: tag.name,
                      selected:
                          current == PanelSection.items && selectedTagId == tag.id,
                      badge: count > 0 ? '$count' : null,
                      dense: true,
                      onTap: () => onTag?.call(tag),
                    ),
                ],
              ),
            ),
          ] else
            const Spacer(),
          _SyncBlock(
            label: syncLabel,
            synced: synced,
            selected: current == PanelSection.settings,
            onTap: () => onSelect(PanelSection.settings),
            onQuit: onQuit,
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 14, 18),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Image.asset(
              'assets/brand/logo.png',
              width: 32,
              height: 32,
              excludeFromSemantics: true,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '序点',
              maxLines: 1,
              style: SeqFonts.serifStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: SeqTokens.ink,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncBlock extends StatelessWidget {
  const _SyncBlock({
    required this.label,
    required this.synced,
    required this.selected,
    required this.onTap,
    this.onQuit,
  });

  final String label;
  final bool synced;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onQuit;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
        child: Container(
          decoration: BoxDecoration(
            color: selected
                ? SeqTokens.raised
                : SeqTokens.raised.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? SeqTokens.accentRing.withValues(alpha: 0.6)
                  : SeqTokens.line,
            ),
            boxShadow: selected ? SeqTokens.navPillShadow : const [],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                onTap: onTap,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                  child: Row(
                    children: [
                      Container(
                        width: 7.5,
                        height: 7.5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: synced ? SeqTokens.syncDot : SeqTokens.inkFaint,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: SeqTokens.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1, indent: 12, endIndent: 12, color: SeqTokens.lineSoft),
              Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: onTap,
                      borderRadius: BorderRadius.only(
                        bottomLeft: const Radius.circular(11),
                        bottomRight: Radius.circular(onQuit == null ? 11 : 0),
                      ),
                      child: const Padding(
                        padding: EdgeInsets.fromLTRB(12, 8, 8, 8),
                        child: Row(
                          children: [
                            Icon(
                              Icons.settings_outlined,
                              size: 15,
                              color: SeqTokens.inkMuted,
                            ),
                            SizedBox(width: 7),
                            Text(
                              '设置',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: SeqTokens.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (onQuit != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: IconButton(
                        key: const ValueKey('nav-quit'),
                        tooltip: '退出序点',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 30,
                        ),
                        padding: EdgeInsets.zero,
                        icon: const Icon(
                          Icons.power_settings_new_rounded,
                          size: 15.5,
                          color: SeqTokens.inkMuted,
                        ),
                        onPressed: onQuit,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
    this.accentBadge = false,
    this.dense = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;
  final bool accentBadge;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? SeqTokens.ink : SeqTokens.inkSoft;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1.5),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          hoverColor: SeqTokens.raised.withValues(alpha: 0.5),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: dense ? 6.5 : 9,
            ),
            decoration: BoxDecoration(
              color: selected ? SeqTokens.raised : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: selected ? SeqTokens.line : Colors.transparent,
              ),
              boxShadow: selected ? SeqTokens.navPillShadow : const [],
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: dense ? 15 : 17.5,
                  color: selected ? SeqTokens.accentRing : SeqTokens.inkMuted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: dense ? 13 : 13.5,
                      color: fg,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (badge != null)
                  accentBadge
                      ? Container(
                          key: const ValueKey('today-badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7.5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: SeqTokens.accentSoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badge!,
                            style: SeqFonts.monoStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: SeqTokens.accentInk,
                            ),
                          ),
                        )
                      : Text(
                          badge!,
                          style: SeqFonts.monoStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: SeqTokens.inkMuted,
                          ),
                        ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
