import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';

class ThemeController extends GetxController {
  static const String _key = 'isDarkMode';

  Box get _box => Hive.box('settings');

  final RxBool _isDarkMode = true.obs;

  bool get isDarkMode => _isDarkMode.value;

  ThemeMode get themeMode =>
      _isDarkMode.value ? ThemeMode.dark : ThemeMode.light;

  @override
  void onInit() {
    super.onInit();
    if (Hive.isBoxOpen('settings')) {
      _isDarkMode.value = _box.get(_key, defaultValue: true) as bool;
    }
  }

  void toggleTheme() {
    _isDarkMode.value = !_isDarkMode.value;
    if (Hive.isBoxOpen('settings')) {
      _box.put(_key, _isDarkMode.value);
    }
    Get.changeThemeMode(themeMode);
  }
}
