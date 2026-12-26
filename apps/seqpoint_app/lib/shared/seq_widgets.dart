import 'package:flutter/material.dart';

import '../theme/seq_tokens.dart';

/// 页面标题：衬线大字 + 可选的一行说明。
class SeqPageHeader extends StatelessWidget {
  const SeqPageHeader({
    super.key,
    required this.title,
    this.eyebrow,
    this.subtitle,
    this.trailing,
    this.size = 28,
  });

  final String title;
  final String? eyebrow;
  final String? subtitle;
  final Widget? trailing;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (eyebrow != null) ...[
                Text(
                  eyebrow!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.4,
                    color: SeqTokens.inkMuted,
                  ),
                ),
                const SizedBox(height: 5),
              ],
              Text(
                title,
                style: theme.textTheme.displaySmall?.copyWith(
                  fontSize: size,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                  height: 1.22,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 5),
                Text(
                  subtitle!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: SeqTokens.inkMuted,
                    fontSize: 13.5,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// 筛选胶囊。选中时胡桃墨色底，未选中时浅亚麻底加细描边。
class FilterPill extends StatelessWidget {
  const FilterPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? SeqTokens.paper : SeqTokens.inkSoft;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? SeqTokens.ink : SeqTokens.chip,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? SeqTokens.ink
                    : SeqTokens.line.withValues(alpha: 0.7),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: SeqFonts.monoStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: selected ? SeqTokens.line : SeqTokens.inkMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 纸面卡片，细描边 + 轻柔纸感阴影。
class SeqCard extends StatelessWidget {
  const SeqCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = SeqTokens.raised,
    this.borderColor,
    this.shadows,
    this.radius = SeqSpace.radiusCard,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  final Color? borderColor;
  final List<BoxShadow>? shadows;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final effectiveShadows =
        shadows ?? (color == SeqTokens.raised ? SeqTokens.cardShadow : const []);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? SeqTokens.line),
        boxShadow: effectiveShadows,
      ),
      child: child,
    );
  }
}

/// 立体键盘按键提示，如 Ctrl+K。
class KbdHint extends StatelessWidget {
  const KbdHint(this.text, {super.key, this.dark = false});

  final String text;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: dark
              ? SeqTokens.accentSheen.withValues(alpha: 0.72)
              : SeqTokens.paper,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: dark
                ? SeqTokens.accentInk.withValues(alpha: 0.18)
                : SeqTokens.line,
          ),
          boxShadow: [
            BoxShadow(
              color: dark
                  ? SeqTokens.accentInk.withValues(alpha: 0.10)
                  : const Color(0x14221E17),
              offset: const Offset(0, 1),
              blurRadius: 0,
            ),
          ],
        ),
        child: Text(
          text,
          style: SeqFonts.monoStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: dark ? SeqTokens.accentInk : SeqTokens.inkMuted,
            height: 1.15,
          ),
        ),
      );
}

/// 小标签：事项 / 备注 / 时间 / #标签。
class SeqBadge extends StatelessWidget {
  const SeqBadge(
    this.text, {
    super.key,
    this.tone = SeqBadgeTone.neutral,
    this.mono = false,
  });

  final String text;
  final SeqBadgeTone tone;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (tone) {
      SeqBadgeTone.accent => (SeqTokens.accentSoft, SeqTokens.accentInk),
      SeqBadgeTone.danger => (SeqTokens.dangerBg, SeqTokens.dangerInk),
      SeqBadgeTone.good => (SeqTokens.goodBg, SeqTokens.goodInk),
      SeqBadgeTone.neutral => (SeqTokens.chrome, SeqTokens.inkSoft),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        text,
        style: mono
            ? SeqFonts.monoStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: fg,
              )
            : TextStyle(
                fontSize: 11.5,
                color: fg,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
      ),
    );
  }
}

enum SeqBadgeTone { neutral, accent, danger, good }

/// 品牌里的"序点"：时间线上可点的圆点。
class SeqDot extends StatelessWidget {
  const SeqDot({
    super.key,
    required this.done,
    this.overdue = false,
    this.size = 20,
  });

  final bool done;
  final bool overdue;
  final double size;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done ? SeqTokens.accentInk : SeqTokens.raised,
          border: done
              ? null
              : Border.all(
                  color: overdue ? SeqTokens.dangerInk : const Color(0xFFB5AC9B),
                  width: 1.75,
                ),
        ),
        child: done
            ? Icon(Icons.check, size: size * 0.62, color: SeqTokens.paper)
            : null,
      );
}

/// 时间线上的"现在"指示线。
class NowMarker extends StatelessWidget {
  const NowMarker({super.key, required this.now, this.timeWidth = 58});

  final DateTime now;
  final double timeWidth;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: timeWidth,
              child: Text(
                formatClock(now),
                textAlign: TextAlign.right,
                style: SeqFonts.monoStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: SeqTokens.accentInk,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 24,
              alignment: Alignment.center,
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: SeqTokens.accentRing,
                  boxShadow: const [
                    BoxShadow(
                      color: SeqTokens.paper,
                      spreadRadius: 2.5,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Container(
                height: 1.8,
                decoration: BoxDecoration(
                  color: SeqTokens.accentRing,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: SeqTokens.accentSoft,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                '现在',
                style: TextStyle(
                  fontSize: 11.5,
                  color: SeqTokens.accentInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
}

String formatClock(DateTime t) {
  t = t.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

String weekdayName(DateTime d) =>
    const ['周一', '周二', '周三', '周四', '周五', '周六', '周日'][d.weekday - 1];

String greetingOf(DateTime t) {
  if (t.hour < 6) return '夜深了';
  if (t.hour < 12) return '早上好';
  if (t.hour < 18) return '下午好';
  return '晚上好';
}

/// 相对日期 + 时刻：今天 09:00 / 明天 14:00 / 5月6日 09:00。
String formatDue(DateTime due, DateTime now) {
  due = due.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(due.year, due.month, due.day);
  final diff = day.difference(today).inDays;
  final clock = formatClock(due);
  return switch (diff) {
    0 => '今天 $clock',
    1 => '明天 $clock',
    -1 => '昨天 $clock',
    _ => '${due.month}月${due.day}日 $clock',
  };
}
