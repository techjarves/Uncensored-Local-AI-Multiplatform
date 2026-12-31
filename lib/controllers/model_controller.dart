import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../models/ai_model_info.dart';
import '../models/download_state.dart';
import '../services/chat_storage_service.dart';
import '../services/hf_catalog_service.dart';
import '../services/inference/inference_engine.dart';
import '../services/llm_service.dart';
import '../services/log_service.dart';
import '../services/model_manager.dart';
import '../theme/app_colors.dart';

class ModelController extends GetxController {
  final ModelManager _manager = Get.find<ModelManager>();
  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();

  // ── Selection & Error State ───────────────────────────────────
  final selectedModelFilename = RxnString();
  final loadError = ''.obs;
  final modelErrors = <String, String>{}.obs;
  final stallDismissed = false.obs;

  // ── Import State (strictly separated from model loading!) ─────
  final isImportingModel = false.obs;
  final importProgress = 0.0.obs;
  final importStatusMsg = ''.obs;
  final importFilename = RxnString();
  final importSizeGb = 0.0.obs;
  bool _importCancelled = false;

  // ── Single source of truth for model loading (from LlmService) ─
  RxBool get isLoadingModel => _llm.isLoadingModel;
  RxDouble get loadingProgress => _llm.loadingProgress;
  RxString get loadingStatusMsg => _llm.loadingStatusMsg;
  RxString get loadingModelFilename => _llm.loadingModelFilename;
  Rx<LoadStage> get loadingStage => _llm.loadingStage;
  RxInt get loadingElapsedSeconds => _llm.loadingElapsedSeconds;
  RxBool get isLoadingIndeterminate => _llm.isLoadingIndeterminate;
  RxBool get usedCpuFallback => _llm.usedCpuFallback;
  RxBool get isLoadingStalled => _llm.isLoadingStalled;

  /// Cached pre-load GGUF inspection metadata keyed by filename.
  final inspections = <String, ModelInspectionResult>{}.obs;
  final Map<String, String> _inspectionFingerprints = {};

  final List<Worker> _workers = [];
  int _loadRequestSeq = 0;
  int? _activeLoadRequestId;

  List<AiModelInfo> get catalog => _manager.catalog;
  List<String> get downloadedModels => _manager.downloadedModels;
  bool get isModelLoaded => _llm.isLoaded.value;
  double get tokensPerSecond => _llm.tokensPerSecond.value;

  @override
  void onInit() {
    super.onInit();
    final lastId = _storage.lastModelId;
    if (lastId.isNotEmpty) {
      selectedModelFilename.value = lastId;
    }

    // Keep selectedModelFilename aligned with LlmService when loads complete.
    _workers.add(
      ever(_llm.loadedModelPath, (String path) {
        final fname = _llm.loadedModelFilename;
        if (fname.isNotEmpty) {
          selectedModelFilename.value = fname;
          _storage.lastModelId = fname;
        }
      }),
    );
    _workers.add(
      ever(_llm.loadingError, (String err) {
        if (err.isNotEmpty) {
          loadError.value = err;
        }
      }),
    );
    _workers.add(
      ever(_llm.isLoadingModel, (bool loading) {
        if (loading) {
          stallDismissed.value = false;
        }
      }),
    );
  }

  LogService? _tryGetLog() {
    try {
      return Get.find<LogService>();
    } catch (_) {
      return null;
    }
  }

  void _safeSnackbar(String title, String message, {Duration? duration}) {
    if (Get.context == null) return;
    try {
      Get.snackbar(
        title,
        message,
        snackPosition: SnackPosition.BOTTOM,
        duration: duration ?? const Duration(seconds: 4),
      );
    } catch (_) {}
  }

