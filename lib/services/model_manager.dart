import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/ai_model_info.dart';
import '../models/download_state.dart';
import 'inference/gguf_inspector.dart';
import 'log_service.dart';
import 'wakelock_service.dart';

/// Manages model catalog, verified downloads, atomic local imports, and
/// path-safe file operations.
class ModelManager extends GetxService {
  static const Duration _downloadTimeout = Duration(seconds: 30);
  static const int _maxRedirects = 10;
  static const int _minGgufHeaderBytes = 24;

  final catalog = <AiModelInfo>[].obs;
  final downloadedModels = <String>[].obs;

  // ── Download tracking ──────────────────────────────────────
  final activeDownloads = <String, DownloadState>{}.obs;
  final downloadHistory = <DownloadState>[].obs;
  final partialDownloads = <PartialDownloadInfo>[].obs;
  final tick = 0.obs;
  static const int _maxDownloadHistory = 25;

  final Map<String, http.Client> _httpClients = {};
  final Map<String, Future<void>> _inFlightDownloads = {};
  final Map<String, int> _completedAt = {};
  final Map<String, int> _deletedAt = {};
  int _mutationSeq = 0;

  final http.Client Function() _httpClientFactory;
  late String _modelsDir;

  ModelManager({
    http.Client Function()? httpClientFactory,
    String? modelsDirOverride,
  }) : _httpClientFactory = httpClientFactory ?? http.Client.new {
    if (modelsDirOverride != null) {
      _modelsDir = modelsDirOverride;
    }
  }

  Future<ModelManager> init() async {
    _modelsDir = await _getModelsDir();
    await _loadCatalog();
    await scanDownloaded();
    await scanPartialDownloads();
    return this;
  }

  int get activeDownloadCount =>
      activeDownloads.values.where((s) => s.isActive).length;

  double get totalActiveBytesPerSec => activeDownloads.values
      .where((s) => s.isActive)
      .fold(0.0, (sum, s) => sum + s.speedBytesPerSec);

  double get totalActiveReceivedBytes => activeDownloads.values
      .where((s) => s.isActive)
      .fold(0.0, (sum, s) => sum + s.receivedBytes);

  double get totalActiveExpectedBytes => activeDownloads.values
      .where((s) => s.isActive && s.totalBytes > 0)
      .fold(0.0, (sum, s) => sum + s.totalBytes);

  void _logWarn(String message) {
    try {
      if (Get.isRegistered<LogService>()) {
        Get.find<LogService>().warn(
          LogService.redactPaths(message),
          source: 'ModelManager',
        );
      }
    } catch (_) {}
  }

  void _logError(String message) {
    try {
      if (Get.isRegistered<LogService>()) {
        Get.find<LogService>().error(
          LogService.redactPaths(message),
          source: 'ModelManager',
        );
      }
    } catch (_) {}
  }

  void _markCompleted(String safeName) {
    _completedAt[safeName] = ++_mutationSeq;
    _deletedAt.remove(safeName);
    if (!downloadedModels.contains(safeName)) {
      downloadedModels.add(safeName);
    }
  }

  void _markDeleted(String safeName) {
    _deletedAt[safeName] = ++_mutationSeq;
    _completedAt.remove(safeName);
    downloadedModels.remove(safeName);
  }

  /// Resolve models directory.
  Future<String> _getModelsDir() async {
    if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      try {
        final execDir = Platform.resolvedExecutable;
        final usbShared = p.join(p.dirname(p.dirname(execDir)), 'Shared', 'models');
        if (await Directory(usbShared).exists()) {
          return usbShared;
        }
      } catch (e) {
        _logWarn('USB shared models probe failed: $e');
      }
    }

