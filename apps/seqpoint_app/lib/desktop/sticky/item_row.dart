import 'package:flutter/material.dart';

import '../../theme/seq_tokens.dart';

/// 便签内的一行。三种形态：纯文本行、待办行（○）、已完成行（划线）。
///
/// 纯文本行 hover 时行首浮现 ○，点击即把该行转为事项——这是 AI 关闭时的手动路径。
class ItemRow extends StatefulWidget {
  const ItemRow({
    super.key,
    required this.text,
    this.isItem = false,
    this.isDone = false,
    this.inkColor,
    this.mutedColor,
    this.dueLabel,
    this.hoverColor,
    this.onToggle,
    this.onConvert,
    this.onEdit,
    this.onFocusChange,
  });

  final String text;
  final bool isItem;
  final bool isDone;
  final Color? inkColor;
  final Color? mutedColor;
  final String? dueLabel;
  final Color? hoverColor;
  final VoidCallback? onToggle;
  final VoidCallback? onConvert;
  final VoidCallback? onEdit;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<ItemRow> createState() => _ItemRowState();
}

class _ItemRowState extends State<ItemRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ink = widget.inkColor ?? SeqTokens.noteInk;
    final muted = widget.mutedColor ?? const Color(0xFF8A7A45);
    final hover = widget.hoverColor ?? ink.withValues(alpha: 0.06);
    final dueLabel = widget.dueLabel;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        color: _hovered ? hover : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: widget.isItem ? widget.onToggle : widget.onConvert,
          onFocusChange: widget.onFocusChange,
          borderRadius: BorderRadius.circular(9),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.isItem)
                  SizedBox(
                    width: 26,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _Circle(
                        done: widget.isDone,
                        faded: false,
                        ink: ink,
                        muted: muted,
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    widget.text.isEmpty ? ' ' : widget.text,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.5,
                      fontWeight: widget.isItem && !widget.isDone
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color: widget.isDone ? muted : ink,
                      decoration:
                          widget.isDone ? TextDecoration.lineThrough : null,
                      decorationColor: muted,
                    ),
                  ),
                ),
                if (widget.isItem && dueLabel != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: ink.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      dueLabel,
                      style: SeqFonts.monoStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: widget.isDone ? muted : ink,
                      ),
                    ),
                  ),
                ],
                if (!widget.isItem && widget.onConvert != null)
                  SizedBox(
                    width: 22,
                    child: _hovered
                        ? _Circle(done: false, faded: true, ink: ink, muted: muted)
                        : null,
                  ),
                if (widget.isItem && widget.onEdit != null) ...[
                  const SizedBox(width: 2),
                  IconButton(
                    tooltip: '编辑事项',
                    icon: Icon(
                      Icons.edit_outlined,
                      size: 16,
                      color: muted.withValues(alpha: _hovered ? 1.0 : 0.72),
                    ),
                    onPressed: widget.onEdit,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    visualDensity: VisualDensity.compact,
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

class _Circle extends StatelessWidget {
  const _Circle({
    required this.done,
    required this.faded,
    required this.ink,
    required this.muted,
  });

  final bool done;
  final bool faded;
  final Color ink;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: faded ? 0.45 : 1,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done ? ink : Colors.white.withValues(alpha: 0.65),
          border: done
              ? null
              : Border.all(color: muted.withValues(alpha: 0.8), width: 1.6),
        ),
        child: done
            ? const Icon(Icons.check, size: 12, color: Colors.white)
            : null,
      ),
    );
  }
}
