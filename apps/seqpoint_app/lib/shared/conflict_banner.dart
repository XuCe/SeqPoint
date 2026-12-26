import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../theme/seq_tokens.dart';
import 'seq_widgets.dart';

/// 重要日程冲突预警横幅（暖琥珀编辑风）。
class ConflictBanner extends StatelessWidget {
  const ConflictBanner({
    super.key,
    required this.conflicts,
    required this.onTapItem,
  });

  final List<ScheduleConflict> conflicts;
  final ValueChanged<Item> onTapItem;

  @override
  Widget build(BuildContext context) {
    if (conflicts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: SeqCard(
        color: SeqTokens.accentSoft,
        borderColor: SeqTokens.accentRing.withValues(alpha: 0.55),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: SeqTokens.accentInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '检测到 ${conflicts.length} 组重要日程时间过近',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: SeqTokens.accentInk,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final conflict in conflicts)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${formatClock(conflict.start)}–${formatClock(conflict.end)}',
                      style: SeqFonts.monoStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: SeqTokens.accentInk,
                      ),
                    ),
                    for (final item in conflict.items)
                      ActionChip(
                        visualDensity: VisualDensity.compact,
                        backgroundColor: SeqTokens.raised,
                        side: BorderSide(
                          color: SeqTokens.accentRing.withValues(alpha: 0.45),
                        ),
                        label: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: SeqTokens.ink,
                          ),
                        ),
                        onPressed: () => onTapItem(item),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
