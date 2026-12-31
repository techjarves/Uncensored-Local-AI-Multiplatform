import 'ai_model_info.dart';

/// Lifecycle phases for a model download.
enum DownloadPhase {
  connecting,
  resuming,
  downloading,
  verifying,
  completed,
  failed,
  cancelled,
}

/// Tracks real-time download state for a single model.
class DownloadState {
  final String filename;
  final String? displayName;
  final String? repoId;
  final String? quant;
  final AiModelInfo? modelInfo;
  double totalBytes;
  double receivedBytes;
  double speedBytesPerSec;
  DateTime startedAt;
  DateTime? finishedAt;
  bool isActive;
  bool isCancelled;
  DownloadPhase phase;
  String? errorMessage;

  DownloadState({
    required this.filename,
    this.displayName,
    this.repoId,
    this.quant,
    this.modelInfo,
    required this.totalBytes,
    this.receivedBytes = 0,
    this.speedBytesPerSec = 0,
    DateTime? startedAt,
    this.finishedAt,
    this.isActive = true,
    this.isCancelled = false,
    this.phase = DownloadPhase.downloading,
    this.errorMessage,
  }) : startedAt = startedAt ?? DateTime.now();

  String get title =>
      (displayName != null && displayName!.trim().isNotEmpty)
          ? displayName!
          : filename.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');

  bool get isVerifying => phase == DownloadPhase.verifying;
  bool get isConnecting => phase == DownloadPhase.connecting;
  bool get isResuming => phase == DownloadPhase.resuming;
  bool get isCompleted => phase == DownloadPhase.completed;
  bool get isFailed => phase == DownloadPhase.failed;
  bool get isPausedOrCancelled => phase == DownloadPhase.cancelled;

  double get progress =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
  double get percent => progress * 100;

  double get _remainingBytes =>
      totalBytes > receivedBytes ? totalBytes - receivedBytes : 0.0;

  String get downloadedStr => formatBytes(receivedBytes);
  String get totalStr => formatBytes(totalBytes);
  String get remainingStr => formatBytes(_remainingBytes);
  String get speedStr => '${formatBytes(speedBytesPerSec)}/s';

  Duration get eta {
    if (speedBytesPerSec <= 0 || totalBytes <= 0) return Duration.zero;
    final remaining = _remainingBytes;
    if (remaining <= 0) return Duration.zero;
    return Duration(seconds: (remaining / speedBytesPerSec).ceil());
  }

  String get etaStr {
    final d = eta;
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m ${d.inSeconds % 60}s';
    return '${d.inSeconds}s';
  }

  static String formatBytes(double bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '${bytes.toStringAsFixed(0)} B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

/// Snapshot of an incomplete `.gguf.part` file left on disk (e.g., paused or
/// interrupted download) that can be resumed or discarded.
class PartialDownloadInfo {
  final String filename;
  final int bytesDownloaded;
  final double totalBytes;
  final DateTime lastModified;
  final AiModelInfo? modelInfo;

  const PartialDownloadInfo({
    required this.filename,
    required this.bytesDownloaded,
    required this.totalBytes,
    required this.lastModified,
    this.modelInfo,
  });

  String get title =>
      modelInfo?.name ??
      filename.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');

  double get progress =>
      totalBytes > 0 ? (bytesDownloaded / totalBytes).clamp(0.0, 1.0) : 0.0;
  double get percent => progress * 100;
  bool get canResume => modelInfo != null && modelInfo!.url.isNotEmpty;

  String get downloadedStr => DownloadState.formatBytes(bytesDownloaded.toDouble());
  String get totalStr =>
      totalBytes > 0 ? DownloadState.formatBytes(totalBytes) : 'Unknown';
}