    final appDir = await getApplicationDocumentsDirectory();
    final modelsDir = p.join(appDir.path, 'PortableAI', 'models');
    await Directory(modelsDir).create(recursive: true);
    return modelsDir;
  }

  String get modelsDir => _modelsDir;

  /// Sanitizes a model filename and guarantees the resulting path stays within
  /// [_modelsDir] (prevents path traversal attacks).
  String sanitizeFilename(String raw) {
    if (raw.contains('\x00')) {
      throw FormatException('Invalid model filename (null byte): $raw');
    }
    final String decoded;
    try {
      decoded = Uri.decodeComponent(raw);
    } on ArgumentError {
      throw FormatException('Invalid percent-encoding in model filename: $raw');
    } on FormatException {
      throw FormatException('Invalid percent-encoding in model filename: $raw');
    }
    if (decoded.contains('\x00')) {
      throw FormatException('Invalid model filename (null byte): $raw');
    }
    final base = p.basename(decoded.replaceAll('\\', '/')).trim();
    if (base.isEmpty ||
        base == '.' ||
        base == '..' ||
        base.contains('..') ||
        base.contains('/') ||
        base.contains('\\') ||
        base.contains('\x00')) {
      throw FormatException('Invalid model filename: $raw');
    }
    if (!base.toLowerCase().endsWith('.gguf')) {
      throw FormatException('Model filename must end with .gguf: $base');
    }
    return base;
  }

  String safeModelPath(String filename) {
    final safe = sanitizeFilename(filename);
    final resolvedDir = p.normalize(p.absolute(_modelsDir));
    final resolvedPath = p.normalize(p.absolute(p.join(resolvedDir, safe)));
    if (!p.isWithin(resolvedDir, resolvedPath)) {
      throw FormatException('Path escapes models directory: $filename');
    }
    return resolvedPath;
  }

  void _notifyUI() {
    tick.value++;
  }

  /// Load the embedded model catalog from assets + persisted custom models.
  Future<void> _loadCatalog() async {
    try {
      final jsonStr = await rootBundle.loadString('assets/models_catalog.json');
      final list = jsonDecode(jsonStr) as List;
      final loaded = <AiModelInfo>[];
      for (final raw in list) {
        try {
          if (raw is Map) {
            loaded.add(AiModelInfo.fromJson(Map<String, dynamic>.from(raw)));
          }
        } catch (e) {
          _logWarn('Skipping invalid catalog entry: $e');
        }
      }
      catalog.value = loaded;
    } catch (e) {
      _logError('Failed to load embedded model catalog: $e');
    }

    try {
      final box = Hive.box('models_meta');
      final rawCustom = box.get('custom_models');
      final customList = rawCustom is List ? rawCustom : const <dynamic>[];
      for (final raw in customList) {
        try {
          if (raw is! Map) continue;
          final model = AiModelInfo.fromJson(Map<String, dynamic>.from(raw));
          if (!catalog.any((m) => m.id == model.id)) {
            catalog.add(model);
          }
        } catch (e) {
          _logWarn('Skipping malformed custom model entry: $e');
        }
      }
    } catch (e) {
      _logError('Failed to load custom models box: $e');
    }
  }

  /// Scan the models directory for downloaded `.gguf` files (case-insensitive)
  /// without clobbering concurrent completions or reviving concurrent deletes.
  Future<void> scanDownloaded() async {
    final startSeq = _mutationSeq;
    final dir = Directory(_modelsDir);
    if (!await dir.exists()) return;

    final files = await dir
        .list()
        .where((f) => f is File && f.path.toLowerCase().endsWith('.gguf'))
        .map((f) => p.basename(f.path))
        .toList();

    final merged = <String>{...files};
    _completedAt.forEach((name, seq) {
      if (seq > startSeq) merged.add(name);
    });
    _deletedAt.forEach((name, seq) {
      if (seq > startSeq) merged.remove(name);
    });
    downloadedModels.assignAll(merged.toList());
  }

  String? _trySanitize(String raw) {
    try {
      return sanitizeFilename(raw);
    } catch (_) {
      return null;
    }
  }

  String getModelPath(AiModelInfo model) => safeModelPath(model.filename);
  String getModelPathByFilename(String filename) => safeModelPath(filename);
  bool isModelDownloaded(AiModelInfo model) {
    final safe = _trySanitize(model.filename);
    return safe != null && downloadedModels.contains(safe);
  }

  bool isDownloading(String filename) {
    final safe = _trySanitize(filename);
    if (safe == null) return false;
    final state = activeDownloads[safe];
    return state != null && state.isActive;
  }

  DownloadState? getDownloadState(String filename) {
    final safe = _trySanitize(filename);
    if (safe == null) return null;
    return activeDownloads[safe];
  }

  Future<http.StreamedResponse> _sendWithSafeRedirects(
    http.Client client,
    Uri initialUri, {
    required Map<String, String> headers,
    required bool allowInsecureHttp,
    required bool Function() isCancelled,
  }) async {
    Uri currentUri = initialUri;
    for (int hop = 0; hop <= _maxRedirects; hop++) {
      if (isCancelled()) {
        throw const _DownloadCancelledException();
      }
      if (!allowInsecureHttp && currentUri.scheme != 'https') {
        throw HttpException(
          'Refusing insecure redirect to ${currentUri.scheme.toUpperCase()}.',
        );
      }
      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..maxRedirects = 0;
      request.headers.addAll(headers);

      final response = await client.send(request).timeout(_downloadTimeout);
      final status = response.statusCode;
      final isRedirect = status == HttpStatus.movedPermanently ||
          status == HttpStatus.found ||
          status == HttpStatus.seeOther ||
          status == HttpStatus.temporaryRedirect ||
          status == HttpStatus.permanentRedirect;
      if (!isRedirect) {
        return response;
      }

      final location = response.headers[HttpHeaders.locationHeader];
      unawaited(response.stream.drain<void>().catchError((_) {}));
      if (location == null || location.trim().isEmpty) {
        throw HttpException('Redirect response (HTTP $status) missing Location header.');
      }
      final nextUri = currentUri.resolve(location.trim());
      if (!allowInsecureHttp && nextUri.scheme != 'https') {
        throw HttpException(
          'Refusing insecure HTTPS to ${nextUri.scheme.toUpperCase()} redirect.',
        );
      }
      currentUri = nextUri;
    }
    throw const HttpException('Too many redirects (exceeded $_maxRedirects hops).');
  }

  Future<void> _atomicReplace(File partFile, String destPath) async {
    try {
      await partFile.rename(destPath);
    } on FileSystemException {
      if (!kIsWeb && Platform.isWindows && await File(destPath).exists()) {
        await File(destPath).delete();
        await partFile.rename(destPath);
        return;
      }
      rethrow;
    }
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  /// Download a model with HTTP status/range/ETag checks, safe HTTPS redirect
  /// handling, timeouts, per-download client isolation, off-isolate SHA-256,
  /// and GGUF magic verification.
  Future<void> downloadModel(
    AiModelInfo model, {
    bool allowInsecureHttp = false,
  }) async {
    final uri = Uri.tryParse(model.url);
    if (uri == null ||
        !(uri.scheme == 'https' || (allowInsecureHttp && uri.scheme == 'http'))) {
      throw const FormatException(
        'Model download URL must use HTTPS.',
      );
    }

    final safeName = sanitizeFilename(model.filename);
    if (isDownloading(safeName)) return;

    // Wait for any dying previous download/sink on the same .part file first.
    final previousOp = _inFlightDownloads[safeName];
    if (previousOp != null) {
      try {
        await previousOp;
      } catch (_) {}
    }

    final completion = Completer<void>();
    _inFlightDownloads[safeName] = completion.future;

    final holder = 'download:$safeName';
    WakelockService? wakelockService;
    try {
      wakelockService = Get.find<WakelockService>();
      unawaited(
        wakelockService.enableForDownload(modelName: model.name, holder: holder),
      );
    } catch (e) {
      _logWarn('WakelockService not available: $e');
    }

    final expectedTotal = (model.sizeBytes != null && model.sizeBytes! > 0)
        ? model.sizeBytes!.toDouble()
        : model.sizeGb * 1024 * 1024 * 1024;
    final state = DownloadState(
      filename: safeName,
      displayName: model.name,
      repoId: model.repoId,
      quant: model.quant,
      modelInfo: model,
      totalBytes: expectedTotal,
      phase: DownloadPhase.connecting,
    );
    activeDownloads[safeName] = state;
    downloadHistory.removeWhere((h) => h.filename == safeName);
    _notifyUI();

    final filePath = safeModelPath(safeName);
    final partFile = File('$filePath.part');
    final etagFile = File('$filePath.part.etag');
    final client = _httpClientFactory();
    _httpClients[safeName] = client;

    IOSink? sink;
    try {
      final headers = <String, String>{};
      int existingBytes = 0;
      bool sentRange = false;
      String? sentEtag;

      if (await partFile.exists()) {
        existingBytes = await partFile.length();
        if (existingBytes > 0) {
          state.phase = DownloadPhase.resuming;
          state.receivedBytes = existingBytes.toDouble();
          _notifyUI();
          headers['Range'] = 'bytes=$existingBytes-';
          sentRange = true;
          if (await etagFile.exists()) {
            final storedEtag = (await etagFile.readAsString()).trim();
            if (storedEtag.isNotEmpty) {
              sentEtag = storedEtag;
              headers['If-Range'] = storedEtag;
            }
          }
        }
      }

      if (state.isCancelled) {
        state.phase = DownloadPhase.cancelled;
        return;
      }

      final response = await _sendWithSafeRedirects(
        client,
        uri,
        headers: headers,
        allowInsecureHttp: allowInsecureHttp,
        isCancelled: () => state.isCancelled,
      );
      final status = response.statusCode;

      if (status == HttpStatus.requestedRangeNotSatisfiable) {
        await _deleteIfExists(partFile);
        await _deleteIfExists(etagFile);
        throw const HttpException(
          'Resume range invalid (HTTP 416). Partial file cleared; please retry download.',
        );
      }

      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        throw HttpException('Download failed with HTTP $status.');
      }

      final responseEtag = response.headers['etag']?.trim();

      // If we requested a Range and server returned 200 OK instead of 206,
      // restart from byte 0 rather than appending and corrupting the GGUF.
      bool appendMode = false;
      if (status == HttpStatus.partialContent && sentRange) {
        if (sentEtag != null &&
            responseEtag != null &&
            responseEtag.isNotEmpty &&
            responseEtag != sentEtag) {
          await _deleteIfExists(partFile);
          await _deleteIfExists(etagFile);
          throw const HttpException(
            'Model file changed on server during resume (ETag mismatch). Please retry download.',
          );
        }
        final contentRange = response.headers['content-range'] ?? '';
        if (contentRange.startsWith('bytes $existingBytes-')) {
          appendMode = true;
        } else {
          existingBytes = 0;
        }
      } else {
        existingBytes = 0;
      }

      if (!appendMode) {
        if (responseEtag != null && responseEtag.isNotEmpty) {
          await etagFile.writeAsString(responseEtag, flush: true);
        } else {
          await _deleteIfExists(etagFile);
        }
      }

      final contentLength = response.contentLength ?? 0;
      if (contentLength <= 0 && model.sizeGb > 0) {
        _logWarn('Server did not provide Content-Length for ${model.name}.');
      }
      final totalBytes = (existingBytes + contentLength).toDouble();
      if (totalBytes > 0) {
        state.totalBytes = totalBytes;
      }
      state.receivedBytes = existingBytes.toDouble();
      state.phase = DownloadPhase.downloading;
      _notifyUI();

      sink = partFile.openWrite(
        mode: appendMode ? FileMode.append : FileMode.write,
      );

      int receivedBytes = existingBytes;
      final stopwatch = Stopwatch()..start();
      int lastSpeedCheck = 0;
      int lastSpeedBytes = existingBytes;

      await for (final chunk in response.stream.timeout(_downloadTimeout)) {
        if (state.isCancelled) break;

        sink.add(chunk);
        receivedBytes += chunk.length;
        state.receivedBytes = receivedBytes.toDouble();

        final elapsedMs = stopwatch.elapsedMilliseconds;
        if (elapsedMs - lastSpeedCheck > 500) {
          final elapsedSec = (elapsedMs - lastSpeedCheck) / 1000.0;
          final bytesDelta = receivedBytes - lastSpeedBytes;
          state.speedBytesPerSec = bytesDelta / elapsedSec;
          lastSpeedCheck = elapsedMs;
          lastSpeedBytes = receivedBytes;
          _notifyUI();

          if (wakelockService != null && state.totalBytes > 0) {
            final progress = (state.receivedBytes / state.totalBytes).clamp(0.0, 1.0);
            final speedMb =
                (state.speedBytesPerSec / (1024 * 1024)).toStringAsFixed(1);
            unawaited(
              wakelockService.updateDownloadProgress(
                modelName: model.name,
                progress: progress,
                speedText: '$speedMb MB/s',
              ),
            );
          }
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (state.isCancelled) {
        state.phase = DownloadPhase.cancelled;
        return;
      }

      // Reject truncated downloads when Content-Length was advertised.
      if (contentLength > 0 && receivedBytes != existingBytes + contentLength) {
        throw HttpException(
          'Incomplete download (got $receivedBytes of ${existingBytes + contentLength} bytes).',
        );
      }

      // Guard against missing Content-Length when no SHA-256 is available.
      final hasSha = model.sha256 != null && model.sha256!.isNotEmpty;
      if (contentLength <= 0 && !hasSha) {
        if (receivedBytes < _minGgufHeaderBytes) {
          await _deleteIfExists(partFile);
          await _deleteIfExists(etagFile);
          throw const FormatException(
            'Downloaded file is too small to be a valid GGUF model.',
          );
        }
        if (model.sizeGb >= 0.05) {
          final minExpectedBytes =
              (model.sizeGb * 1024 * 1024 * 1024 * 0.5).round();
          if (receivedBytes < minExpectedBytes) {
            await _deleteIfExists(partFile);
            await _deleteIfExists(etagFile);
            throw HttpException(
              'Downloaded file is much smaller than expected ($receivedBytes bytes; expected ~${model.sizeGb.toStringAsFixed(2)} GB).',
            );
          }
        }
      }

      // Verify GGUF magic header and optional SHA-256 off the UI isolate.
      state.phase = DownloadPhase.verifying;
      state.speedBytesPerSec = 0;
      _notifyUI();

      final validMagic = await GgufInspector.hasValidMagic(partFile.path);
      if (!validMagic) {
        await _deleteIfExists(partFile);
        await _deleteIfExists(etagFile);
        throw const FormatException(
          'Downloaded file is not a valid GGUF model (bad signature).',
        );
      }

      if (hasSha) {
        final actualHash = await _computeSha256(partFile);
        if (actualHash != model.sha256!.toLowerCase()) {
          await _deleteIfExists(partFile);
          await _deleteIfExists(etagFile);
          throw const FormatException(
            'Model integrity check failed (SHA-256 mismatch). File deleted.',
          );
        }
      }

      if (state.isCancelled) {
        state.phase = DownloadPhase.cancelled;
        return;
      }

      await _atomicReplace(partFile, filePath);
      await _deleteIfExists(etagFile);
      _markCompleted(safeName);
      state.phase = DownloadPhase.completed;
      state.receivedBytes = receivedBytes.toDouble();
      if (state.totalBytes < state.receivedBytes) {
        state.totalBytes = state.receivedBytes;
      }
      _notifyUI();
    } on _DownloadCancelledException {
      state.phase = DownloadPhase.cancelled;
    } catch (e) {
      if (state.isCancelled) {
        state.phase = DownloadPhase.cancelled;
        return;
      }
      state.phase = DownloadPhase.failed;
      state.errorMessage = e.toString();
      _logError('Download failed for ${model.name}: $e');
      rethrow;
    } finally {
      if (sink != null) {
        try {
          await sink.flush();
          await sink.close();
        } catch (_) {}
      }
      state.isActive = false;
      state.finishedAt ??= DateTime.now();
      state.speedBytesPerSec = 0;
      if (identical(_httpClients[safeName], client)) {
        _httpClients.remove(safeName);
      }
      if (identical(activeDownloads[safeName], state)) {
        activeDownloads.remove(safeName);
      }
      if (state.phase == DownloadPhase.completed ||
          state.phase == DownloadPhase.failed ||
          state.phase == DownloadPhase.cancelled) {
        _recordDownloadHistory(state);
      }
      client.close();
      if (identical(_inFlightDownloads[safeName], completion.future)) {
        _inFlightDownloads.remove(safeName);
      }
      if (!completion.isCompleted) {
        completion.complete();
      }
      _notifyUI();
      unawaited(scanPartialDownloads());
      try {
        await wakelockService?.disable(holder: holder);
      } catch (_) {}
    }
  }

  void _recordDownloadHistory(DownloadState state) {
    downloadHistory.removeWhere((h) => h.filename == state.filename);
    downloadHistory.insert(0, state);
    if (downloadHistory.length > _maxDownloadHistory) {
      downloadHistory.removeRange(_maxDownloadHistory, downloadHistory.length);
    }
  }

  /// Scan the models directory for incomplete `.gguf.part` files not currently
  /// downloading so the Downloads page can show resumable/paused items.
  Future<List<PartialDownloadInfo>> scanPartialDownloads() async {
    final result = <PartialDownloadInfo>[];
    try {
      final dir = Directory(_modelsDir);
      if (!await dir.exists()) {
        partialDownloads.clear();
        return result;
      }

      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final base = p.basename(entity.path);
        if (!base.toLowerCase().endsWith('.gguf.part')) continue;
        final modelFilename = base.substring(0, base.length - '.part'.length);
        if (isDownloading(modelFilename)) continue;
        try {
          final stat = await entity.stat();
          if (stat.size <= 0) continue;
          AiModelInfo? match;
          for (final m in catalog) {
            if (_trySanitize(m.filename) == modelFilename) {
              match = m;
              break;
            }
          }
          final expected = match == null
              ? 0.0
              : ((match.sizeBytes != null && match.sizeBytes! > 0)
                  ? match.sizeBytes!.toDouble()
                  : match.sizeGb * 1024 * 1024 * 1024);
          result.add(
            PartialDownloadInfo(
              filename: modelFilename,
              bytesDownloaded: stat.size,
              totalBytes: expected,
              lastModified: stat.modified,
              modelInfo: match,
            ),
          );
        } catch (_) {}
      }

      result.sort((a, b) => b.lastModified.compareTo(a.lastModified));
      partialDownloads.assignAll(result);
    } catch (e) {
      _logWarn('Failed to scan partial downloads: $e');
    }
    return result;
  }

  /// Delete a paused/incomplete `.part` download (and its `.etag` sidecar).
  Future<void> deletePartialDownload(String filename) async {
    final safeName = sanitizeFilename(filename);
    if (isDownloading(safeName)) {
      cancelDownload(safeName);
    }
    final inFlight = _inFlightDownloads[safeName];
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {}
    }
    final filePath = safeModelPath(safeName);
    await _deleteIfExists(File('$filePath.part'));
    await _deleteIfExists(File('$filePath.part.etag'));
    downloadHistory.removeWhere(
      (h) => h.filename == safeName && h.phase == DownloadPhase.cancelled,
    );
    await scanPartialDownloads();
    _notifyUI();
  }

  void clearDownloadHistory() {
    downloadHistory.clear();
    _notifyUI();
  }

  void removeFromDownloadHistory(String filename) {
    final safeName = _trySanitize(filename) ?? filename;
    downloadHistory.removeWhere((h) => h.filename == safeName);
    _notifyUI();
  }

  void cancelAllDownloads() {
    final activeNames = activeDownloads.keys.toList();
    for (final name in activeNames) {
      cancelDownload(name);
    }
  }

  Future<String> _computeSha256(File file) {
    final filePath = file.path;
    return Isolate.run(() async {
      final digest = await sha256.bind(File(filePath).openRead()).first;
      return digest.toString().toLowerCase();
    });
  }

  /// Cancel an active download without disturbing sibling downloads.
  void cancelDownload(String filename) {
    final safeName = _trySanitize(filename) ?? filename;
    final state = activeDownloads[safeName];
    if (state != null) {
      state.isCancelled = true;
      state.isActive = false;
      state.speedBytesPerSec = 0;
      state.finishedAt ??= DateTime.now();
      state.phase = DownloadPhase.cancelled;
      activeDownloads.remove(safeName);
      _recordDownloadHistory(state);
    }
    final client = _httpClients.remove(safeName);
    client?.close();
    _notifyUI();
    unawaited(scanPartialDownloads());
  }

  /// Delete a downloaded model safely (cancels and awaits any active download first).
  Future<void> deleteModel(String filename) async {
    final safeName = sanitizeFilename(filename);
    if (isDownloading(safeName)) {
      cancelDownload(safeName);
    }
    final inFlight = _inFlightDownloads[safeName];
    if (inFlight != null) {
      try {
        await inFlight;
      } catch (_) {}
    }
    final file = File(safeModelPath(safeName));
    await _deleteIfExists(file);
    await _deleteIfExists(File('${file.path}.part'));
    await _deleteIfExists(File('${file.path}.part.etag'));
    downloadHistory.removeWhere((h) => h.filename == safeName);
    _markDeleted(safeName);
    unawaited(scanPartialDownloads());
  }

  /// Move a model file into the models directory atomically (validates GGUF
  /// magic first and uses streamed `.part` copy fallback across partitions).
  /// Returns `true` if moved/present, `false` if cancelled.
  Future<bool> moveModel(
    String sourcePath,
    String filename, {
    Function(double)? onProgress,
    bool Function()? checkCancelled,
  }) async {
    final safeName = sanitizeFilename(filename);
    final destPath = safeModelPath(safeName);
    final sourceFile = File(sourcePath);

    if (!await sourceFile.exists()) {
      throw FileSystemException('Source model file not found.', sourcePath);
    }
    final totalBytes = await sourceFile.length();
    if (totalBytes == 0) {
      throw const FormatException('Source model file is empty (0 bytes).');
    }
    final validMagic = await GgufInspector.hasValidMagic(sourcePath);
    if (!validMagic) {
      throw const FormatException(
        'Selected file is not a valid GGUF model (bad signature).',
      );
    }

    if (sourcePath == destPath) {
      _markCompleted(safeName);
      return true;
    }

    try {
      await sourceFile.rename(destPath);
      _markCompleted(safeName);
      return true;
    } catch (_) {
      final promoted = await importModelFromStream(
        filename: safeName,
        stream: sourceFile.openRead(),
        totalBytes: totalBytes,
        onProgress: onProgress,
        checkCancelled: checkCancelled,
      );
      if (promoted) {
        await _deleteIfExists(sourceFile);
      }
      return promoted;
    }
  }

  /// Atomically import a model from a stream using a `.part` staging file.
  /// Validates GGUF magic before promoting and deletes `.part` on any error or
  /// cancellation. Returns `true` if imported, `false` if cancelled.
  Future<bool> importModelFromStream({
    required String filename,
    required Stream<List<int>> stream,
    required int totalBytes,
    Function(double)? onProgress,
    bool Function()? checkCancelled,
  }) async {
    final safeName = sanitizeFilename(filename);
    final destPath = safeModelPath(safeName);
    final partFile = File('$destPath.part');

    IOSink? sink;
    int copiedBytes = 0;
    bool promoted = false;

    try {
      sink = partFile.openWrite(mode: FileMode.write);
      final mappedStream = stream.map((chunk) {
        if (checkCancelled?.call() == true) {
          throw const _DownloadCancelledException();
        }
        copiedBytes += chunk.length;
        if (totalBytes > 0) {
          onProgress?.call((copiedBytes / totalBytes).clamp(0.0, 1.0));
        }
        return chunk;
      });
      await sink.addStream(mappedStream);
      await sink.flush();
      await sink.close();
      sink = null;

      if (checkCancelled?.call() == true) {
        return false;
      }

      if (copiedBytes == 0) {
        throw const FormatException('Imported model file is empty (0 bytes).');
      }

      final validMagic = await GgufInspector.hasValidMagic(partFile.path);
      if (!validMagic) {
        throw const FormatException(
          'Imported file is not a valid GGUF model (bad signature).',
        );
      }

      await _atomicReplace(partFile, destPath);
      promoted = true;
      _markCompleted(safeName);
      return true;
    } on _DownloadCancelledException {
      return false;
    } finally {
      if (sink != null) {
        try {
          await sink.flush();
          await sink.close();
        } catch (_) {}
      }
      if (!promoted) {
        await _deleteIfExists(partFile);
      }
    }
  }

  /// Atomically import a local model file using a `.part` staging file.
  /// Returns `true` if imported/present, `false` if cancelled.
  Future<bool> importModel(
    String sourcePath, {
    Function(double)? onProgress,
    bool Function()? checkCancelled,
  }) async {
    final safeName = sanitizeFilename(p.basename(sourcePath));
    final destPath = safeModelPath(safeName);
    final sourceFile = File(sourcePath);

    if (!await sourceFile.exists()) {
      throw FileSystemException('Source model file not found.', sourcePath);
    }
    final totalBytes = await sourceFile.length();
    if (totalBytes == 0) {
      throw const FormatException('Selected model file is empty (0 bytes).');
    }

    if (sourcePath != destPath) {
      return importModelFromStream(
        filename: safeName,
        stream: sourceFile.openRead(),
        totalBytes: totalBytes,
        onProgress: onProgress,
        checkCancelled: checkCancelled,
      );
    }

    final validMagic = await GgufInspector.hasValidMagic(destPath);
    if (!validMagic) {
      throw const FormatException(
        'Selected file is not a valid GGUF model (bad signature).',
      );
    }
    _markCompleted(safeName);
    return true;
  }

  /// Add custom model to catalog (deduplicated by sanitized filename) and persist it.
  void addCustomModel(AiModelInfo model) {
    final safeName = sanitizeFilename(model.filename);
    final duplicate = catalog.any(
      (m) => m.id == model.id || _trySanitize(m.filename) == safeName,
    );
    if (duplicate) {
      throw FormatException('A model with filename "$safeName" already exists.');
    }
    catalog.add(model);
    unawaited(_persistCustomModels());
  }

  /// Remove a custom model from catalog and persistence.
  void removeCustomModel(String id) {
    catalog.removeWhere((m) => m.id == id);
    unawaited(_persistCustomModels());
  }

  Future<void> _persistCustomModels() async {
    try {
      if (!Hive.isBoxOpen('models_meta')) return;
      final box = Hive.box('models_meta');
      final customList =
          catalog.where((m) => m.isCustom).map((m) => m.toJson()).toList();
      await box.put('custom_models', customList);
    } catch (e) {
      _logError('Failed to persist custom models: $e');
    }
  }

  @override
  void onClose() {
    for (final client in _httpClients.values) {
      client.close();
    }
    _httpClients.clear();
    super.onClose();
  }
}

class _DownloadCancelledException implements Exception {
  const _DownloadCancelledException();
}
