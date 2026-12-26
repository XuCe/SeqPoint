import 'package:flutter/material.dart';

import 'seq_tokens.dart';

/// 浅色主题：暖象牙纸底，温润琥珀重点。
ThemeData seqLightTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: SeqTokens.accent,
    brightness: Brightness.light,
  ).copyWith(
    primary: SeqTokens.accentInk,
    surface: SeqTokens.paper,
    onSurface: SeqTokens.ink,
    outlineVariant: SeqTokens.line,
    error: SeqTokens.dangerInk,
  );
  return _base(scheme, SeqTokens.paper, SeqTokens.ink, SeqTokens.inkMuted);
}

/// 深色主题：暖黑底，不做简单反相。
ThemeData seqDarkTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: SeqTokens.darkAccent,
    brightness: Brightness.dark,
  ).copyWith(
    primary: SeqTokens.darkAccent,
    surface: SeqTokens.darkBg,
    onSurface: SeqTokens.darkInk,
    outlineVariant: SeqTokens.darkLine,
  );
  return _base(
    scheme,
    SeqTokens.darkBg,
    SeqTokens.darkInk,
    SeqTokens.darkInkMuted,
  );
}

ThemeData _base(ColorScheme scheme, Color bg, Color ink, Color muted) {
  final isDark = scheme.brightness == Brightness.dark;
  final text = TextTheme(
    displaySmall: TextStyle(
      fontFamily: SeqFonts.serif.first,
      fontFamilyFallback: SeqFonts.serif,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.25,
      color: ink,
    ),
    headlineSmall: TextStyle(
      fontFamily: SeqFonts.serif.first,
      fontFamilyFallback: SeqFonts.serif,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.25,
      color: ink,
    ),
    titleMedium: TextStyle(fontWeight: FontWeight.w600, color: ink),
    bodyMedium: TextStyle(color: ink, height: 1.55),
    bodySmall: TextStyle(color: muted, height: 1.45),
    labelSmall: TextStyle(
      color: muted,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.5,
    ),
  );

  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    fontFamily: SeqFonts.sans.first,
    fontFamilyFallback: SeqFonts.sans,
    textTheme: text,
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: isDark ? SeqTokens.darkRaised : SeqTokens.ink,
      contentTextStyle: TextStyle(
        fontFamily: SeqFonts.sans.first,
        fontFamilyFallback: SeqFonts.sans,
        color: isDark ? SeqTokens.darkInk : SeqTokens.paper,
        fontSize: 13.5,
      ),
      actionTextColor: isDark ? SeqTokens.darkAccent : SeqTokens.accent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: isDark ? SeqTokens.darkRaised : SeqTokens.raised,
      elevation: 6,
      shadowColor: const Color(0x26221E17),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, SeqSpace.minTapTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SeqSpace.radiusControl),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, SeqSpace.minTapTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SeqSpace.radiusControl),
        ),
      ),
    ),
  );
}