  String _generateCustomId([int? index]) {
    final rng = Random.secure();
    final suffix = List<int>.generate(3, (_) => rng.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final idx = index != null ? '_$index' : '';
    return 'custom_${DateTime.now().microsecondsSinceEpoch}${idx}_$suffix';
  }

  /// Concise, user-readable error summary preserving actionable details
  /// (Android OOM, HTTP 416, SHA-256 mismatch, invalid GGUF, etc.).
  static String formatErrorMessage(Object error) {
    final raw = LogService.redactPaths(
      error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim(),
    );
    if (raw.isEmpty) return 'Unexpected error. Check App Logs for details.';
    if (raw.length > 220) return '${raw.substring(0, 220)}…';
    return raw;
  }

  bool isDownloading(String filename) => _manager.isDownloading(filename);

  DownloadState? getDownloadState(String filename) =>
      _manager.getDownloadState(filename);

  String? getModelError(String filename) => modelErrors[filename];

  void clearModelError(String filename) {
    modelErrors.remove(filename);
    if (loadError.value.isNotEmpty) {
      loadError.value = '';
    }
  }

  void dismissStallWarning() {
    stallDismissed.value = true;
  }

  static String formatElapsed(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  static String labelForStage(LoadStage stage) {
    return switch (stage) {
      LoadStage.idle => 'Idle',
      LoadStage.unloadingPrevious => 'Unloading previous model…',
      LoadStage.inspecting => 'Inspecting GGUF header…',
      LoadStage.allocating => 'Allocating memory…',
      LoadStage.loadingWeights => 'Loading model weights…',
      LoadStage.fallingBackToCpu => 'GPU failed — retrying on CPU…',
      LoadStage.warmingUp => 'Warming up engine…',
      LoadStage.ready => 'Ready',
      LoadStage.cancelled => 'Cancelled',
      LoadStage.failed => 'Failed',
    };
  }

  Future<String?> _fileFingerprint(String path) async {
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) return null;
      return '${stat.size}:${stat.modified.microsecondsSinceEpoch}';
    } catch (_) {
      return null;
    }
  }

  /// Inspect a downloaded model header without loading weights into RAM.
  /// Reuses cached result unless the file size or modification time changed.
  Future<ModelInspectionResult?> inspectDownloadedModel(
    String filename, {
    bool force = false,
  }) async {
    try {
      final path = _manager.getModelPathByFilename(filename);
      final fp = await _fileFingerprint(path);
      if (!force &&
          fp != null &&
          _inspectionFingerprints[filename] == fp &&
          inspections.containsKey(filename)) {
        return inspections[filename];
      }
      final result = await _llm.inspectModel(path);
      inspections[filename] = result;
      if (fp != null) {
        _inspectionFingerprints[filename] = fp;
      }
      return result;
    } catch (e) {
      _tryGetLog()?.warn('Inspection failed for $filename: $e', source: 'Model');
      return null;
    }
  }

  Future<void> downloadModel(AiModelInfo model) async {
    final confirmed = await _confirmLargeModel(model.sizeGb);
    if (!confirmed) return;

    clearModelError(model.filename);
    final log = _tryGetLog();
    log?.info(
      'Starting download: ${model.name} (${model.sizeGb.toStringAsFixed(2)} GB)',
      source: 'Download',
    );
    try {
      await _manager.downloadModel(model);
      final state = _manager.getDownloadState(model.filename);
      if (state != null &&
          (state.isCancelled || state.phase == DownloadPhase.cancelled)) {
        log?.info('Download cancelled: ${model.name}', source: 'Download');
        return;
      }
      log?.info('Download complete: ${model.name}', source: 'Download');
      _safeSnackbar('Download Complete', '${model.name} is ready!');
    } catch (e) {
      // Treat user cancellation cleanly — never show "Download Failed" snackbar.
      final state = _manager.getDownloadState(model.filename);
      final errStr = e.toString();
      final wasCancelled = (state?.isCancelled ?? false) ||
          state?.phase == DownloadPhase.cancelled ||
          errStr.contains('CANCELLED') ||
          errStr.toLowerCase().contains('cancelled by user');
      if (wasCancelled) {
        log?.info('Download cancelled: ${model.name}', source: 'Download');
        return;
      }

      final curated = formatErrorMessage(e);
      modelErrors[model.filename] = curated;
      log?.error('Download failed: ${model.name} — $e', source: 'Download');
      _safeSnackbar('Download Failed', curated, duration: const Duration(seconds: 6));
    }
  }

