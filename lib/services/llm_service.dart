import 'dart:async';
import 'dart:io';

import 'package:get/get.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path/path.dart' as p;

import 'chat_storage_service.dart';
import 'inference/inference_engine.dart';
import 'inference/llamadart_engine.dart';
import 'log_service.dart';
import 'wakelock_service.dart';

/// Orchestrates local LLM loading, generation, cancellation, inspection, and
/// runtime telemetry through the unified [InferenceEngine] abstraction.
class LlmService extends GetxService {
  static const String _wakelockHolder = 'llm';

  final InferenceEngine Function(EngineType)? _engineFactory;
  InferenceEngine? _activeEngine;

  LlmService({InferenceEngine Function(EngineType)? engineFactory})
      : _engineFactory = engineFactory;

  final isLoaded = false.obs;
  final isGenerating = false.obs;
  final loadedModelPath = ''.obs;
  final tokensPerSecond = 0.0.obs;
  final lastGenerationTokens = 0.obs;
  final lastGenerationSpeed = 0.0.obs;
  final lastTtftMs = 0.0.obs;
  final lastFinishReason = ''.obs;

  // ── Loading progress tracking ──────────────────────────────
  final isLoadingModel = false.obs;
  final loadingProgress = 0.0.obs; // 0.0 to 1.0
  final loadingStatusMsg = ''.obs;
  bool _loadingCancelled = false;
  Future<void>? _activeLoadOp;

  // ── Generation race / teardown protection ──────────────────
  int _generationSeq = 0;
  int? _activeGenerationId;
  Completer<void>? _activeGenDone;
  bool _stopRequested = false;

  // ── Engine profile & telemetry ─────────────────────────────
  final activeEngineType = EngineType.standard.obs;
  final engineCapabilities = Rx<EngineCapabilities>(
    EngineCapabilities.forEngine(EngineType.standard),
  );
  final lastInspection = Rxn<ModelInspectionResult>();
  final runtimeStats = Rx<EngineRuntimeStats>(const EngineRuntimeStats());

  String get loadedModelFilename {
    final path = loadedModelPath.value;
    if (path.isEmpty) return '';
    return p.basename(path);
  }

  String get publicModelId {
    final filename = loadedModelFilename;
    if (filename.isEmpty) return 'local';
    final stem = filename.toLowerCase().endsWith('.gguf')
        ? filename.substring(0, filename.length - 5)
        : p.basenameWithoutExtension(filename);
    return stem
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
  }

  ChatStorageService? _tryGetStorage() {
    try {
      return Get.find<ChatStorageService>();
    } catch (_) {
      return null;
    }
  }

  LogService? _tryGetLog() {
    try {
      return Get.find<LogService>();
    } catch (_) {
      return null;
    }
  }

  WakelockService? _tryGetWakelock() {
    try {
      return Get.find<WakelockService>();
    } catch (_) {
      return null;
    }
  }

  InferenceEngine _createEngine(EngineType type) {
    final factory = _engineFactory;
    if (factory != null) return factory(type);
    return LlamaDartInferenceEngine(engineType: type);
  }

  /// Initialize the service and sync persisted engine selection.
  Future<LlmService> init() async {
    final storage = _tryGetStorage();
    final type = storage?.engineType ?? EngineType.standard;
    activeEngineType.value = type;
    engineCapabilities.value = EngineCapabilities.forEngine(type);
    return this;
  }

  /// Inspect a local GGUF model header without loading its weights into RAM.
  Future<ModelInspectionResult> inspectModel(
    String path, {
    EngineType? engineType,
    int? contextSize,
    int? deviceRamBytes,
  }) {
    final storage = _tryGetStorage();
    final type = engineType ?? storage?.engineType ?? activeEngineType.value;
    final ctx = contextSize ??
        (type == EngineType.edge
            ? (storage?.edgeContextSize ?? 512)
            : (storage?.contextSize ?? (Platform.isAndroid || Platform.isIOS ? 1024 : 2048)));
    final inspectorEngine = _createEngine(type);
    return inspectorEngine.inspectModel(
      path,
      contextSize: ctx,
      deviceRamBytes: deviceRamBytes,
    );
  }

