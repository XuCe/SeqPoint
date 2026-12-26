import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../theme/seq_tokens.dart';
import 'open_note.dart';
import 'seq_widgets.dart';

/// 事项行。列表、今日时间线共用。
///
/// 圆点即勾选：点一下完成，再点一下撤销。时间线模式下左侧是等宽时刻、
/// 中间是串起一天的竖线，与品牌"序点"同一个意象。
class ItemTile extends StatelessWidget {
  const ItemTile({
    super.key,
    required this.item,
    this.tagNames = const [],
    this.sourceNoteTitle,
    this.sourceNoteId,
    this.onToggle,
    this.onTap,
    this.onToggleImportant,
    this.onToggleSuspend,
    this.onDelete,
    this.timeline = false,
    this.timeLabel,
    this.first = false,
    this.last = false,
    this.now,
  });

  final Item item;
  final List<String> tagNames;
  final String? sourceNoteTitle;
  final String? sourceNoteId;
  final VoidCallback? onToggle;
  final VoidCallback? onTap;
  final VoidCallback? onToggleImportant;
  final VoidCallback? onToggleSuspend;
  final VoidCallback? onDelete;

  /// 时间线模式：左侧时刻 + 竖线串联。
  final bool timeline;
  final String? timeLabel;
  final bool first;
  final bool last;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = item.isDone;
    final current = now ?? DateTime.now();
    final suspended = !done && item.isSuspendedAt(current);
    final overdue = !suspended && item.isOverdue(current);

    final title = Row(
      children: [
        Flexible(
          child: Text(
            item.title,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 14.5,
              fontWeight: done ? FontWeight.w400 : FontWeight.w500,
              color: done ? SeqTokens.inkMuted : null,
              decoration: done ? TextDecoration.lineThrough : null,
              decorationColor: SeqTokens.inkMuted,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (item.isImportant) ...[
          const SizedBox(width: 6),
          const Icon(Icons.star_rounded, size: 15, color: SeqTokens.accentRing),
        ],
        if (suspended) ...[
          const SizedBox(width: 6),
          const SeqBadge('已挂起'),
        ],
      ],
    );

    final meta = <String>[
      if (sourceNoteTitle != null) sourceNoteTitle!,
      for (final name in tagNames) '#$name',
    ];
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        title,
        if (meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              meta.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 12.5),
            ),
          ),
      ],
    );

    final dot = GestureDetector(
      onTap: onToggle,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Semantics(
          button: true,
          checked: done,
          label: done ? '标记为未完成' : '标记为完成',
          child: SeqDot(done: done, overdue: overdue),
        ),
      ),
    );

    Future<void> showContextMenu(TapUpDetails details) async {
      final hasActions = onToggleImportant != null ||
          onToggleSuspend != null ||
          sourceNoteId != null ||
          onDelete != null;
      if (!hasActions) return;
      final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
      if (overlay == null) return;
      final action = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(
          details.globalPosition & const Size(1, 1),
          Offset.zero & overlay.size,
        ),
        items: [
          if (onToggleImportant != null)
            PopupMenuItem(
              value: 'important',
              child: Text(item.isImportant ? '取消重要' : '标记重要'),
            ),
          if (onToggleSuspend != null)
            PopupMenuItem(
              value: 'suspend',
              child: Text(suspended ? '解除挂起' : '挂起到明天 09:00'),
            ),
          if (sourceNoteId != null)
            const PopupMenuItem(value: 'note', child: Text('查看来源便签')),
          if (onDelete != null)
            const PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      );
      if (action == null || !context.mounted) return;
      switch (action) {
        case 'important':
          onToggleImportant?.call();
        case 'suspend':
          onToggleSuspend?.call();
        case 'note':
          if (sourceNoteId != null) await openNote(context, sourceNoteId!);
        case 'delete':
          onDelete?.call();
      }
    }

    if (!timeline) {
      return GestureDetector(
        onSecondaryTapUp: showContextMenu,
        child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        hoverColor: SeqTokens.chrome.withValues(alpha: 0.65),
        child: Container(
          constraints: const BoxConstraints(minHeight: SeqSpace.minTapTarget + 4),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              dot,
              const SizedBox(width: 10),
              Expanded(child: body),
              if (item.dueAt != null) ...[
                const SizedBox(width: 12),
                Text(
                  formatDue(item.dueAt!, current),
                  style: SeqFonts.monoStyle(
                    fontSize: 12,
                    color: overdue ? SeqTokens.dangerInk : SeqTokens.inkMuted,
                    fontWeight: overdue ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
        ),
      );
    }

    final label =
        timeLabel ?? (item.dueAt == null ? '' : formatClock(item.dueAt!));
    return GestureDetector(
      onSecondaryTapUp: showContextMenu,
      child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      hoverColor: SeqTokens.chrome.withValues(alpha: 0.65),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 58,
              child: Padding(
                padding: const EdgeInsets.only(top: 13),
                child: Text(
                  label,
                  textAlign: TextAlign.right,
                  style: SeqFonts.monoStyle(
                    fontSize: 12,
                    color: overdue ? SeqTokens.dangerInk : SeqTokens.inkMuted,
                    fontWeight: overdue ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 24,
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  if (!(first && last))
                    Positioned(
                      top: first ? 22 : 0,
                      bottom: last ? null : 0,
                      height: last ? 22 : null,
                      child: Container(width: 1.5, color: SeqTokens.line),
                    ),
                  Padding(padding: const EdgeInsets.only(top: 10), child: dot),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10.5),
                child: body,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