  void cancelDownload(String filename) {
    _manager.cancelDownload(filename);
  }

  Future<void> deleteModel(String filename) async {
    if (_llm.isLoadingModel.value && _llm.loadingModelFilename.value == filename) {
      _llm.cancelLoading();
    }
    if (_llm.loadedModelFilename == filename) {
      await _llm.unloadModel();
      selectedModelFilename.value = null;
    } else if (selectedModelFilename.value == filename) {
      selectedModelFilename.value = null;
    }
    await _manager.deleteModel(filename);
    inspections.remove(filename);
    _inspectionFingerprints.remove(filename);
    modelErrors.remove(filename);
  }

  Future<void> deleteCustomModel(AiModelInfo model) async {
    if (_llm.isLoadingModel.value &&
        _llm.loadingModelFilename.value == model.filename) {
      _llm.cancelLoading();
    }
    if (_llm.loadedModelFilename == model.filename) {
      await _llm.unloadModel();
      selectedModelFilename.value = null;
    } else if (selectedModelFilename.value == model.filename) {
      selectedModelFilename.value = null;
    }
    await _manager.deleteModel(model.filename);
    inspections.remove(model.filename);
    _inspectionFingerprints.remove(model.filename);
    modelErrors.remove(model.filename);
    _manager.removeCustomModel(model.id);
  }

  /// Load a model using a monotonic request token so superseded calls cannot
  /// clobber the state of a newer active load.
  /// Shows the large-model confirmation dialog BEFORE touching loading state
  /// or cancelling any currently running load.
  Future<void> loadModel(String filename, {EngineType? engineType}) async {
    final path = _manager.getModelPathByFilename(filename);
    final file = File(path);

    if (await file.exists()) {
      final sizeGb = (await file.length()) / (1024 * 1024 * 1024);
      final confirmed = await _confirmLargeModel(sizeGb);
      if (!confirmed) return;
    }

    // Only cancel previous active load AFTER the user confirmed.
    if (_llm.isLoadingModel.value) {
      _llm.cancelLoading();
    }

    final reqId = ++_loadRequestSeq;
    _activeLoadRequestId = reqId;
    clearModelError(filename);
    stallDismissed.value = false;

    try {
      // Reuse cached inspection only if file size/mtime match.
      ModelInspectionResult? cached;
      final fp = await _fileFingerprint(path);
      if (fp != null &&
          _inspectionFingerprints[filename] == fp &&
          inspections.containsKey(filename)) {
        cached = inspections[filename];
      }

      if (reqId != _activeLoadRequestId) return;
      await _llm.loadModel(
        path,
        engineType: engineType,
        cachedInspection: cached,
      );

      if (reqId != _activeLoadRequestId || !_llm.isLoaded.value) return;

      selectedModelFilename.value = filename;
      _storage.lastModelId = filename;
      if (_llm.lastInspection.value != null) {
        inspections[filename] = _llm.lastInspection.value!;
        if (fp != null) {
          _inspectionFingerprints[filename] = fp;
        }
      }
    } catch (e) {
      if (reqId != _activeLoadRequestId) return;
      final errStr = e.toString();
      if (_llm.loadingStage.value == LoadStage.cancelled ||
          errStr.contains('CANCELLED')) {
        return;
      }
      final curated = _llm.loadingError.value.isNotEmpty
          ? formatErrorMessage(_llm.loadingError.value)
          : formatErrorMessage(e);
      loadError.value = curated;
      modelErrors[filename] = curated;
      _tryGetLog()?.error('Load failed: $filename — $e', source: 'Model');
      _safeSnackbar(
        'Load Failed',
        curated,
        duration: const Duration(seconds: 6),
      );
    } finally {
      if (_activeLoadRequestId == reqId) {
        _activeLoadRequestId = null;
      }
    }
  }

  /// Request cancellation of the active load without desyncing UI from [LlmService].
  void cancelLoadModel() {
    _activeLoadRequestId = null;
    _llm.cancelLoading();
  }

