import 'package:flutter/material.dart';
import 'package:seqpoint_core/seqpoint_core.dart';

import '../theme/seq_tokens.dart';

/// 便签缩略卡。便签墙上的一张纸：标题、前几行、进度。
///
/// 每种纸色使用独立的墨色与描边，悬停时轻柔微抬；事项全部完成时底部换成"揭走"。
class NoteCard extends StatefulWidget {
  const NoteCard({
    super.key,
    required this.note,
    required this.doneCount,
    required this.totalCount,
    this.selected = false,
    this.onTap,
    this.onPeel,
    this.onTogglePin,
    this.onTrash,
    this.onChangeColor,
  });

  final Note note;
  final int doneCount;
  final int totalCount;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onPeel;
  final VoidCallback? onTogglePin;
  final VoidCallback? onTrash;
  final ValueChanged<String>? onChangeColor;

  @override
  State<NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<NoteCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final palette = SeqTokens.notePalette(note.color);
    final lines = note.lines
        .map(Note.lineTitle)
        .where((l) => l.isNotEmpty)
        .toList();
    final hasTitle = note.title != null && note.title!.trim().isNotEmpty;
    final title = hasTitle
        ? note.title!.trim()
        : (lines.isEmpty ? '（空便签）' : lines.first);
    final body = hasTitle ? lines : lines.skip(1).toList();
    final allDone = widget.totalCount > 0 && widget.doneCount == widget.totalCount;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    const shape = BorderRadius.only(
      topLeft: Radius.circular(6),
      topRight: Radius.circular(6),
      bottomRight: Radius.circular(8),
      bottomLeft: Radius.circular(18),
    );
    final lift = _hovered && !reduceMotion ? -2.0 : 0.0;

    Future<void> showContextMenu(TapUpDetails details) async {
      final hasActions = widget.onTogglePin != null ||
          widget.onPeel != null ||
          widget.onTrash != null ||
          widget.onChangeColor != null;
      if (!hasActions) return;
      final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
      if (overlay == null) return;
      const colorLabels = <String, String>{
        'yellow': '黄色',
        'blue': '蓝色',
        'green': '绿色',
        'pink': '粉色',
        'gray': '灰色',
      };
      final action = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(
          details.globalPosition & const Size(1, 1),
          Offset.zero & overlay.size,
        ),
        items: [
          if (widget.onTogglePin != null)
            PopupMenuItem(
              value: 'pin',
              child: Text(note.pinned ? '取消置顶' : '置顶便签'),
            ),
          if (widget.onPeel != null)
            const PopupMenuItem(value: 'peel', child: Text('揭走归档')),
          if (widget.onTrash != null)
            const PopupMenuItem(value: 'trash', child: Text('移入回收站')),
          if (widget.onChangeColor != null) ...[
            const PopupMenuDivider(),
            for (final entry in SeqTokens.noteColors.entries)
              PopupMenuItem(
                value: 'color:${entry.key}',
                child: Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: entry.value,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: SeqTokens.notePalette(entry.key).border,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('底色：${colorLabels[entry.key] ?? entry.key}'),
                  ],
                ),
              ),
          ],
        ],
      );
      if (action == null || !mounted) return;
      if (action == 'pin') {
        widget.onTogglePin?.call();
      } else if (action == 'peel') {
        widget.onPeel?.call();
      } else if (action == 'trash') {
        widget.onTrash?.call();
      } else if (action.startsWith('color:')) {
        widget.onChangeColor?.call(action.substring(6));
      }
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onSecondaryTapUp: showContextMenu,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, lift, 0),
        decoration: BoxDecoration(
          color: palette.card,
          borderRadius: shape,
          border: Border.all(
            color: widget.selected
                ? palette.ink.withValues(alpha: 0.78)
                : palette.border,
            width: widget.selected ? 2 : 1,
          ),
          boxShadow: [
            BoxShadow(
              color: palette.ink.withValues(alpha: _hovered ? 0.14 : 0.09),
              blurRadius: _hovered ? 20 : 14,
              offset: Offset(0, _hovered ? 8 : 5),
            ),
            if (widget.selected)
              BoxShadow(
                color: palette.ink.withValues(alpha: 0.12),
                blurRadius: 0,
                spreadRadius: 2,
              ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: shape,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 15, 16, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: SeqFonts.serifStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: palette.ink,
                            height: 1.3,
                            letterSpacing: -0.15,
                          ),
                          maxLines: hasTitle ? 1 : 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (note.pinned)
                        Icon(
                          Icons.push_pin,
                          size: 14,
                          color: palette.muted,
                        ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Expanded(
                    child: Text(
                      body.join('\n'),
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.55,
                        color: palette.ink.withValues(alpha: 0.90),
                      ),
                      maxLines: 6,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (widget.totalCount == 0)
                    Row(
                      children: [
                        Icon(
                          Icons.auto_awesome_outlined,
                          size: 13.5,
                          color: palette.muted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '待整理',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: palette.muted,
                          ),
                        ),
                      ],
                    )
                  else if (allDone && widget.onPeel != null)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '都办完了',
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        OutlinedButton(
                          onPressed: widget.onPeel,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: palette.ink,
                            backgroundColor: palette.editor,
                            side: BorderSide(color: palette.border),
                            minimumSize: const Size(0, 30),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            visualDensity: VisualDensity.compact,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: const Text(
                            '揭走',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: widget.doneCount / widget.totalCount,
                            minHeight: 3.5,
                            backgroundColor: palette.ink.withValues(alpha: 0.14),
                            color: palette.ink.withValues(alpha: 0.75),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          allDone
                              ? '全部完成'
                              : '${widget.doneCount} / ${widget.totalCount} 完成',
                          style: SeqFonts.monoStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: palette.muted,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
