import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../services/log_service.dart';
import '../theme/app_colors.dart';

class ThemeController extends GetxController {
  static const String _key = 'isDarkMode';

  Box get _box => Hive.box('settings');

  final RxBool _isDarkMode = true.obs;

  bool get isDarkMode => _isDarkMode.value;

  ThemeMode get themeMode =>
      _isDarkMode.value ? ThemeMode.dark : ThemeMode.light;

  // ── WCAG AA contrast-safe tokens ──────────────────────────────
  // Dark bgPanel is #161B22 / darkBgInput is #1C2128; light bgPanel is #F7F7F8.
  static const Color darkMutedText = Color(0xFF8B949E); // ~5.6:1 on #161B22
  static const Color lightMutedText = Color(0xFF475569); // ~7.2:1 on #F7F7F8

  static const Color accentButtonFill = Color(0xFF4F46E5); // ~6.3:1 with white
  static const Color greenButtonFill = Color(0xFF15803D); // ~5.1:1 with white
  static const Color redButtonFill = Color(0xFFDC2626); // ~4.8:1 with white
  static const Color onOrange = Color(0xFF1A1A1A); // ~9.2:1 on #E3B341

  static Color mutedText(BuildContext context) =>
      context.isDark ? darkMutedText : lightMutedText;

  static Color orangeText(BuildContext context) =>
      context.isDark ? AppColors.orange : const Color(0xFF92400E);

  static Color greenText(BuildContext context) =>
      context.isDark ? AppColors.green : const Color(0xFF166534);

  static Color redText(BuildContext context) =>
      context.isDark ? const Color(0xFFF87171) : const Color(0xFFB91C1C);

  static Color accentText(BuildContext context) =>
      context.isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA);

  static Color standardText(BuildContext context) =>
      context.isDark ? const Color(0xFF22D3EE) : const Color(0xFF0E7490);

  static Color uncensoredText(BuildContext context) =>
      context.isDark ? const Color(0xFFF87171) : const Color(0xFFB91C1C);

  @override
  void onInit() {
    super.onInit();
    if (Hive.isBoxOpen('settings')) {
      try {
        final raw = _box.get(_key);
        _isDarkMode.value = raw is bool ? raw : true;
      } catch (e) {
        _logError('Failed to read theme preference: $e');
        _isDarkMode.value = true;
      }
    }
  }

  void toggleTheme() {
    _isDarkMode.value = !_isDarkMode.value;
    if (Hive.isBoxOpen('settings')) {
      try {
        _box.put(_key, _isDarkMode.value);
      } catch (e) {
        _logError('Failed to save theme preference: $e');
      }
    }
    Get.changeThemeMode(themeMode);
  }

  void _logError(String msg) {
    try {
      Get.find<LogService>().error(msg, source: 'Theme');
    } catch (_) {}
  }
}
