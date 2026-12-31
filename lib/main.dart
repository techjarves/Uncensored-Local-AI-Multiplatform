import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'bindings/app_bindings.dart';
import 'controllers/theme_controller.dart';
import 'models/chat_model.dart';
import 'models/message_model.dart';
import 'routes/app_routes.dart';
import 'services/log_service.dart';
import 'theme/app_theme.dart';

bool _isHiveCorruptionError(Object error) {
  if (error is FormatException || error is RangeError) {
    return true;
  }
  if (error is FileSystemException) {
    return false;
  }
  if (error is HiveError) {
    final msg = error.message.toLowerCase();
    if (msg.contains('lock') ||
        msg.contains('in use') ||
        msg.contains('already open') ||
        msg.contains('no space') ||
        msg.contains('permission')) {
      return false;
    }
    return msg.contains('corrupt') ||
        msg.contains('unexpected end') ||
        msg.contains('unknown typeid') ||
        msg.contains('cannot read') ||
        msg.contains('checksum') ||
        msg.contains('invalid') ||
        msg.contains('frame');
  }
  return false;
}

Future<void> _backupBoxFiles(String basePath, String name) async {
  final ts = DateTime.now().millisecondsSinceEpoch;
  for (final ext in const ['.hive', '.hivec']) {
    final file = File(p.join(basePath, '$name$ext'));
    if (await file.exists()) {
      final backupPath = '${file.path}.bak.$ts';
      await file.rename(backupPath);
    }
  }
}

void _recordGlobalWarning(String message, String source) {
  debugPrint('$source [WARN]: $message');
  try {
    if (Get.isRegistered<LogService>()) {
      Get.find<LogService>().warn(message, source: source);
    }
  } catch (_) {}
}

Future<Box<T>> _openBoxSafely<T>(String name, {required String basePath}) async {
  try {
    return await Hive.openBox<T>(name);
  } catch (e) {
    if (!_isHiveCorruptionError(e)) {
      _recordGlobalWarning(
        'Hive box "$name" failed to open due to non-corruption error ($e); preserving data.',
        'Hive',
      );
      rethrow;
    }
    _recordGlobalWarning(
      'Hive box "$name" appears corrupted ($e); backing up to .bak and recreating.',
      'Hive',
    );
    await _backupBoxFiles(basePath, name);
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

    await _openBoxSafely<ChatModel>('chats', basePath: appDir.path);
    await _openBoxSafely<dynamic>('settings', basePath: appDir.path);
    await _openBoxSafely<dynamic>('models_meta', basePath: appDir.path);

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
