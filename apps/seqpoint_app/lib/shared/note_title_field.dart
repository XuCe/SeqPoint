import 'package:flutter/material.dart';

import '../theme/seq_tokens.dart';

class NoteTitleField extends StatelessWidget {
  const NoteTitleField({
    super.key,
    required this.controller,
    this.inkColor,
    this.hintColor,
  });

  final TextEditingController controller;
  final Color? inkColor;
  final Color? hintColor;

  @override
  Widget build(BuildContext context) {
    final ink = inkColor ?? SeqTokens.noteInk;
    final hint = hintColor ?? SeqTokens.inkMuted;
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.next,
      cursorColor: ink,
      style: SeqFonts.serifStyle(
        color: ink,
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
      decoration: InputDecoration(
        hintText: '标题（选填）',
        hintStyle: SeqFonts.serifStyle(
          color: hint.withValues(alpha: 0.78),
          fontSize: 18,
          fontWeight: FontWeight.w500,
        ),
        border: InputBorder.none,
        filled: false,
        isDense: true,
        contentPadding: const EdgeInsets.only(bottom: 7, top: 2),
      ),
    );
  }
}
