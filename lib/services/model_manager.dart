import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'wakelock_service.dart';

/// Manages model catalog, verified downloads, atomic local imports, and
/// path-safe file operations.
class ModelManager extends GetxService {
  static const Duration _downloadTimeout = Duration(seconds: 30);

  final catalog = <AiModelInfo>[].obs;
  final downloadedModels = <String>[].obs;

  // ── Download tracking ──────────────────────────────────────
  final activeDownloads = <String, DownloadState>{}.obs;
  final tick = 0.obs;

  final Map<String, http.Client> _httpClients = {};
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
    return this;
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
      } catch (_) {}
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
    final decoded = Uri.decodeComponent(raw);
    final base = p.basename(decoded.replaceAll('\\', '/')).trim();
    if (base.isEmpty ||
        base == '.' ||
        base == '..' ||
        base.contains('..') ||
        base.contains('/') ||
        base.contains('\\')) {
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
          debugPrint('Skipping invalid catalog entry: $e');
        }
      }
      catalog.value = loaded;
    } catch (e) {
      debugPrint('Failed to load embedded model catalog: $e');
    }

    try {
      final box = Hive.box('models_meta');
      final customList =
          box.get('custom_models', defaultValue: <dynamic>[]) as List;
      for (final raw in customList) {
        try {
          if (raw is! Map) continue;
          final model =
              AiModelInfo.fromJson(Map<String, dynamic>.from(raw));
          if (!catalog.any((m) => m.id == model.id)) {
            catalog.add(model);
          }
        } catch (e) {
          debugPrint('Skipping malformed custom model entry: $e');
        }
      }
    } catch (e) {
      debugPrint('Failed to load custom models box: $e');
    }
  }

  /// Scan the models directory for downloaded `.gguf` files (case-insensitive).
  Future<void> scanDownloaded() async {
    final dir = Directory(_modelsDir);
    if (!await dir.exists()) return;

    final files = await dir
        .list()
        .where((f) => f is File && f.path.toLowerCase().endsWith('.gguf'))
        .map((f) => p.basename(f.path))
        .toList();

    downloadedModels.value = files;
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

  /// Download a model with HTTP status/range checks, timeouts, per-download
  /// client isolation, GGUF magic verification, and optional SHA-256 checking.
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

    final holder = 'download:$safeName';
    WakelockService? wakelockService;
    try {
      wakelockService = Get.find<WakelockService>();
      unawaited(
        wakelockService.enableForDownload(modelName: model.name, holder: holder),
      );
    } catch (e) {
      debugPrint('WakelockService not available: $e');
    }

    final state = DownloadState(
      filename: safeName,
      totalBytes: model.sizeGb * 1024 * 1024 * 1024,
    );
    activeDownloads[safeName] = state;
    _notifyUI();

    final filePath = safeModelPath(safeName);
    final partFile = File('$filePath.part');
    final client = _httpClientFactory();
    _httpClients[safeName] = client;

    IOSink? sink;
    try {
      final request = http.Request('GET', uri);

      int existingBytes = 0;
      bool sentRange = false;
      if (await partFile.exists()) {
        existingBytes = await partFile.length();
        if (existingBytes > 0) {
          request.headers['Range'] = 'bytes=$existingBytes-';
          sentRange = true;
        }
      }

      if (state.isCancelled) return;

      final response = await client.send(request).timeout(_downloadTimeout);
      final status = response.statusCode;

      if (status == HttpStatus.requestedRangeNotSatisfiable) {
        // Stale/oversized .part file — delete and fail cleanly so user can retry.
        if (await partFile.exists()) await partFile.delete();
        throw HttpException('Resume range invalid (HTTP 416). Please retry download.');
      }

      if (status != HttpStatus.ok && status != HttpStatus.partialContent) {
        throw HttpException('Download failed with HTTP $status.');
      }

      // If we requested a Range and server returned 200 OK instead of 206,
      // restart from byte 0 rather than appending and corrupting the GGUF.
      bool appendMode = false;
      if (status == HttpStatus.partialContent && sentRange) {
        final contentRange = response.headers['content-range'] ?? '';
        if (contentRange.startsWith('bytes $existingBytes-')) {
          appendMode = true;
        } else {
          existingBytes = 0;
        }
      } else {
        existingBytes = 0;
      }

      final contentLength = response.contentLength ?? 0;
      final totalBytes = (existingBytes + contentLength).toDouble();
      if (totalBytes > 0) {
        state.totalBytes = totalBytes;
      }
      state.receivedBytes = existingBytes.toDouble();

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
            final progress = state.receivedBytes / state.totalBytes;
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

      if (state.isCancelled) return;

      // Reject truncated downloads when Content-Length was advertised.
      if (contentLength > 0 && receivedBytes != existingBytes + contentLength) {
        throw HttpException(
          'Incomplete download (got $receivedBytes of ${existingBytes + contentLength} bytes).',
        );
      }

      // Verify non-empty GGUF magic header before promoting .part -> .gguf.
      final validMagic = await GgufInspector.hasValidMagic(partFile.path);
      if (!validMagic) {
        if (await partFile.exists()) await partFile.delete();
        throw const FormatException(
          'Downloaded file is not a valid GGUF model (bad signature).',
        );
      }

      // Verify SHA-256 checksum when provided by catalog/metadata.
      if (model.sha256 != null && model.sha256!.isNotEmpty) {
        final actualHash = await _computeSha256(partFile);
        if (actualHash != model.sha256!.toLowerCase()) {
          await partFile.delete();
          throw const FormatException(
            'Model integrity check failed (SHA-256 mismatch). File deleted.',
          );
        }
      }

      if (await File(filePath).exists()) {
        await File(filePath).delete();
      }
      await partFile.rename(filePath);
      if (!downloadedModels.contains(safeName)) {
        downloadedModels.add(safeName);
      }
    } finally {
      if (sink != null) {
        try {
          await sink.flush();
          await sink.close();
        } catch (_) {}
      }
      state.isActive = false;
      // Only remove state/client if this call still owns the map entry
      // (prevents a dying cancelled call from wiping a newly restarted download).
      if (identical(_httpClients[safeName], client)) {
        _httpClients.remove(safeName);
      }
      if (identical(activeDownloads[safeName], state)) {
        activeDownloads.remove(safeName);
      }
      client.close();
      _notifyUI();
      try {
        await wakelockService?.disable(holder: holder);
      } catch (_) {}
    }
  }

  Future<String> _computeSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  /// Cancel an active download without disturbing sibling downloads.
  void cancelDownload(String filename) {
    final safeName = _trySanitize(filename) ?? filename;
    final state = activeDownloads[safeName];
    if (state != null) {
      state.isCancelled = true;
      state.isActive = false;
      activeDownloads.remove(safeName);
    }
    final client = _httpClients.remove(safeName);
    client?.close();
    _notifyUI();
  }

  /// Delete a downloaded model safely (cancels any active download first).
  Future<void> deleteModel(String filename) async {
    final safeName = sanitizeFilename(filename);
    if (isDownloading(safeName)) {
      cancelDownload(safeName);
    }
    final file = File(safeModelPath(safeName));
    if (await file.exists()) {
      await file.delete();
    }
    final part = File('${file.path}.part');
    if (await part.exists()) {
      await part.delete();
    }
    downloadedModels.remove(safeName);
  }

  /// Move a model file into the models directory atomically (uses `.part` +
  /// rename for cross-partition copy fallback).
  Future<void> moveModel(String sourcePath, String filename) async {
    final safeName = sanitizeFilename(filename);
    final destPath = safeModelPath(safeName);
    if (sourcePath == destPath) return;

    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) return;

    try {
      await sourceFile.rename(destPath);
    } catch (_) {
      final partPath = '$destPath.part';
      final partFile = File(partPath);
      try {
        await sourceFile.copy(partPath);
        if (await File(destPath).exists()) await File(destPath).delete();
        await partFile.rename(destPath);
        await sourceFile.delete();
      } catch (e) {
        if (await partFile.exists()) await partFile.delete();
        rethrow;
      }
    }

    if (!downloadedModels.contains(safeName)) {
      downloadedModels.add(safeName);
    }
  }

  /// Atomically import a model from a stream using a `.part` staging file.
  Future<void> importModelFromStream({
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
    bool wasCancelled = false;

    try {
      sink = partFile.openWrite(mode: FileMode.write);
      final mappedStream = stream.map((chunk) {
        if (checkCancelled?.call() == true) {
          throw const FormatException('CANCELLED');
        }
        copiedBytes += chunk.length;
        if (totalBytes > 0) {
          onProgress?.call(copiedBytes / totalBytes);
        }
        return chunk;
      });
      await sink.addStream(mappedStream);
      await sink.flush();
      await sink.close();
      sink = null;

      if (copiedBytes == 0) {
        if (await partFile.exists()) await partFile.delete();
        return;
      }

      if (await File(destPath).exists()) await File(destPath).delete();
      await partFile.rename(destPath);
      if (!downloadedModels.contains(safeName)) {
        downloadedModels.add(safeName);
      }
    } on FormatException catch (e) {
      if (e.message == 'CANCELLED') {
        wasCancelled = true;
      } else {
        rethrow;
      }
    } finally {
      if (sink != null) {
        try {
          await sink.flush();
          await sink.close();
        } catch (_) {}
      }
      if (wasCancelled && await partFile.exists()) {
        await partFile.delete();
      }
    }
    if (!downloadedModels.contains(safeName) && !wasCancelled && copiedBytes > 0) {
      downloadedModels.add(safeName);
    }
  }

  /// Atomically import a local model file using a `.part` staging file.
  Future<void> importModel(
    String sourcePath, {
    Function(double)? onProgress,
    bool Function()? checkCancelled,
  }) async {
    final safeName = sanitizeFilename(p.basename(sourcePath));
    final destPath = safeModelPath(safeName);

    if (sourcePath != destPath) {
      final sourceFile = File(sourcePath);
      final totalBytes = await sourceFile.length();
      if (totalBytes == 0) return;

      await importModelFromStream(
        filename: safeName,
        stream: sourceFile.openRead(),
        totalBytes: totalBytes,
        onProgress: onProgress,
        checkCancelled: checkCancelled,
      );
      return;
    }

    if (!downloadedModels.contains(safeName)) {
      downloadedModels.add(safeName);
    }
  }

  /// Add custom model to catalog and persist it.
  void addCustomModel(AiModelInfo model) {
    catalog.add(model);
    _persistCustomModels();
  }

  /// Remove a custom model from catalog and persistence.
  void removeCustomModel(String id) {
    catalog.removeWhere((m) => m.id == id);
    _persistCustomModels();
  }

  void _persistCustomModels() {
    final box = Hive.box('models_meta');
    final customList =
        catalog.where((m) => m.isCustom).map((m) => m.toJson()).toList();
    box.put('custom_models', customList);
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
