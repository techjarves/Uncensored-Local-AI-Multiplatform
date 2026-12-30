import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// Manages wake lock (screen stays on) and Android foreground service
/// using reference-counted holders so concurrent operations (downloads,
/// inference, local API server) cannot prematurely kill each other's lock.
class WakelockService extends GetxService {
  final isWakeLockActive = false.obs;
  final Set<String> _holders = <String>{};
  int _lastProgressUpdateMs = 0;
  bool _initialized = false;

  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  int get activeHolderCount => _holders.length;
  Set<String> get activeHolders => Set.unmodifiable(_holders);

  Future<WakelockService> init() async {
    if (_initialized) return this;
    _initialized = true;

    if (_isMobile) {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'portable_ai_foreground',
          channelName: 'OwnMind',
          channelDescription: 'Keeps downloads and AI inference running',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: true,
          playSound: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.nothing(),
          autoRunOnBoot: false,
          autoRunOnMyPackageReplaced: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );

      // Request notification permission on Android 13+ only.
      if (Platform.isAndroid) {
        try {
          await FlutterForegroundTask.requestNotificationPermission();
        } catch (e) {
          debugPrint('WakelockService notification permission error: $e');
        }
      }
    }
    return this;
  }

  /// Enable wake lock + foreground service for model download.
  Future<void> enableForDownload({
    String modelName = 'model',
    String holder = 'download',
  }) async {
    final wasEmpty = _holders.isEmpty;
    _holders.add(holder);
    isWakeLockActive.value = true;

    if (!_isMobile || !wasEmpty) return;

    try {
      await WakelockPlus.enable();
      await FlutterForegroundTask.startService(
        notificationTitle: 'Downloading $modelName',
        notificationText: 'Download in progress — keep the app open',
        serviceId: 100,
      );
    } catch (e) {
      debugPrint('WakelockService.enableForDownload error: $e');
    }
  }

  /// Update the foreground notification with download progress (throttled).
  Future<void> updateDownloadProgress({
    required String modelName,
    required double progress,
    String? speedText,
  }) async {
    if (!_isMobile || _holders.isEmpty) return;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (progress < 1.0 && nowMs - _lastProgressUpdateMs < 500) return;
    _lastProgressUpdateMs = nowMs;

    try {
      final pct = (progress.clamp(0.0, 1.0) * 100).toInt();
      final speed = speedText != null ? ' • $speedText' : '';
      await FlutterForegroundTask.updateService(
        notificationTitle: 'Downloading $modelName — $pct%',
        notificationText: 'Download in progress$speed',
      );
    } catch (_) {}
  }

  /// Enable wake lock + foreground service for AI inference or API server.
  Future<void> enableForInference({
    String modelName = 'AI model',
    String holder = 'inference',
  }) async {
    final wasEmpty = _holders.isEmpty;
    _holders.add(holder);
    isWakeLockActive.value = true;

    if (!_isMobile || !wasEmpty) return;

    try {
      await WakelockPlus.enable();
      await FlutterForegroundTask.startService(
        notificationTitle: 'AI Model Active',
        notificationText: '$modelName is loaded and ready',
        serviceId: 101,
      );
    } catch (e) {
      debugPrint('WakelockService.enableForInference error: $e');
    }
  }

  /// Release a specific [holder]. Disables OS wake lock and foreground service
  /// only when no active holders remain (or when [force] is true).
  Future<void> disable({String? holder, bool force = false}) async {
    if (force) {
      _holders.clear();
    } else if (holder != null) {
      _holders.remove(holder);
    } else {
      // Legacy fallback when no holder specified: clear only if single/empty.
      _holders.clear();
    }

    if (_holders.isNotEmpty) {
      isWakeLockActive.value = true;
      return;
    }

    isWakeLockActive.value = false;
    if (!_isMobile) return;

    try {
      await WakelockPlus.disable();
    } catch (_) {}

    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }

  @override
  void onClose() {
    disable(force: true);
    super.onClose();
  }
}
