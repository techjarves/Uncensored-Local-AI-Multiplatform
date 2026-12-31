import 'package:flutter/material.dart';

extension ThemeExt on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  Color get bg => Theme.of(this).scaffoldBackgroundColor;
  Color get bgSidebar =>
      isDark ? AppColors.darkBgSidebar : AppColors.lightBgSidebar;
  Color get bgPanel => Theme.of(this).colorScheme.surface;
  Color get bgCard => isDark ? AppColors.darkBgCard : AppColors.lightBgCard;
  Color get bgInput => isDark ? AppColors.darkBgInput : AppColors.lightBgInput;
  Color get bgMsgAi => isDark ? AppColors.darkBgMsgAi : AppColors.lightBgMsgAi;
  Color get bgMsgUser =>
      isDark ? AppColors.darkBgMsgUser : AppColors.lightBgMsgUser;
  Color get bgHover => isDark ? AppColors.darkBgHover : AppColors.lightBgHover;
  Color get border => Theme.of(this).dividerColor;
  Color get borderFaint =>
      isDark ? AppColors.darkBorderFaint : AppColors.lightBorderFaint;

  Color get text => isDark ? AppColors.darkText : AppColors.lightText;
  Color get textM => isDark ? AppColors.darkTextM : AppColors.lightTextM;
  Color get textD => isDark ? AppColors.darkTextD : AppColors.lightTextD;

  /// High-contrast monochrome primary button fill (#141413 light / #F2F1EE dark).
  Color get primaryFill =>
      isDark ? AppColors.darkPrimaryFill : AppColors.lightPrimaryFill;

  /// High-contrast ink rendered on top of [primaryFill].
  Color get onPrimaryFill =>
      isDark ? AppColors.darkOnPrimaryFill : AppColors.lightOnPrimaryFill;

  Color get orangeText => isDark ? AppColors.orange : AppColors.lightOrangeText;
  Color get greenText => isDark ? AppColors.green : AppColors.lightGreenText;
  Color get redText => isDark ? AppColors.darkRedText : AppColors.lightRedText;
  Color get accentText =>
      isDark ? AppColors.darkAccentText : AppColors.lightAccentText;
  Color get standardText =>
      isDark ? AppColors.darkStandardText : AppColors.lightStandardText;
  Color get uncensoredText =>
      isDark ? AppColors.darkRedText : AppColors.lightRedText;
}

/// Editorial minimalist monochrome palette with warm alabaster (light) and
/// deep obsidian (dark) surfaces, tuned for WCAG AA contrast.
class AppColors {
  AppColors._();

  /// Offline-safe serif stack for editorial greetings and headings.
  static const List<String> serifFontFallback = [
    'Georgia',
    'Noto Serif',
    'Times New Roman',
    'serif',
  ];

  /// Helper to build an editorial serif [TextStyle] using offline-safe fonts.
  static TextStyle serifStyle({
    double fontSize = 26,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double letterSpacing = -0.4,
    double? height,
  }) {
    return TextStyle(
      fontFamily: 'Georgia',
      fontFamilyFallback: serifFontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      letterSpacing: letterSpacing,
      height: height,
    );
  }

  // ── Monochrome & Semantic Accents ──────────────────────────────
  // Neutral charcoal keeps legacy AppTheme references cohesive and non-purple.
  static const accent = Color(0xFF3F4248);
  static const accentDim = Color(0xFF2B2D32);
  static const accentHi = Color(0xFFA1A1AA);
  static const green = Color(0xFF3FB950);
  static const red = Color(0xFFF85149);
  static const orange = Color(0xFFE3B341);

  // ── Primary Monochrome Fills ───────────────────────────────────
  static const lightPrimaryFill = Color(0xFF141413); // ~17.6:1 with #FAF9F7
  static const lightOnPrimaryFill = Color(0xFFFAF9F7);
  static const darkPrimaryFill = Color(0xFFF2F1EE); // ~17.2:1 with #0D0E10
  static const darkOnPrimaryFill = Color(0xFF0D0E10);

  // ── Accessible semantic button fills & text tones ──────────────
  static const accentButtonFill = Color(0xFF141413);
  static const greenButtonFill = Color(0xFF15803D); // ~5.1:1 with white
  static const redButtonFill = Color(0xFFDC2626); // ~4.8:1 with white
  static const onOrange = Color(0xFF1A1A1A); // ~9.2:1 on orange

  static const lightOrangeText = Color(0xFF92400E);
  static const lightGreenText = Color(0xFF166534);
  static const lightRedText = Color(0xFFB91C1C);
  static const lightAccentText = Color(0xFF141413);
  static const lightStandardText = Color(0xFF3F3F46);

  static const darkRedText = Color(0xFFF87171);
  static const darkAccentText = Color(0xFFF2F1EE);
  static const darkStandardText = Color(0xFFD4D4D8);

  // ── Dark Theme — Deep Obsidian ─────────────────────────────────
  static const darkBg = Color(0xFF0D0E10);
  static const darkBgSidebar = Color(0xFF141619);
  static const darkBgPanel = Color(0xFF141619);
  static const darkBgCard = Color(0xFF1A1D21);
  static const darkBgInput = Color(0xFF1A1D21);
  static const darkBgMsgAi = Color(0xFF0D0E10);
  static const darkBgMsgUser = Color(0xFF202329);
  static const darkBgHover = Color(0xFF22262C);
  static const darkBorder = Color(0xFF272A30);
  static const darkBorderFaint = Color(0xFF1D2025);
  static const darkText = Color(0xFFF2F1EE);
  static const darkTextM = Color(0xFFA1A1AA); // ~7.6:1 on #0D0E10
  static const darkTextD = Color(0xFF8E8E96); // ~5.9:1 on #0D0E10, ~5.1:1 on #1A1D21

  // ── Light Theme — Warm Alabaster ───────────────────────────────
  static const lightBg = Color(0xFFFAF9F7);
  static const lightBgSidebar = Color(0xFFF1F0EC);
  static const lightBgPanel = Color(0xFFF1F0EC);
  static const lightBgCard = Color(0xFFFFFFFF);
  static const lightBgInput = Color(0xFFFFFFFF);
  static const lightBgMsgAi = Color(0xFFFAF9F7);
  static const lightBgMsgUser = Color(0xFFF1F0EC);
  static const lightBgHover = Color(0xFFE9E7E1);
  static const lightBorder = Color(0xFFE5E3DD);
  static const lightBorderFaint = Color(0xFFECEAE4);
  static const lightText = Color(0xFF141413);
  static const lightTextM = Color(0xFF575652); // ~7.0:1 on #FAF9F7
  static const lightTextD = Color(0xFF68665F); // ~5.5:1 on #FAF9F7, ~5.0:1 on #F1F0EC

  // ── Label colours ──────────────────────────────────────────────
  static const uncensored = Color(0xFFEF4444);
  static const standard = Color(0xFF52525B);
  static const custom = Color(0xFF22C55E);

  // ── Subtle monochrome gradient (kept for compatibility) ────────
  static const accentGradient = LinearGradient(
    colors: [Color(0xFF141413), Color(0xFF3A3A36)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}
