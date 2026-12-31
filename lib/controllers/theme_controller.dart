import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../services/chat_storage_service.dart';
import '../services/log_service.dart';
import '../theme/app_colors.dart';
import '../widgets/ownmind_face.dart';

class ThemeController extends GetxController {
  static const String _key = 'isDarkMode';
  static const String _thinkingStyleKey = 'thinking_style';
  static const String _facePackKey = 'face_pack';
  static const String _indicatorModeKey = 'indicator_mode';

  Box get _box => Hive.box('settings');

  final RxBool _isDarkMode = false.obs;
  final Rx<OwnMindIndicatorMode> indicatorMode =
      OwnMindIndicatorMode.face.obs;
  final Rx<OwnMindThinkingStyle> thinkingStyle =
      OwnMindThinkingStyle.matrixSweep.obs;
  final Rx<OwnMindFacePack> facePack = OwnMindFacePack.capsule.obs;

  bool get isDarkMode => _isDarkMode.value;

  ThemeMode get themeMode =>
      _isDarkMode.value ? ThemeMode.dark : ThemeMode.light;

  // ── WCAG AA contrast-safe tokens ──────────────────────────────
  static const Color darkMutedText = AppColors.darkTextM; // ~7.6:1 on #0D0E10
  static const Color lightMutedText = AppColors.lightTextM; // ~7.0:1 on #FAF9F7

  static const Color accentButtonFill = AppColors.accentButtonFill;
  static const Color greenButtonFill = AppColors.greenButtonFill;
  static const Color redButtonFill = AppColors.redButtonFill;
  static const Color onOrange = AppColors.onOrange;

  static Color mutedText(BuildContext context) =>
      context.isDark ? darkMutedText : lightMutedText;

  static Color orangeText(BuildContext context) =>
      context.isDark ? AppColors.orange : AppColors.lightOrangeText;

  static Color greenText(BuildContext context) =>
      context.isDark ? AppColors.green : AppColors.lightGreenText;

  static Color redText(BuildContext context) =>
      context.isDark ? AppColors.darkRedText : AppColors.lightRedText;

  static Color accentText(BuildContext context) =>
      context.isDark ? AppColors.darkAccentText : AppColors.lightAccentText;

  static Color standardText(BuildContext context) =>
      context.isDark ? AppColors.darkStandardText : AppColors.lightStandardText;

  static Color uncensoredText(BuildContext context) =>
      context.isDark ? AppColors.darkRedText : AppColors.lightRedText;

  static OwnMindIndicatorMode _parseIndicatorMode(String? raw) {
    return switch (raw) {
      'orb' => OwnMindIndicatorMode.orb,
      _ => OwnMindIndicatorMode.face,
    };
  }

  static OwnMindThinkingStyle _parseThinkingStyle(String? raw) {
    return switch (raw) {
      'latitudeOrb' => OwnMindThinkingStyle.latitudeOrb,
      'sineBars' => OwnMindThinkingStyle.sineBars,
      'orbitPulse' => OwnMindThinkingStyle.orbitPulse,
      _ => OwnMindThinkingStyle.matrixSweep,
    };
  }

  static OwnMindFacePack _parseFacePack(String? raw) {
    return switch (raw) {
      'minimal' => OwnMindFacePack.minimal,
      'mixed' => OwnMindFacePack.mixed,
      _ => OwnMindFacePack.capsule,
    };
  }

  ChatStorageService? _tryGetStorage() {
    try {
      if (Get.isRegistered<ChatStorageService>()) {
        return Get.find<ChatStorageService>();
      }
    } catch (_) {}
    return null;
  }

  @override
  void onInit() {
    super.onInit();
    if (Hive.isBoxOpen('settings')) {
      try {
        final raw = _box.get(_key);
        // Default to light warm alabaster matching the editorial design.
        _isDarkMode.value = raw is bool ? raw : false;
      } catch (e) {
        _logError('Failed to read theme preference: $e');
        _isDarkMode.value = false;
      }

      try {
        final storage = _tryGetStorage();
        final rawMode = storage?.indicatorMode ??
            (_box.get(_indicatorModeKey) is String
                ? _box.get(_indicatorModeKey) as String
                : null);
        indicatorMode.value = _parseIndicatorMode(rawMode);

        final rawStyle = storage?.thinkingStyle ??
            (_box.get(_thinkingStyleKey) is String
                ? _box.get(_thinkingStyleKey) as String
                : null);
        thinkingStyle.value = _parseThinkingStyle(rawStyle);

        final rawPack = storage?.facePack ??
            (_box.get(_facePackKey) is String
                ? _box.get(_facePackKey) as String
                : null);
        facePack.value = _parseFacePack(rawPack);
      } catch (e) {
        _logError('Failed to read visual preferences: $e');
      }
    }
  }

  void toggleTheme() => setDarkMode(!_isDarkMode.value);

  void setDarkMode(bool dark) {
    _isDarkMode.value = dark;
    if (Hive.isBoxOpen('settings')) {
      try {
        _box.put(_key, dark);
      } catch (e) {
        _logError('Failed to save theme preference: $e');
      }
    }
    Get.changeThemeMode(themeMode);
  }

  void setIndicatorMode(OwnMindIndicatorMode mode) {
    indicatorMode.value = mode;
    final storage = _tryGetStorage();
    if (storage != null) {
      storage.indicatorMode = mode.name;
      return;
    }
    if (Hive.isBoxOpen('settings')) {
      try {
        _box.put(_indicatorModeKey, mode.name);
      } catch (e) {
        _logError('Failed to save indicator mode: $e');
      }
    }
  }

  void setThinkingStyle(OwnMindThinkingStyle style) {
    thinkingStyle.value = style;
    final storage = _tryGetStorage();
    if (storage != null) {
      storage.thinkingStyle = style.name;
      return;
    }
    if (Hive.isBoxOpen('settings')) {
      try {
        _box.put(_thinkingStyleKey, style.name);
      } catch (e) {
        _logError('Failed to save thinking style: $e');
      }
    }
  }

  void setFacePack(OwnMindFacePack pack) {
    facePack.value = pack;
    final storage = _tryGetStorage();
    if (storage != null) {
      storage.facePack = pack.name;
      return;
    }
    if (Hive.isBoxOpen('settings')) {
      try {
        _box.put(_facePackKey, pack.name);
      } catch (e) {
        _logError('Failed to save face pack: $e');
      }
    }
  }

  void _logError(String msg) {
    try {
      Get.find<LogService>().error(msg, source: 'Theme');
    } catch (_) {}
  }
}