  /// Refresh live runtime statistics from the active engine.
  Future<EngineRuntimeStats> refreshRuntimeStats() async {
    final engine = _activeEngine;
    if (engine == null) {
      final empty = EngineRuntimeStats(engineType: activeEngineType.value);
      runtimeStats.value = empty;
      return empty;
    }
    final stats = await engine.getRuntimeStatistics();
    runtimeStats.value = stats;
    return stats;
  }

  /// Cancel an in-progress model load.
  void cancelLoading() {
    _loadingCancelled = true;
  }

  /// Load a GGUF model from [path] using the selected [engineType] (or stored preference).
  /// Calls are serialized so concurrent loads cannot corrupt native state.
  Future<void> loadModel(String path, {EngineType? engineType}) async {
    final previous = _activeLoadOp;
    if (previous != null) {
      _loadingCancelled = true;
      try {
        await previous;
      } catch (_) {}
    }

    final op = _loadModelInternal(path, engineType: engineType);
    _activeLoadOp = op;
    try {
      await op;
    } finally {
      if (identical(_activeLoadOp, op)) {
        _activeLoadOp = null;
      }
    }
  }

  Future<void> _loadModelInternal(
    String path, {
    EngineType? engineType,
  }) async {
    final log = _tryGetLog();
    final storage = _tryGetStorage();
    final wakelockService = _tryGetWakelock();

    final file = File(path);
    if (!await file.exists()) {
      log?.error('Model file not found: $path', source: 'LLM');
      throw Exception('Model file not found.');
    }

    final filename = p.basename(path);
    final selectedEngineType =
        engineType ?? storage?.engineType ?? activeEngineType.value;

    log?.info(
      'Loading model: $filename (engine=${selectedEngineType.storageValue})',
      source: 'LLM',
    );

    _loadingCancelled = false;
    isLoadingModel.value = true;
    loadingProgress.value = 0.0;
    loadingStatusMsg.value = 'Inspecting model header...';

    // Stop active generation and tear down previous engine first.
    await stopGeneration();
    if (_activeEngine != null || isLoaded.value) {
      loadingStatusMsg.value = 'Unloading previous model...';
      loadingProgress.value = 0.05;
      await _fullTeardown();
      await Future.delayed(const Duration(milliseconds: 150));
      if (_loadingCancelled) {
        _resetLoadingState();
        return;
      }
    }

    // Hold wake lock throughout model loading on mobile.
    await wakelockService?.enableForInference(
      modelName: p.basenameWithoutExtension(path),
      holder: _wakelockHolder,
    );

    Timer? progressTimer;
    try {
      // Pre-load GGUF header inspection (fast sequential metadata read).
      final inspection = await inspectModel(
        path,
        engineType: selectedEngineType,
      );
      lastInspection.value = inspection;
      if (!inspection.isValidGguf) {
        throw Exception(
          inspection.compatibilityNote.isNotEmpty
              ? inspection.compatibilityNote
              : 'Invalid GGUF model file.',
        );
      }

      if (_loadingCancelled) {
        _resetLoadingState();
        return;
      }

      final config = _buildLoadConfig(selectedEngineType, storage);
      final engine = _createEngine(selectedEngineType);
      await engine.initialize();
      _activeEngine = engine;
      activeEngineType.value = selectedEngineType;
      engineCapabilities.value = engine.getCapabilities();

      final sizeGb = (inspection.fileSizeBytes / (1024 * 1024 * 1024))
          .toStringAsFixed(1);
      loadingStatusMsg.value = selectedEngineType == EngineType.edge
          ? 'Edge Engine: loading $sizeGb GB (ctx=${config.contextSize}, ub=${config.microBatchSize})...'
          : 'Loading $sizeGb GB into memory...';
      loadingProgress.value = 0.1;

      // Synthetic visual animation while native loadModel blocks.
      // Explicitly not reported as exact llama.cpp percentage.
      progressTimer = Timer.periodic(const Duration(milliseconds: 300), (timer) {
        if (_loadingCancelled) {
          timer.cancel();
          return;
        }
        final current = loadingProgress.value;
        if (current < 0.92) {
          loadingProgress.value = current + (0.92 - current) * 0.04;
        }
      });

      log?.info(
        'Engine=${selectedEngineType.storageValue}, backend=${config.preferredBackend.name}, '
        'gpuLayers=${config.gpuLayers}, ctx=${config.contextSize}, '
        'batch=${config.batchSize}, ubatch=${config.microBatchSize}, threads=${config.threads}, '
        'arch=${inspection.architecture ?? 'unknown'}, moe=${inspection.isMoe}',
        source: 'LLM',
      );

      final stats = await engine.loadModel(path, config);
      progressTimer.cancel();

      if (_loadingCancelled) {
        await _fullTeardown();
        _resetLoadingState();
        return;
      }

      runtimeStats.value = stats;
      if (stats.usedCpuFallback) {
        log?.warn(
          'GPU backend failed; automatically fell back to CPU.',
          source: 'LLM',
        );
      }

      loadingProgress.value = 1.0;
      loadingStatusMsg.value = 'Ready!';
      isLoaded.value = true;
      loadedModelPath.value = path;
      log?.info(
        'Model loaded: $filename in ${stats.loadMs.toStringAsFixed(0)} ms '
        '(backend=${stats.backendName}, gpuLayers=${stats.resolvedGpuLayers})',
        source: 'LLM',
      );

      await Future.delayed(const Duration(milliseconds: 200));
    } catch (e) {
      progressTimer?.cancel();
      isLoaded.value = false;
      loadedModelPath.value = '';
      await _fullTeardown();
      await wakelockService?.disable(holder: _wakelockHolder);
      log?.error('Model load failed: $e', source: 'LLM');

      if (Platform.isAndroid) {
        final errStr = e.toString().toLowerCase();
        if (errStr.contains('memory') || errStr.contains('alloc')) {
          throw Exception(
            'Not enough RAM to load this model. '
            'Try a smaller model or enable Edge Engine (Experimental) in Settings.',
          );
        }
      }
      rethrow;
    } finally {
      progressTimer?.cancel();
      _resetLoadingState();
    }
  }

