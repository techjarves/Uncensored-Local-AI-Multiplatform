import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../models/ai_model_info.dart';
import '../models/download_state.dart';
import '../services/chat_storage_service.dart';
import '../services/inference/inference_engine.dart';
import '../services/llm_service.dart';
import '../services/log_service.dart';
import '../services/model_manager.dart';

class ModelController extends GetxController {
  final ModelManager _manager = Get.find<ModelManager>();
  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();

  // ── Observable State ──────────────────────────────────────────
  final selectedModelFilename = RxnString();
  final loadingModelFilename = RxnString();
  final isLoadingModel = false.obs;
  final isImportingModel = false.obs;
  final loadingStatusMsg = ''.obs;
  final loadingProgress = 0.0.obs;
  final loadError = ''.obs;

  /// Cached pre-load GGUF inspection metadata keyed by filename.
  final inspections = <String, ModelInspectionResult>{}.obs;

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

    _workers.add(
      ever(_llm.loadingProgress, (double progress) {
        if (isLoadingModel.value) {
          loadingProgress.value = progress;
        }
      }),
    );
    _workers.add(
      ever(_llm.loadingStatusMsg, (String msg) {
        if (isLoadingModel.value && msg.isNotEmpty) {
          loadingStatusMsg.value = msg;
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

  String _generateCustomId([int? index]) {
    final rng = Random.secure();
    final suffix = List<int>.generate(3, (_) => rng.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final idx = index != null ? '_$index' : '';
    return 'custom_${DateTime.now().microsecondsSinceEpoch}${idx}_$suffix';
  }

  bool isDownloading(String filename) => _manager.isDownloading(filename);

  DownloadState? getDownloadState(String filename) =>
      _manager.getDownloadState(filename);

  /// Inspect a downloaded model header without loading weights into RAM.
  Future<ModelInspectionResult?> inspectDownloadedModel(
    String filename, {
    bool force = false,
  }) async {
    if (!force && inspections.containsKey(filename)) {
      return inspections[filename];
    }
    try {
      final path = _manager.getModelPathByFilename(filename);
      final result = await _llm.inspectModel(path);
      inspections[filename] = result;
      return result;
    } catch (_) {
      return null;
    }
  }

  Future<void> downloadModel(AiModelInfo model) async {
    final confirmed = await _confirmLargeModel(model.sizeGb);
    if (!confirmed) return;

    final log = _tryGetLog();
    log?.info('Starting download: ${model.name} (${model.sizeGb} GB)',
        source: 'Download');
    try {
      await _manager.downloadModel(model);
      log?.info('Download complete: ${model.name}', source: 'Download');
      Get.snackbar(
        'Download Complete',
        '${model.name} is ready!',
        snackPosition: SnackPosition.BOTTOM,
      );
    } catch (e) {
      log?.error('Download failed: ${model.name} — $e', source: 'Download');
      Get.snackbar(
        'Download Failed',
        'Could not complete download. Check network and retry.',
        snackPosition: SnackPosition.BOTTOM,
      );
    }
  }

  void cancelDownload(String filename) {
    _manager.cancelDownload(filename);
  }

  Future<void> deleteModel(String filename) async {
    await _manager.deleteModel(filename);
    inspections.remove(filename);
    if (selectedModelFilename.value == filename) {
      await _llm.unloadModel();
      selectedModelFilename.value = null;
    }
  }

  Future<void> deleteCustomModel(AiModelInfo model) async {
    await _manager.deleteModel(model.filename);
    inspections.remove(model.filename);
    _manager.removeCustomModel(model.id);
    if (selectedModelFilename.value == model.filename) {
      await _llm.unloadModel();
      selectedModelFilename.value = null;
    }
  }

  /// Load a model using a monotonic request token so superseded calls cannot
  /// clobber the state of a newer active load.
  Future<void> loadModel(String filename, {EngineType? engineType}) async {
    if (isLoadingModel.value) {
      _llm.cancelLoading();
    }

    final reqId = ++_loadRequestSeq;
    _activeLoadRequestId = reqId;
    loadingModelFilename.value = filename;
    isLoadingModel.value = true;
    loadingStatusMsg.value = 'Preparing...';
    loadingProgress.value = 0.0;
    loadError.value = '';

    try {
      final path = _manager.getModelPathByFilename(filename);
      final file = File(path);

      if (await file.exists()) {
        final sizeGb = (await file.length()) / (1024 * 1024 * 1024);
        final confirmed = await _confirmLargeModel(sizeGb);
        if (reqId != _activeLoadRequestId) return;
        if (!confirmed) return;
      }

      if (reqId != _activeLoadRequestId) return;
      await _llm.loadModel(path, engineType: engineType);

      if (reqId != _activeLoadRequestId || !_llm.isLoaded.value) return;

      selectedModelFilename.value = filename;
      _storage.lastModelId = filename;
      if (_llm.lastInspection.value != null) {
        inspections[filename] = _llm.lastInspection.value!;
      }
    } catch (e) {
      if (reqId != _activeLoadRequestId) return;
      loadError.value = e.toString();
      _tryGetLog()?.error('Load failed: $filename — $e', source: 'Model');
      Get.snackbar(
        'Load Failed',
        'Unable to load model. Check logs for details.',
        snackPosition: SnackPosition.BOTTOM,
      );
    } finally {
      if (_activeLoadRequestId == reqId) {
        _activeLoadRequestId = null;
        isLoadingModel.value = false;
        loadingStatusMsg.value = '';
        loadingProgress.value = 0.0;
        loadingModelFilename.value = null;
      }
    }
  }

  void cancelLoadModel() {
    _activeLoadRequestId = null;
    _llm.cancelLoading();
    isLoadingModel.value = false;
    loadingStatusMsg.value = '';
    loadingProgress.value = 0.0;
    loadingModelFilename.value = null;
  }

  void cancelImport() {
    isImportingModel.value = false;
    loadingStatusMsg.value = '';
    loadingProgress.value = 0.0;
    loadingModelFilename.value = null;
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
      Get.snackbar(
        'Cache Cleared',
        'Temporary files have been removed.',
        snackPosition: SnackPosition.BOTTOM,
      );
    } catch (e) {
      _tryGetLog()?.error('Clear cache failed: $e', source: 'Model');
      Get.snackbar(
        'Clear Failed',
        'Could not clear temporary cache.',
        snackPosition: SnackPosition.BOTTOM,
      );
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
    loadingStatusMsg.value = _pulseMessages[0];
    _pulseTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      _pulseIndex = (_pulseIndex + 1) % _pulseMessages.length;
      loadingStatusMsg.value = _pulseMessages[_pulseIndex];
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
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange),
            onPressed: () => Get.back(result: true),
            child: const Text('Proceed', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  Future<void> importModelFromFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        onFileLoading: (FilePickerStatus status) {
          if (status == FilePickerStatus.picking) {
            loadingModelFilename.value = 'Selected File';
            isImportingModel.value = true;
            loadingProgress.value = 0.0;
            _startCachingPulse();
          }
        },
      );

      if (result != null && result.files.isNotEmpty) {
        _stopCachingPulse();
        final file = result.files.single;
        final name = file.name;

        if (!name.toLowerCase().endsWith('.gguf')) {
          Get.snackbar(
            'Invalid File',
            'Please select a .gguf model file.',
            snackPosition: SnackPosition.BOTTOM,
          );
          return;
        }

        final path = file.path;
        final stream = file.readStream;
        if (path == null && stream == null) {
          Get.snackbar(
            'Import Error',
            'Selected file could not be read.',
            snackPosition: SnackPosition.BOTTOM,
          );
          return;
        }

        final sizeGb = file.size / (1024 * 1024 * 1024);
        final confirmed = await _confirmLargeModel(sizeGb);
        if (!confirmed) return;

        loadingModelFilename.value = name;
        isImportingModel.value = true;
        loadingStatusMsg.value = 'Moving to models folder...';
        loadingProgress.value = 0.0;

        if (path != null) {
          await _manager.moveModel(path, name);
        } else if (stream != null) {
          await _manager.importModelFromStream(
            filename: name,
            stream: stream,
            totalBytes: file.size,
            onProgress: (p) => loadingProgress.value = p,
            checkCancelled: () => !isImportingModel.value,
          );
        }

        if (!isImportingModel.value) return;

        final exists = _manager.catalog.any((m) => m.filename == name);
        if (!exists) {
          _manager.addCustomModel(
            AiModelInfo(
              id: _generateCustomId(),
              name: name.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), ''),
              filename: name,
              url: 'local',
              sizeGb: sizeGb,
              minRamGb: 0,
              label: 'CUSTOM',
              badge: 'LOCAL',
              systemPrompt: 'You are a helpful AI assistant.',
            ),
          );
        }

        Get.snackbar(
          'Import Complete',
          'Model imported successfully!',
          snackPosition: SnackPosition.BOTTOM,
        );
      }
    } catch (e) {
      _tryGetLog()?.error('Import failed: $e', source: 'Model');
      Get.snackbar(
        'Import Error',
        'Could not import selected model.',
        snackPosition: SnackPosition.BOTTOM,
      );
    } finally {
      _stopCachingPulse();
      isImportingModel.value = false;
      loadingStatusMsg.value = '';
      loadingProgress.value = 0.0;
      loadingModelFilename.value = null;
      try {
        await FilePicker.platform.clearTemporaryFiles();
      } catch (_) {}
    }
  }

  Future<void> importFromDirectory() async {
    try {
      final dirPath = await FilePicker.platform.getDirectoryPath();
      if (dirPath == null) return;

      final dir = Directory(dirPath);
      final entries = await dir.list(recursive: true).toList();
      final ggufFiles = entries
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.gguf'))
          .toList();

      if (ggufFiles.isEmpty) {
        Get.snackbar(
          'No Models Found',
          'No .gguf files found in that directory.',
          snackPosition: SnackPosition.BOTTOM,
        );
        return;
      }

      int imported = 0;
      for (int i = 0; i < ggufFiles.length; i++) {
        final file = ggufFiles[i];
        final sizeGb = (await file.length()) / (1024 * 1024 * 1024);
        final confirmed = await _confirmLargeModel(sizeGb);
        if (!confirmed) continue;

        final fileName = file.uri.pathSegments.last;
        loadingModelFilename.value = fileName;
        isImportingModel.value = true;
        loadingStatusMsg.value = 'Importing ${i + 1} of ${ggufFiles.length}...';
        loadingProgress.value = 0.0;

        await _manager.importModel(
          file.path,
          onProgress: (p) => loadingProgress.value = p,
          checkCancelled: () => !isImportingModel.value,
        );

        if (!isImportingModel.value) return;

        final exists = _manager.catalog.any((m) => m.filename == fileName);
        if (!exists) {
          _manager.addCustomModel(
            AiModelInfo(
              id: _generateCustomId(i),
              name: fileName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), ''),
              filename: fileName,
              url: 'local',
              sizeGb: sizeGb,
              minRamGb: 0,
              label: 'CUSTOM',
              badge: 'LOCAL',
              systemPrompt: 'You are a helpful AI assistant.',
            ),
          );
        }
        imported++;
      }

      Get.snackbar(
        'Import Complete',
        '$imported model(s) imported!',
        snackPosition: SnackPosition.BOTTOM,
      );
    } catch (e) {
      _tryGetLog()?.error('Directory import failed: $e', source: 'Model');
      Get.snackbar(
        'Import Error',
        'Could not import models from directory.',
        snackPosition: SnackPosition.BOTTOM,
      );
    } finally {
      isImportingModel.value = false;
      loadingStatusMsg.value = '';
      loadingProgress.value = 0.0;
      loadingModelFilename.value = null;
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
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const FormatException('Custom model URL must use https://');
    }

    String filename = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
    if (!filename.toLowerCase().endsWith('.gguf')) {
      filename =
          '${name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_')}.gguf';
    }
    filename = _manager.sanitizeFilename(filename);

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
    } catch (_) {
      // HEAD failed — size stays 0 (unknown)
    } finally {
      client.close(force: true);
    }

    int minRam = 4;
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

    final sizeStr = sizeGb > 0 ? ' ($sizeGb GB)' : '';
    Get.snackbar(
      'Model Added',
      '$name$sizeStr added to your library!',
      snackPosition: SnackPosition.BOTTOM,
    );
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
