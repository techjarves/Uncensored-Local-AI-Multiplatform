import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

class _WakelockHolderEntry {
  final String kind; // 'download' | 'inference'
  final String modelName;
  final bool isLoading;

  const _WakelockHolderEntry({
    required this.kind,
    required this.modelName,
    this.isLoading = false,
  });

  String get notificationTitle {
    if (kind == 'download') return 'Downloading $modelName';
    return isLoading ? 'Loading AI Model' : 'AI Model Active';
  }

  String get notificationText {
    if (kind == 'download') {
      return 'Download in progress — keep the app open';
    }
    return isLoading
        ? 'Loading $modelName...'
        : '$modelName is loaded and ready';
  }

  int get serviceId => kind == 'download' ? 100 : 101;
}

/// Manages wake lock (screen stays on) and Android foreground service
/// using reference-counted holders and a serialized transition queue so
/// concurrent operations (downloads, model loading, inference, local API
/// server) cannot race or leave the notification/lock stuck active.
class WakelockService extends GetxService {
  final isWakeLockActive = false.obs;
  final Map<String, _WakelockHolderEntry> _holders = <String, _WakelockHolderEntry>{};
  int _lastProgressUpdateMs = 0;
  bool _initialized = false;
  bool _serviceRunning = false;
  Future<void> _opChain = Future<void>.value();

  bool get _isMobile => !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  int get activeHolderCount => _holders.length;
  Set<String> get activeHolders => Set.unmodifiable(_holders.keys);

  /// Serializes all wake-lock and foreground-service state transitions.
  Future<void> _enqueue(Future<void> Function() action) {
    final next = _opChain.then((_) => action());
    _opChain = next.catchError((Object e) {
      debugPrint('WakelockService queue error: $e');
    });
    return next;
  }

  Future<WakelockService> init() async {
    if (_initialized) return this;
    _initialized = true;

    if (_isMobile) {
      try {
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
      } catch (e) {
        debugPrint('WakelockService.init error: $e');
      }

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

  _WakelockHolderEntry? _primaryHolder() {
    if (_holders.isEmpty) return null;
    // Prefer displaying active download progress if one is running; otherwise
    // show the most recently added inference/loading holder.
    for (final entry in _holders.values) {
      if (entry.kind == 'download') return entry;
    }
    return _holders.values.last;
  }

  Future<void> _syncNotificationLocked() async {
    if (!_isMobile) return;
    final primary = _primaryHolder();
    if (primary == null) return;

    if (!_serviceRunning) {
      try {
        await WakelockPlus.enable();
      } catch (e) {
        debugPrint('WakelockService WakelockPlus.enable error: $e');
      }
      try {
        await FlutterForegroundTask.startService(
          notificationTitle: primary.notificationTitle,
          notificationText: primary.notificationText,
          serviceId: primary.serviceId,
        );
        _serviceRunning = true;
      } catch (e) {
        debugPrint('WakelockService.startService error: $e');
      }
    } else {
      try {
        await FlutterForegroundTask.updateService(
          notificationTitle: primary.notificationTitle,
          notificationText: primary.notificationText,
        );
      } catch (e) {
        debugPrint('WakelockService.updateService error: $e');
      }
    }
  }

  /// Enable wake lock + foreground service for model download.
  Future<void> enableForDownload({
    String modelName = 'model',
    String holder = 'download',
  }) {
    return _enqueue(() async {
      _holders[holder] = _WakelockHolderEntry(
        kind: 'download',
        modelName: modelName,
      );
      isWakeLockActive.value = true;
      await _syncNotificationLocked();
    });
  }

  /// Update the foreground notification with download progress (throttled).
  Future<void> updateDownloadProgress({
    required String modelName,
    required double progress,
    String? speedText,
  }) {
    if (!_isMobile) return Future<void>.value();

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (progress < 1.0 && nowMs - _lastProgressUpdateMs < 500) {
      return Future<void>.value();
    }
    _lastProgressUpdateMs = nowMs;

    return _enqueue(() async {
      if (_holders.isEmpty || !_serviceRunning) return;
      final hasDownload = _holders.values.any((e) => e.kind == 'download');
      if (!hasDownload) return;

      try {
        final pct = (progress.clamp(0.0, 1.0) * 100).toInt();
        final speed = speedText != null ? ' • $speedText' : '';
        await FlutterForegroundTask.updateService(
          notificationTitle: 'Downloading $modelName — $pct%',
          notificationText: 'Download in progress$speed',
        );
      } catch (e) {
        debugPrint('WakelockService.updateDownloadProgress error: $e');
      }
    });
  }

  /// Enable wake lock + foreground service for AI model loading, inference, or
  /// the local API server. Set [isLoading] to `true` while weights are still
  /// loading, then call again with `isLoading: false` once ready.
  Future<void> enableForInference({
    String modelName = 'AI model',
    String holder = 'inference',
    bool isLoading = false,
  }) {
    return _enqueue(() async {
      _holders[holder] = _WakelockHolderEntry(
        kind: 'inference',
        modelName: modelName,
        isLoading: isLoading,
      );
      isWakeLockActive.value = true;
      await _syncNotificationLocked();
    });
  }

  /// Release a specific [holder]. Disables OS wake lock and foreground service
  /// only when no active holders remain (or when [force] is true).
  ///
  /// Passing `holder: null` without `force: true` is a safe no-op so callers
  /// cannot accidentally wipe unrelated active holders.
  Future<void> disable({String? holder, bool force = false}) {
    return _enqueue(() async {
      if (force) {
        _holders.clear();
      } else if (holder != null) {
        _holders.remove(holder);
      } else {
        debugPrint('WakelockService.disable ignored null holder (force=false)');
        return;
      }

      if (_holders.isNotEmpty) {
        isWakeLockActive.value = true;
        await _syncNotificationLocked();
        return;
      }

      isWakeLockActive.value = false;
      if (!_isMobile) return;

      try {
        await WakelockPlus.disable();
      } catch (e) {
        debugPrint('WakelockService WakelockPlus.disable error: $e');
      }

      try {
        await FlutterForegroundTask.stopService();
      } catch (e) {
        debugPrint('WakelockService.stopService error: $e');
      } finally {
        _serviceRunning = false;
      }
    });
  }

  /// Resets in-memory holder state after an Android 15/16 foreground service
  /// timeout stops the service externally, preventing stuck lock flags.
  Future<void> handleServiceTimeout() {
    return _enqueue(() async {
      _holders.clear();
      isWakeLockActive.value = false;
      _serviceRunning = false;
      if (!_isMobile) return;

      try {
        await WakelockPlus.disable();
      } catch (e) {
        debugPrint('WakelockService.handleServiceTimeout disable error: $e');
      }
    });
  }

  @override
  void onClose() {
    unawaited(disable(force: true));
    super.onClose();
  }
}