  EngineLoadConfig _buildLoadConfig(
    EngineType type,
    ChatStorageService? storage,
  ) {
    final defaultCtx =
        (Platform.isAndroid || Platform.isIOS) ? 1024 : 2048;

    if (type == EngineType.edge) {
      return EngineLoadConfig(
        engineType: EngineType.edge,
        contextSize: (storage?.edgeContextSize ?? 512).clamp(256, 4096),
        batchSize: (storage?.edgeBatchSize ?? 128).clamp(16, 1024),
        microBatchSize: (storage?.edgeMicroBatchSize ?? 32).clamp(8, 256),
        threads: (storage?.edgeThreads ?? 2).clamp(1, 16),
        gpuLayers: 0,
        preferredBackend: GpuBackend.cpu,
        enableCpuFallback: true,
        enableMemoryAwareGuard: true,
      );
    }

    final backendStr = storage?.backendType ?? 'cpu';
    final parsedBackend = switch (backendStr) {
      'vulkan' => GpuBackend.vulkan,
      'opencl' => GpuBackend.opencl,
      _ => GpuBackend.cpu,
    };

    return EngineLoadConfig(
      engineType: EngineType.standard,
      contextSize: (storage?.contextSize ?? defaultCtx).clamp(256, 16384),
      batchSize: 256,
      microBatchSize: 64,
      threads: Platform.numberOfProcessors > 4 ? 4 : 0,
      gpuLayers: storage?.gpuLayers ?? 0,
      preferredBackend: parsedBackend,
      enableCpuFallback: true,
      enableMemoryAwareGuard: false,
    );
  }