  void cancelImport() {
    _importCancelled = true;
    _stopCachingPulse();
    isImportingModel.value = false;
    importStatusMsg.value = '';
    importProgress.value = 0.0;
    importFilename.value = null;
    importSizeGb.value = 0.0;
  }

  Future<void> unloadCurrentModel() async {
    await _llm.unloadModel();
  }

  Future<void> unloadModel() async {
    await _llm.unloadModel();
    selectedModelFilename.value = null;
  }

  Future<void> clearCache() async {
    try {
      await FilePicker.platform.clearTemporaryFiles();
      _safeSnackbar('Cache Cleared', 'Temporary files have been removed.');
    } catch (e) {
      _tryGetLog()?.error('Clear cache failed: $e', source: 'Model');
      _safeSnackbar('Clear Failed', formatErrorMessage(e));
    }
  }

  Timer? _pulseTimer;
  static const _pulseMessages = [
    'System is caching the file. Please wait...',
    'Preparing the model file...',
    'Almost there, checking file integrity...',
    'Allocating temporary space...',
    'Wrapping up preparation...',
  ];
  int _pulseIndex = 0;

  void _startCachingPulse() {
    _stopCachingPulse();
    _pulseIndex = 0;
    importStatusMsg.value = _pulseMessages[0];
    _pulseTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_importCancelled) {
        _stopCachingPulse();
        return;
      }
      _pulseIndex = (_pulseIndex + 1) % _pulseMessages.length;
      importStatusMsg.value = _pulseMessages[_pulseIndex];
    });
  }

  void _stopCachingPulse() {
    _pulseTimer?.cancel();
    _pulseTimer = null;
  }

  /// Uses `Get.dialog<bool>()` directly so back-button/barrier dismissal always
  /// resolves cleanly to `false` (never hangs on an uncompleted `Completer`).
  Future<bool> _confirmLargeModel(double sizeGb) async {
    if (sizeGb < 3.5) return true;
    final result = await Get.dialog<bool>(
      AlertDialog(
        title: const Text('Large Model Warning'),
        content: Text(
          'This model is ${sizeGb.toStringAsFixed(1)} GB.\n\n'
          'Devices with less than 8 GB of RAM may crash or run out of storage '
          'while processing this model.\n\n'
          'Are you sure you want to proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Get.back(result: false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.orange,
              foregroundColor: AppColors.onOrange,
            ),
            onPressed: () => Get.back(result: true),
            child: const Text('Proceed'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> importModelFromFile() async {
    if (isImportingModel.value) {
      _safeSnackbar('Import In Progress', 'Wait for the current import to finish.');
      return;
    }
    _importCancelled = false;

    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        onFileLoading: (FilePickerStatus status) {
          if (status == FilePickerStatus.picking && !_importCancelled) {
            importFilename.value = 'Selected File';
            importSizeGb.value = 0.0;
            isImportingModel.value = true;
            importProgress.value = 0.0;
            _startCachingPulse();
          }
        },
      );

      _stopCachingPulse();
      if (_importCancelled || result == null || result.files.isEmpty) {
        return;
      }

      final file = result.files.single;
      final rawName = file.name;

      if (!rawName.toLowerCase().endsWith('.gguf')) {
        _safeSnackbar('Invalid File', 'Please select a .gguf model file.');
        return;
      }

      final safeName = _manager.sanitizeFilename(rawName);
      final path = file.path;
      final stream = file.readStream;
      if (path == null && stream == null) {
        _safeSnackbar('Import Error', 'Selected file could not be read.');
        return;
      }

      final sizeGb = file.size / (1024 * 1024 * 1024);
      final confirmed = await _confirmLargeModel(sizeGb);
      if (!confirmed || _importCancelled) return;

      importFilename.value = safeName;
      importSizeGb.value = sizeGb;
      isImportingModel.value = true;
      importStatusMsg.value = 'Moving to models folder...';
      importProgress.value = 0.0;

      bool importedOk = false;
      if (path != null) {
        importedOk = await _manager.moveModel(
          path,
          safeName,
          onProgress: (p) => importProgress.value = p,
          checkCancelled: () => _importCancelled || !isImportingModel.value,
        );
      } else if (stream != null) {
        importedOk = await _manager.importModelFromStream(
          filename: safeName,
          stream: stream,
          totalBytes: file.size,
          onProgress: (p) => importProgress.value = p,
          checkCancelled: () => _importCancelled || !isImportingModel.value,
        );
      }

      if (!importedOk || _importCancelled || !isImportingModel.value) return;

      final exists = _manager.catalog.any((m) => m.filename == safeName);
      if (!exists) {
        _manager.addCustomModel(
          AiModelInfo(
            id: _generateCustomId(),
            name: safeName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), ''),
            filename: safeName,
            url: 'local',
            sizeGb: double.parse(sizeGb.toStringAsFixed(2)),
            minRamGb: 0,
            label: 'CUSTOM',
            badge: 'LOCAL',
            systemPrompt: 'You are a helpful AI assistant.',
          ),
        );
      }

      _safeSnackbar('Import Complete', '$safeName imported successfully!');
    } catch (e) {
      if (_importCancelled) return;
      _tryGetLog()?.error('Import failed: $e', source: 'Model');
      _safeSnackbar('Import Error', formatErrorMessage(e));
    } finally {
      _stopCachingPulse();
      isImportingModel.value = false;
      importStatusMsg.value = '';
      importProgress.value = 0.0;
      importFilename.value = null;
      importSizeGb.value = 0.0;
      try {
        await FilePicker.platform.clearTemporaryFiles();
      } catch (_) {}
    }
  }

  Future<void> importFromDirectory() async {
    if (isImportingModel.value) {
      _safeSnackbar('Import In Progress', 'Wait for the current import to finish.');
      return;
    }
    _importCancelled = false;

    try {
      final dirPath = await FilePicker.platform.getDirectoryPath();
      if (dirPath == null || _importCancelled) return;

      final dir = Directory(dirPath);
      final ggufFiles = <File>[];
      try {
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
            ggufFiles.add(entity);
          }
        }
      } catch (e) {
        _tryGetLog()?.warn('Partial directory scan error: $e', source: 'Model');
      }

      if (ggufFiles.isEmpty) {
        _safeSnackbar('No Models Found', 'No .gguf files found in that directory.');
        return;
      }

      int imported = 0;
      for (int i = 0; i < ggufFiles.length; i++) {
        if (_importCancelled) return;
        final file = ggufFiles[i];
        final sizeGb = (await file.length()) / (1024 * 1024 * 1024);
        final confirmed = await _confirmLargeModel(sizeGb);
        if (!confirmed || _importCancelled) continue;

        final rawName = file.uri.pathSegments.last;
        final safeName = _manager.sanitizeFilename(rawName);
        importFilename.value = safeName;
        importSizeGb.value = sizeGb;
        isImportingModel.value = true;
        importStatusMsg.value = 'Importing ${i + 1} of ${ggufFiles.length}...';
        importProgress.value = 0.0;

        final ok = await _manager.importModel(
          file.path,
          onProgress: (p) => importProgress.value = p,
          checkCancelled: () => _importCancelled || !isImportingModel.value,
        );

        if (!ok || _importCancelled || !isImportingModel.value) return;

        final exists = _manager.catalog.any((m) => m.filename == safeName);
        if (!exists) {
          _manager.addCustomModel(
            AiModelInfo(
              id: _generateCustomId(i),
              name: safeName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), ''),
              filename: safeName,
              url: 'local',
              sizeGb: double.parse(sizeGb.toStringAsFixed(2)),
              minRamGb: 0,
              label: 'CUSTOM',
              badge: 'LOCAL',
              systemPrompt: 'You are a helpful AI assistant.',
            ),
          );
        }
        imported++;
      }

      _safeSnackbar('Import Complete', '$imported model(s) imported!');
    } catch (e) {
      if (_importCancelled) return;
      _tryGetLog()?.error('Directory import failed: $e', source: 'Model');
      _safeSnackbar('Import Error', formatErrorMessage(e));
    } finally {
      _stopCachingPulse();
      isImportingModel.value = false;
      importStatusMsg.value = '';
      importProgress.value = 0.0;
      importFilename.value = null;
      importSizeGb.value = 0.0;
    }
  }

  bool isModelDownloaded(AiModelInfo model) =>
      _manager.isModelDownloaded(model);

  AiModelInfo? getModelInfo(String filename) {
    for (final m in catalog) {
      if (m.filename == filename) return m;
    }
    return null;
  }

  /// Add a custom model from an HTTPS URL with safe HEAD size probing.
  Future<void> addCustomUrlModel({
    required String name,
    required String url,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      throw const FormatException('Custom model URL must use https://');
    }

    String filename = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    if (!filename.toLowerCase().endsWith('.gguf')) {
      filename =
          '${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}.gguf';
    }
    filename = _manager.sanitizeFilename(filename);

    if (_manager.catalog.any((m) => m.filename.toLowerCase() == filename.toLowerCase())) {
      throw FormatException('A model named "$filename" is already in your library.');
    }

    double sizeGb = 0;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request =
          await client.headUrl(uri).timeout(const Duration(seconds: 10));
      final response =
          await request.close().timeout(const Duration(seconds: 10));
      final contentLength = response.contentLength;
      if (contentLength > 0) {
        sizeGb = double.parse(
          (contentLength / (1024 * 1024 * 1024)).toStringAsFixed(2),
        );
      }
    } catch (e) {
      _tryGetLog()?.warn('HEAD probe failed for custom URL: $e', source: 'Model');
    } finally {
      client.close(force: true);
    }

    int minRam = 0;
    if (sizeGb > 0) {
      minRam = ((sizeGb * 1.2) / 2).ceil() * 2;
      if (minRam < 4) minRam = 4;
    }

    _manager.addCustomModel(
      AiModelInfo(
        id: _generateCustomId(),
        name: name.trim(),
        filename: filename,
        url: uri.toString(),
        sizeGb: sizeGb,
        minRamGb: minRam,
        label: 'CUSTOM',
        badge: 'USER ADDED',
        systemPrompt: '',
      ),
    );

    final sizeStr = sizeGb > 0 ? ' (${sizeGb.toStringAsFixed(2)} GB)' : '';
    _safeSnackbar('Model Added', '$name$sizeStr added to your library!');
  }

  /// Adds a Hugging Face GGUF model to the custom library (deduplicated by
  /// sanitized filename) and immediately triggers its verified download.
  Future<void> addAndDownloadHfModel(
    HfRepoSummary repo,
    HfGgufFile file,
  ) async {
    final hfService = Get.isRegistered<HfCatalogService>()
        ? Get.find<HfCatalogService>()
        : HfCatalogService();
    final info = hfService.toAiModelInfo(repo, file);
    final safeName = _manager.sanitizeFilename(info.filename);

    AiModelInfo target = info;
    AiModelInfo? existing;
    for (final m in _manager.catalog) {
      try {
        if (_manager.sanitizeFilename(m.filename).toLowerCase() ==
            safeName.toLowerCase()) {
          existing = m;
          break;
        }
      } catch (_) {
        if (m.filename.toLowerCase() == safeName.toLowerCase()) {
          existing = m;
          break;
        }
      }
    }

    if (existing != null) {
      target = existing;
    } else {
      final sanitizedModel = AiModelInfo(
        id: info.id,
        name: info.name,
        filename: safeName,
        url: info.url,
        sizeGb: info.sizeGb,
        minRamGb: info.minRamGb,
        label: info.label,
        badge: info.badge,
        systemPrompt: info.systemPrompt,
        recommended: info.recommended,
        sha256: info.sha256,
        tags: info.tags,
        sizeBytes: info.sizeBytes,
        repoId: info.repoId,
        quant: info.quant,
        downloads: info.downloads,
        likes: info.likes,
      );
      _manager.addCustomModel(sanitizedModel);
      target = sanitizedModel;
    }

    await downloadModel(target);
  }

  @override
  void onClose() {
    _stopCachingPulse();
    for (final w in _workers) {
      w.dispose();
    }
    _workers.clear();
    super.onClose();
  }
}
