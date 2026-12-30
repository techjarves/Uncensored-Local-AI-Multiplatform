import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import 'bindings/app_bindings.dart';
import 'controllers/theme_controller.dart';
import 'models/chat_model.dart';
import 'models/message_model.dart';
import 'routes/app_routes.dart';
import 'services/log_service.dart';
import 'theme/app_theme.dart';

Future<Box<T>> _openBoxSafely<T>(String name) async {
  try {
    return await Hive.openBox<T>(name);
  } catch (e) {
    debugPrint('Hive box "$name" corrupted or failed to open ($e); recreating.');
    try {
      await Hive.deleteBoxFromDisk(name);
    } catch (_) {}
    return Hive.openBox<T>(name);
  }
}

void _recordGlobalError(Object error, StackTrace stack, String source) {
  debugPrint('$source: $error\n$stack');
  try {
    if (Get.isRegistered<LogService>()) {
      Get.find<LogService>().error('$source: $error', source: source);
    }
  } catch (_) {}
}

Future<void> main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      _recordGlobalError(
        details.exception,
        details.stack ?? StackTrace.empty,
        'FlutterError',
      );
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      _recordGlobalError(error, stack, 'PlatformError');
      return true;
    };

    final appDir = await getApplicationDocumentsDirectory();
    await Hive.initFlutter(appDir.path);

    Hive.registerAdapter(ChatModelAdapter());
    Hive.registerAdapter(MessageModelAdapter());
    Hive.registerAdapter(MessageRoleAdapter());

    await _openBoxSafely<ChatModel>('chats');
    await _openBoxSafely<dynamic>('settings');
    await _openBoxSafely<dynamic>('models_meta');

    // Registered once here (removed duplicate Get.put in AppBindings).
    final themeController = Get.put(ThemeController());

    runApp(PortableAIApp(themeController: themeController));
  }, (error, stack) {
    _recordGlobalError(error, stack, 'UnhandledError');
  });
}

class PortableAIApp extends StatelessWidget {
  final ThemeController themeController;

  const PortableAIApp({super.key, required this.themeController});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: 'OwnMind',
      debugShowCheckedModeBanner: false,
      themeMode: themeController.themeMode,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      initialBinding: AppBindings(),
      initialRoute: AppRoutes.splash,
      getPages: AppRoutes.pages,
    );
  }
}
