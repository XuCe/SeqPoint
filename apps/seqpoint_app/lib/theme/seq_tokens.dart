import 'package:flutter/material.dart';

/// 单张便签纸的配套色彩：纸面、编辑底、顶栏、描边、主墨与辅墨。
///
/// 每种纸张独立校准墨色，避免在蓝/绿/粉便签上沿用黄褐色文字。
class SeqNotePalette {
  const SeqNotePalette({
    required this.card,
    required this.editor,
    required this.toolbar,
    required this.border,
    required this.ink,
    required this.muted,
  });

  final Color card;
  final Color editor;
  final Color toolbar;
  final Color border;
  final Color ink;
  final Color muted;
}

/// 设计令牌（方案 A：温润纸感 · 现代杂志风）。
///
/// 暖象牙纸底 + 亚麻侧栏 + 琥珀重点 + 五色独立校准便签纸。
/// 便签纸在明暗主题下保持同色——纸就是纸。
abstract final class SeqTokens {
  // 浅色（Warm Paper Editorial V2）
  static const paper = Color(0xFFFAF7F0);
  static const raised = Color(0xFFFFFFFF);
  static const ink = Color(0xFF221E17);
  static const inkSoft = Color(0xFF574F42);
  static const inkMuted = Color(0xFF756C5D);
  static const inkFaint = Color(0xFF8F8676);
  static const line = Color(0xFFE6DEC8);
  static const lineSoft = Color(0xFFF0E9DA);
  static const accent = Color(0xFFF3C64F);
  static const accentRing = Color(0xFFD99B1E);
  static const accentSheen = Color(0xFFF9DB7E);
  static const accentSoft = Color(0xFFFDF3D1);
  static const accentInk = Color(0xFF5C4309);

  /// 侧栏与底部导航的底色，比纸面略深一层。
  static const chrome = Color(0xFFF2EDE2);
  static const chip = Color(0xFFECE6D9);

  // 语义色
  static const goodInk = Color(0xFF3A7D4C);
  static const goodBg = Color(0xFFE3F1E6);
  static const dangerInk = Color(0xFFA64038);
  static const dangerBg = Color(0xFFFAE6E4);
  static const syncDot = Color(0xFF3A7D4C);

  // 便签纸（明暗一致，保持测试与视觉锚点不变）
  static const noteYellow = Color(0xFFF6DC85);
  static const noteInk = Color(0xFF3A3012);

  // 深色（暖黑底，不做简单反相）
  static const darkBg = Color(0xFF1B1915);
  static const darkRaised = Color(0xFF242019);
  static const darkInk = Color(0xFFECE7DB);
  static const darkInkMuted = Color(0xFFA39B89);
  static const darkLine = Color(0xFF3B362A);
  static const darkAccent = Color(0xFFE5BE44);
  static const darkAccentSoft = Color(0xFF3B3319);

  // 共享微阴影（轻薄纸感，无荧光外发光）
  static const cardShadow = <BoxShadow>[
    BoxShadow(color: Color(0x0B221E17), blurRadius: 10, offset: Offset(0, 2)),
  ];
  static const navPillShadow = <BoxShadow>[
    BoxShadow(color: Color(0x0D221E17), blurRadius: 6, offset: Offset(0, 1)),
  ];
  static const composerFocusShadow = <BoxShadow>[
    BoxShadow(color: Color(0x28F3C64F), blurRadius: 0, spreadRadius: 3),
    BoxShadow(color: Color(0x12221E17), blurRadius: 14, offset: Offset(0, 4)),
  ];

  /// 便签可选底色。
  static const noteColors = <String, Color>{
    'yellow': noteYellow,
    'blue': Color(0xFFD5E6F5),
    'green': Color(0xFFD7EAD4),
    'pink': Color(0xFFF3D9DF),
    'gray': Color(0xFFE6E2D8),
  };

  /// 按颜色键返回完整的便签纸面与墨色组合。
  static SeqNotePalette notePalette(String? colorKey) => switch (colorKey) {
        'blue' => const SeqNotePalette(
            card: Color(0xFFD5E6F5),
            editor: Color(0xFFEEF5FB),
            toolbar: Color(0xFFDCEAF6),
            border: Color(0xFFBDD5EA),
            ink: Color(0xFF1A2D3F),
            muted: Color(0xFF496884),
          ),
        'green' => const SeqNotePalette(
            card: Color(0xFFD7EAD4),
            editor: Color(0xFFEFF7ED),
            toolbar: Color(0xFFDFEFDC),
            border: Color(0xFFBBD9B6),
            ink: Color(0xFF1D3321),
            muted: Color(0xFF486E50),
          ),
        'pink' => const SeqNotePalette(
            card: Color(0xFFF3D9DF),
            editor: Color(0xFFFCF1F3),
            toolbar: Color(0xFFF7E3E7),
            border: Color(0xFFE6C2CA),
            ink: Color(0xFF3B1E25),
            muted: Color(0xFF7E4A57),
          ),
        'gray' => const SeqNotePalette(
            card: Color(0xFFE6E2D8),
            editor: Color(0xFFF5F3EE),
            toolbar: Color(0xFFECE8E0),
            border: Color(0xFFD5CFC2),
            ink: Color(0xFF2A2722),
            muted: Color(0xFF666056),
          ),
        _ => const SeqNotePalette(
            card: noteYellow,
            editor: Color(0xFFFFF9DB),
            toolbar: Color(0xFFFCEEB8),
            border: Color(0xFFEAD07A),
            ink: noteInk,
            muted: Color(0xFF735E1E),
          ),
      };

  /// 便签窗口与编辑器的暖纸底色与顶栏色。
  static (Color paper, Color bar) noteSurface(String? colorKey) {
    final p = notePalette(colorKey);
    return (p.editor, p.toolbar);
  }
}

/// 字体：中英双语三栈（Fraunces + 思源宋体 / Plus Jakarta Sans + 思源黑体 / JetBrains Mono）。
abstract final class SeqFonts {
  static const serif = [
    'Fraunces',
    'Noto Serif SC',
    'Songti SC',
    'STZhongsong',
    'Microsoft YaHei UI',
  ];
  static const sans = [
    'Plus Jakarta Sans',
    'Noto Sans SC',
    'PingFang SC',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'DengXian',
  ];
  static const mono = [
    'JetBrains Mono',
    'Cascadia Mono',
    'Consolas',
    'Noto Sans SC',
    'Microsoft YaHei UI',
  ];

  /// 衬线标题样式（英文与数字用 Fraunces，中文用 Noto Serif SC）。
  static TextStyle serifStyle({
    double fontSize = 18,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
    double? height,
    double letterSpacing = -0.2,
  }) =>
      TextStyle(
        fontFamily: serif.first,
        fontFamilyFallback: serif,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  /// 等宽数字样式（时间轴时刻、快捷键键帽、进度计数）。
  static TextStyle monoStyle({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
    double? letterSpacing,
  }) =>
      TextStyle(
        fontFamily: mono.first,
        fontFamilyFallback: mono,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

/// 间距与圆角。
abstract final class SeqSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const radiusCard = 15.0;
  static const radiusControl = 10.0;

  /// 移动端最小可点击高度。
  static const minTapTarget = 44.0;
}