  void _resetLoadingState() {
    isLoadingModel.value = false;
    loadingProgress.value = 0.0;
    loadingStatusMsg.value = '';
    _loadingCancelled = false;
  }

  /// Tokens/patterns the model may emit that should be stripped from output.
  static final _stopPatterns = RegExp(
    r'<\|end\|>'
    r'|<\|eot_id\|>'
    r'|<\|endoftext\|>'
    r'|<\|im_end\|>'
    r'|<\|im_start\|>'
    r'|<end_of_turn>'
    r'|<start_of_turn>'
    r'|<\|assistant\|>'
    r'|<\|user\|>'
    r'|<\|system\|>'
    r'|<\|pad\|>'
    r'|</s>'
    r'|<s>'
    r'|\[INST\]'
    r'|\[/INST\]'
    r'|\[end\]',
  );

  /// Pattern signaling the model is hallucinating a new user turn.
  static final _userTurnPattern = RegExp(
    r'<\|user\|>|<\|im_start\|>\s*user|<start_of_turn>\s*user|\[INST\]',
  );

  /// Convert legacy `{role, content}` maps to [LlamaChatMessage] objects.
  static List<LlamaChatMessage> toChatMessages(
    List<Map<String, String>> messages, {
    String? systemPrompt,
  }) {
    final result = <LlamaChatMessage>[];
    if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
      result.add(
        LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: systemPrompt.trim(),
        ),
      );
    }
    for (final msg in messages) {
      final role = switch (msg['role'] ?? 'user') {
        'system' || 'developer' => LlamaChatRole.system,
        'assistant' => LlamaChatRole.assistant,
        'tool' => LlamaChatRole.tool,
        _ => LlamaChatRole.user,
      };
      result.add(
        LlamaChatMessage.fromText(
          role: role,
          text: msg['content'] ?? '',
        ),
      );
    }
    return result;
  }

  /// Backwards-compatible chat generation wrapper that now properly uses
  /// the GGUF's embedded chat template and respects [temperature].
  Stream<String> generate({
    required List<Map<String, String>> messages,
    String? systemPrompt,
    double temperature = 0.7,
    int? maxTokens,
  }) async* {
    final chatMessages = toChatMessages(messages, systemPrompt: systemPrompt);
    final isLowBit = lastInspection.value?.isLowBitQuant ?? false;
    final params = GenerationParams(
      temp: temperature,
      penalty: isLowBit ? 1.15 : 1.1,
      maxTokens: maxTokens ?? 4096,
    );

    String buffer = '';
    await for (final chunk in generateChatCompletionChunks(
      messages: chatMessages,
      params: params,
    )) {
      buffer += chunk.text;

      if (_userTurnPattern.hasMatch(buffer)) {
        final cleaned = buffer
            .replaceAll(_stopPatterns, '')
            .replaceAll(_userTurnPattern, '')
            .trim();
        if (cleaned.isNotEmpty) yield cleaned;
        await _activeEngine?.cancel();
        break;
      }

      if (_stopPatterns.hasMatch(buffer)) {
        final cleaned = buffer.replaceAll(_stopPatterns, '').trim();
        if (cleaned.isNotEmpty) yield cleaned;
        await _activeEngine?.cancel();
        break;
      }

      if (buffer.length > 40) {
        final safe = buffer.substring(0, buffer.length - 30);
        buffer = buffer.substring(buffer.length - 30);
        yield safe;
      }
    }

    if (buffer.isNotEmpty) {
      final cleaned = buffer
          .replaceAll(_stopPatterns, '')
          .replaceAll(_userTurnPattern, '')
          .trim();
      if (cleaned.isNotEmpty) yield cleaned;
    }
  }

  /// Generate a chat completion returning text deltas (backwards compatible).
  Stream<String> generateChatCompletion({
    required List<LlamaChatMessage> messages,
    GenerationParams params = const GenerationParams(),
  }) async* {
    await for (final chunk in generateChatCompletionChunks(
      messages: messages,
      params: params,
    )) {
      yield chunk.text;
    }
  }

  /// Unified streaming chat generation exposing both text deltas and finishReason.
  /// Uses generation run IDs so cancelling or overlapping streams cannot
  /// corrupt [isGenerating] or metrics belonging to a newer generation.
  Stream<GenerationChunk> generateChatCompletionChunks({
    required List<LlamaChatMessage> messages,
    GenerationParams params = const GenerationParams(),
  }) async* {
    final engine = _activeEngine;
    if (engine == null || !isLoaded.value) {
      throw StateError('No model loaded. Call loadModel() first.');
    }
    if (_activeGenerationId != null) {
      throw StateError('Another generation is already in progress.');
    }

    final genId = ++_generationSeq;
    _activeGenerationId = genId;
    _stopRequested = false;
    final doneCompleter = Completer<void>();
    _activeGenDone = doneCompleter;

    isGenerating.value = true;
    tokensPerSecond.value = 0.0;
    final stopwatch = Stopwatch()..start();
    int tokenCount = 0;
    double ttftMs = 0;
    String finishReason = 'stop';

    try {
      await for (final chunk in engine.generate(
        GenerationRequest(messages: messages, params: params),
      )) {
        if (_stopRequested || _activeGenerationId != genId) {
          finishReason = 'stop';
          await engine.cancel();
          break;
        }
        if (chunk.finishReason != null && chunk.finishReason!.isNotEmpty) {
          finishReason = chunk.finishReason!;
        }
        if (chunk.text.isEmpty) continue;

        tokenCount++;
        if (tokenCount == 1) {
          ttftMs = stopwatch.elapsedMilliseconds.toDouble();
          lastTtftMs.value = ttftMs;
        }
        final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
        if (elapsedSec > 0) {
          tokensPerSecond.value = tokenCount / elapsedSec;
        }
        yield chunk;
      }
    } finally {
      stopwatch.stop();
      if (_activeGenerationId == genId) {
        lastGenerationTokens.value = tokenCount;
        lastGenerationSpeed.value = tokensPerSecond.value;
        lastFinishReason.value = finishReason;
        if (ttftMs > 0) lastTtftMs.value = ttftMs;
        _activeGenerationId = null;
        _stopRequested = false;
        isGenerating.value = false;
        unawaited(refreshRuntimeStats());
      }
      if (!doneCompleter.isCompleted) {
        doneCompleter.complete();
      }
      if (identical(_activeGenDone, doneCompleter)) {
        _activeGenDone = null;
      }
    }
  }

  Future<int> countTokens(String text) async {
    final engine = _activeEngine;
    if (engine == null || !isLoaded.value) return 0;
    try {
      return await engine.countTokens(text);
    } catch (_) {
      return 0;
    }
  }

  /// Stop ongoing generation and await stream teardown so the next generation
  /// cannot race against the dying stream.
  Future<void> stopGeneration() async {
    final done = _activeGenDone;
    if (_activeGenerationId == null && done == null) {
      isGenerating.value = false;
      return;
    }
    _stopRequested = true;
    await _activeEngine?.cancel();
    if (done != null && !done.isCompleted) {
      try {
        await done.future.timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
  }

  /// Full native teardown — dispose engine & backend deterministically.
  Future<void> _fullTeardown() async {
    final engine = _activeEngine;
    _activeEngine = null;
    if (engine != null) {
      try {
        await engine.unloadModel();
      } catch (_) {}
      try {
        await engine.dispose();
      } catch (_) {}
    }
    isLoaded.value = false;
    loadedModelPath.value = '';
    tokensPerSecond.value = 0.0;
    runtimeStats.value = EngineRuntimeStats(engineType: activeEngineType.value);
  }

  /// Unload the current model and release the LLM wake lock hold.
  Future<void> unloadModel() async {
    await stopGeneration();
    await _fullTeardown();
    await _tryGetWakelock()?.disable(holder: _wakelockHolder);
  }

  @override
  void onClose() {
    unawaited(unloadModel());
    super.onClose();
  }
}
