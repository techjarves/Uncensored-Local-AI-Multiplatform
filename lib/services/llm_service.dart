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
  static const int stallWarningThresholdSeconds = 60;
  final isLoadingModel = false.obs;
  final loadingProgress = 0.0.obs; // 0.0 when indeterminate, 1.0 when ready
  final loadingStatusMsg = ''.obs;
  final loadingModelFilename = ''.obs;
  final Rx<LoadStage> loadingStage = LoadStage.idle.obs;
  final RxInt loadingElapsedSeconds = 0.obs;
  final RxBool isLoadingIndeterminate = true.obs;
  final RxString loadingError = ''.obs;
  final RxBool usedCpuFallback = false.obs;
  final RxBool isLoadingStalled = false.obs;
  int _loadSeq = 0;
  int _cancelledUpToSeq = 0;
  Future<void>? _activeLoadOp;

  // ── Generation race / teardown protection ──────────────────
  int _generationSeq = 0;
  String? _activeGenerationId;
  Completer<void>? _activeGenDone;
  bool _stopRequested = false;

  String? get activeGenerationId => _activeGenerationId;

  // ── Engine profile & telemetry ─────────────────────────────
  final activeEngineType = EngineType.standard.obs;
  final activeSpeedProfile = SpeedProfile.balanced.obs;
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

  /// Initialize the service and sync persisted engine & speed profile selection.
  Future<LlmService> init() async {
    final storage = _tryGetStorage();
    final storedEngine = storage?.engineType ?? EngineType.standard;
    final storedProfile = storage?.speedProfile ??
        (storedEngine == EngineType.edge
            ? SpeedProfile.edge
            : SpeedProfile.balanced);

    final resolvedType =
        storedProfile == SpeedProfile.edge ? EngineType.edge : storedEngine;
    final resolvedProfile = resolvedType == EngineType.edge
        ? SpeedProfile.edge
        : storedProfile;

    activeEngineType.value = resolvedType;
    activeSpeedProfile.value = resolvedProfile;
    engineCapabilities.value = EngineCapabilities.forEngine(resolvedType);
    return this;
  }

  /// Update and persist the active [SpeedProfile], keeping [activeEngineType]
  /// synchronized (`SpeedProfile.edge` <-> `EngineType.edge`).
  void setSpeedProfile(SpeedProfile profile) {
    final storage = _tryGetStorage();
    activeSpeedProfile.value = profile;
    storage?.speedProfile = profile;

    final nextEngine = profile == SpeedProfile.edge
        ? EngineType.edge
        : (activeEngineType.value == EngineType.edge
            ? EngineType.standard
            : activeEngineType.value);
    if (nextEngine != activeEngineType.value) {
      activeEngineType.value = nextEngine;
      engineCapabilities.value = EngineCapabilities.forEngine(nextEngine);
      storage?.engineType = nextEngine;
    }
  }

  /// Update and persist the active [EngineType], keeping [activeSpeedProfile]
  /// synchronized (`EngineType.edge` <-> `SpeedProfile.edge`).
  void setEngineType(EngineType type) {
    final storage = _tryGetStorage();
    activeEngineType.value = type;
    engineCapabilities.value = EngineCapabilities.forEngine(type);
    storage?.engineType = type;

    if (type == EngineType.edge && activeSpeedProfile.value != SpeedProfile.edge) {
      activeSpeedProfile.value = SpeedProfile.edge;
      storage?.speedProfile = SpeedProfile.edge;
    } else if (type == EngineType.standard &&
        activeSpeedProfile.value == SpeedProfile.edge) {
      activeSpeedProfile.value = SpeedProfile.balanced;
      storage?.speedProfile = SpeedProfile.balanced;
    }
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

  /// Cancel an in-progress or queued model load without bumping [_loadSeq],
  /// so the latest cancelled load still resets loading observables cleanly.
  void cancelLoading() {
    _cancelledUpToSeq = _loadSeq;
  }

  /// Load a GGUF model from [path] using the selected [engineType] (or stored preference).
  /// Calls are serialized so concurrent loads cannot corrupt native state.
  Future<void> loadModel(
    String path, {
    EngineType? engineType,
    ModelInspectionResult? cachedInspection,
  }) async {
    final requestSeq = ++_loadSeq;

    final previous = _activeLoadOp;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {}
    }

    // If cancelLoading() or a newer loadModel() arrived while waiting on
    // previous, abort cleanly without starting this load.
    if (_isLoadAborted(requestSeq)) {
      if (_loadSeq == requestSeq) {
        _resetLoadingState(stage: LoadStage.cancelled, onlyIfSeq: requestSeq);
      }
      return;
    }

    final op = _loadModelInternal(
      path,
      requestSeq: requestSeq,
      engineType: engineType,
      cachedInspection: cachedInspection,
    );
    _activeLoadOp = op;
    try {
      await op;
    } finally {
      if (identical(_activeLoadOp, op)) {
        _activeLoadOp = null;
      }
    }
  }

  bool _isLoadAborted(int requestSeq) =>
      requestSeq <= _cancelledUpToSeq || _loadSeq != requestSeq;

  void _setStage(int requestSeq, LoadStage stage, String message) {
    if (_loadSeq != requestSeq) return;
    loadingStatusMsg.value = message;
    if (stage == LoadStage.fallingBackToCpu) {
      usedCpuFallback.value = true;
    }
    if (stage == LoadStage.ready) {
      isLoadingIndeterminate.value = false;
      loadingProgress.value = 1.0;
    } else {
      isLoadingIndeterminate.value = true;
      loadingProgress.value = 0.0;
    }
    // Emit loadingStage last so synchronous ever<LoadStage> listeners see
    // consistent progress/indeterminate/fallback/status values.
    loadingStage.value = stage;
  }

  Future<void> _loadModelInternal(
    String path, {
    required int requestSeq,
    EngineType? engineType,
    ModelInspectionResult? cachedInspection,
  }) async {
    final log = _tryGetLog();
    final storage = _tryGetStorage();
    final wakelockService = _tryGetWakelock();

    final file = File(path);
    if (!await file.exists()) {
      log?.error('Model file not found: $path', source: 'LLM');
      _resetLoadingState(
        stage: LoadStage.failed,
        error: 'Model file not found.',
        onlyIfSeq: requestSeq,
      );
      throw Exception('Model file not found.');
    }

    final filename = p.basename(path);
    final modelDisplayName = p.basenameWithoutExtension(path);
    final selectedEngineType =
        engineType ?? storage?.engineType ?? activeEngineType.value;

    log?.info(
      'Loading model: $filename (engine=${selectedEngineType.storageValue})',
      source: 'LLM',
    );

    isLoadingModel.value = true;
    loadingModelFilename.value = filename;
    loadingError.value = '';
    usedCpuFallback.value = false;
    isLoadingStalled.value = false;
    loadingElapsedSeconds.value = 0;
    isLoadingIndeterminate.value = true;
    loadingProgress.value = 0.0;
    _setStage(requestSeq, LoadStage.inspecting, 'Inspecting model header...');

    final elapsedStopwatch = Stopwatch()..start();
    final elapsedTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_isLoadAborted(requestSeq)) {
        timer.cancel();
        return;
      }
      final secs = elapsedStopwatch.elapsed.inSeconds;
      loadingElapsedSeconds.value = secs;
      if (secs >= stallWarningThresholdSeconds && !isLoadingStalled.value) {
        isLoadingStalled.value = true;
      }
    });

    // Keep wake lock active while loading, with truthful "Loading ..." copy.
    await wakelockService?.enableForInference(
      modelName: modelDisplayName,
      holder: _wakelockHolder,
      isLoading: true,
    );

    try {
      // Stop active generation and tear down previous engine first.
      final stopped = await stopGeneration();
      if (!stopped) {
        log?.warn(
          'Previous generation did not finish cleanly before model load; proceeding with bounded teardown.',
          source: 'LLM',
        );
      }
      if (_isLoadAborted(requestSeq)) {
        await _handleLoadCancelled(requestSeq, wakelockService);
        return;
      }

      if (_activeEngine != null || isLoaded.value) {
        _setStage(
          requestSeq,
          LoadStage.unloadingPrevious,
          'Unloading previous model...',
        );
        await _fullTeardown();
        await Future.delayed(const Duration(milliseconds: 150));
        if (_isLoadAborted(requestSeq)) {
          await _handleLoadCancelled(requestSeq, wakelockService);
          return;
        }
      }

      // Reuse cached inspection if valid and file size still matches.
      ModelInspectionResult? inspection;
      if (cachedInspection != null &&
          cachedInspection.path == path &&
          cachedInspection.isValidGguf) {
        final actualLen = await file.length();
        if (actualLen == cachedInspection.fileSizeBytes) {
          inspection = cachedInspection;
          log?.info('Reusing cached GGUF inspection for $filename', source: 'LLM');
        }
      }

      if (inspection == null) {
        _setStage(requestSeq, LoadStage.inspecting, 'Inspecting model header...');
        inspection = await inspectModel(
          path,
          engineType: selectedEngineType,
        );
      }

      lastInspection.value = inspection;
      if (!inspection.isValidGguf) {
        throw Exception(
          inspection.compatibilityNote.isNotEmpty
              ? inspection.compatibilityNote
              : 'Invalid GGUF model file.',
        );
      }

      if (_isLoadAborted(requestSeq)) {
        await _handleLoadCancelled(requestSeq, wakelockService);
        return;
      }

      final config = _buildLoadConfig(selectedEngineType, storage);
      final engine = _createEngine(selectedEngineType);
      _setStage(requestSeq, LoadStage.allocating, 'Initializing runtime...');
      await engine.initialize();
      _activeEngine = engine;
      activeEngineType.value = selectedEngineType;
      engineCapabilities.value = engine.getCapabilities();

      final sizeGb = (inspection.fileSizeBytes / (1024 * 1024 * 1024))
          .toStringAsFixed(1);
      final loadMsg = selectedEngineType == EngineType.edge
          ? 'Edge Engine: loading $sizeGb GB (ctx=${config.contextSize}, ub=${config.microBatchSize})...'
          : 'Loading $sizeGb GB (${config.preferredBackend.name.toUpperCase()})...';
      _setStage(requestSeq, LoadStage.loadingWeights, loadMsg);

      log?.info(
        'Engine=${selectedEngineType.storageValue}, backend=${config.preferredBackend.name}, '
        'gpuLayers=${config.gpuLayers}, ctx=${config.contextSize}, '
        'batch=${config.batchSize}, ubatch=${config.microBatchSize}, threads=${config.threads}, '
        'arch=${inspection.architecture ?? 'unknown'}, moe=${inspection.isMoe}',
        source: 'LLM',
      );

      final stats = await engine.loadModel(
        path,
        config,
        onStageChanged: (stage, message) => _setStage(requestSeq, stage, message),
        isCancelled: () => _isLoadAborted(requestSeq),
      );

      if (_isLoadAborted(requestSeq)) {
        await _handleLoadCancelled(requestSeq, wakelockService);
        return;
      }

      runtimeStats.value = stats;
      if (stats.usedCpuFallback) {
        usedCpuFallback.value = true;
        log?.warn(
          'GPU backend failed; automatically fell back to CPU.',
          source: 'LLM',
        );
      }

      isLoaded.value = true;
      loadedModelPath.value = path;
      _setStage(requestSeq, LoadStage.ready, 'Ready!');
      await wakelockService?.enableForInference(
        modelName: modelDisplayName,
        holder: _wakelockHolder,
        isLoading: false,
      );
      log?.info(
        'Model loaded: $filename in ${stats.loadMs.toStringAsFixed(0)} ms '
        '(backend=${stats.backendName}, gpuLayers=${stats.resolvedGpuLayers})',
        source: 'LLM',
      );

      await Future.delayed(const Duration(milliseconds: 200));
      if (_isLoadAborted(requestSeq)) {
        await _handleLoadCancelled(requestSeq, wakelockService);
        return;
      }

      if (_loadSeq == requestSeq) {
        isLoadingModel.value = false;
        loadingModelFilename.value = '';
        loadingStatusMsg.value = '';
        isLoadingStalled.value = false;
      }
    } on ModelLoadCancelledException {
      await _handleLoadCancelled(requestSeq, wakelockService);
    } catch (e) {
      if (_isLoadAborted(requestSeq)) {
        await _handleLoadCancelled(requestSeq, wakelockService);
        return;
      }

      await _fullTeardown();
      await wakelockService?.disable(holder: _wakelockHolder);
      log?.error('Model load failed: $e', source: 'LLM');

      var message = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      if (Platform.isAndroid) {
        final errStr = e.toString().toLowerCase();
        if (errStr.contains('memory') || errStr.contains('alloc')) {
          message = 'Not enough RAM to load this model. '
              'Try a smaller model or enable Edge Engine (Experimental) in Settings.';
        }
      }

      _resetLoadingState(
        stage: LoadStage.failed,
        error: message,
        onlyIfSeq: requestSeq,
      );
      throw Exception(message);
    } finally {
      elapsedTicker.cancel();
      elapsedStopwatch.stop();
    }
  }

  Future<void> _handleLoadCancelled(
    int requestSeq,
    WakelockService? wakelockService,
  ) async {
    await _fullTeardown();
    await wakelockService?.disable(holder: _wakelockHolder);
    _resetLoadingState(
      stage: LoadStage.cancelled,
      onlyIfSeq: requestSeq,
    );
  }

  EngineLoadConfig _buildLoadConfig(
    EngineType type,
    ChatStorageService? storage,
  ) {
    final defaultCtx =
        (Platform.isAndroid || Platform.isIOS) ? 1024 : 2048;

    if (type == EngineType.edge) {
      final profile = SpeedProfile.edge;
      return EngineLoadConfig(
        engineType: EngineType.edge,
        speedProfile: profile,
        contextSize: (storage?.edgeContextSize ?? 512).clamp(256, 4096),
        batchSize: (storage?.edgeBatchSize ?? profile.defaultBatchSize).clamp(16, 1024),
        microBatchSize: (storage?.edgeMicroBatchSize ?? profile.defaultMicroBatchSize)
            .clamp(8, 256),
        threads: (storage?.edgeThreads ?? 2).clamp(1, 16),
        numberOfThreadsBatch: profile.defaultNumberOfThreadsBatch,
        gpuLayers: 0,
        preferredBackend: GpuBackend.cpu,
        enableCpuFallback: true,
        enableMemoryAwareGuard: true,
        reusePromptPrefix: profile.reusePromptPrefix,
        streamBatchTokenThreshold: profile.streamBatchTokenThreshold,
        streamBatchByteThreshold: profile.streamBatchByteThreshold,
        minP: profile.minP,
        flashAttention: false,
      );
    }

    final profile = activeSpeedProfile.value == SpeedProfile.edge
        ? SpeedProfile.balanced
        : activeSpeedProfile.value;
    final backendStr = storage?.backendType ?? 'cpu';
    final parsedBackend = switch (backendStr) {
      'vulkan' => GpuBackend.vulkan,
      'opencl' => GpuBackend.opencl,
      _ => GpuBackend.cpu,
    };

    return EngineLoadConfig(
      engineType: EngineType.standard,
      speedProfile: profile,
      contextSize: (storage?.contextSize ?? defaultCtx).clamp(256, 16384),
      batchSize: profile.defaultBatchSize,
      microBatchSize: profile.defaultMicroBatchSize,
      threads: Platform.numberOfProcessors > 4 ? 4 : 0,
      numberOfThreadsBatch: profile.defaultNumberOfThreadsBatch,
      gpuLayers: storage?.gpuLayers ?? 0,
      preferredBackend: parsedBackend,
      enableCpuFallback: true,
      enableMemoryAwareGuard: false,
      reusePromptPrefix: profile.reusePromptPrefix,
      streamBatchTokenThreshold: profile.streamBatchTokenThreshold,
      streamBatchByteThreshold: profile.streamBatchByteThreshold,
      minP: profile.minP,
      flashAttention: false,
    );
  }

  void _resetLoadingState({
    LoadStage stage = LoadStage.idle,
    String error = '',
    int? onlyIfSeq,
  }) {
    if (onlyIfSeq != null && _loadSeq != onlyIfSeq) return;
    isLoadingModel.value = false;
    loadingProgress.value = stage == LoadStage.ready ? 1.0 : 0.0;
    isLoadingIndeterminate.value = stage != LoadStage.ready;
    loadingStatusMsg.value = stage == LoadStage.ready ? 'Ready!' : '';
    loadingModelFilename.value = '';
    loadingError.value = error;
    loadingElapsedSeconds.value = 0;
    isLoadingStalled.value = false;
    loadingStage.value = stage;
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
    final genCfg = EngineGenerationConfig.forProfile(activeSpeedProfile.value);
    final params = genCfg.applyTo(
      GenerationParams(
        temp: temperature,
        penalty: isLowBit ? 1.15 : 1.1,
        maxTokens: maxTokens ?? 4096,
      ),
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

    final tunedParams =
        EngineGenerationConfig.forProfile(activeSpeedProfile.value).applyTo(params);

    final genId = 'gen_${++_generationSeq}';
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
        GenerationRequest(messages: messages, params: tunedParams),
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
        final fallbackSpeed = tokensPerSecond.value;
        lastGenerationTokens.value = tokenCount;
        lastGenerationSpeed.value = fallbackSpeed;
        lastFinishReason.value = finishReason;
        if (ttftMs > 0) lastTtftMs.value = ttftMs;
        final completedGenSeq = _generationSeq;
        _activeGenerationId = null;
        _stopRequested = false;
        isGenerating.value = false;
        // Prefer exact native eval metrics over coalesced stream chunk counts.
        unawaited(
          refreshRuntimeStats().then((stats) {
            if (_activeGenerationId != null || _generationSeq != completedGenSeq) {
              return;
            }
            if (stats.nativeEvalTokensPerSecond > 0) {
              tokensPerSecond.value = stats.nativeEvalTokensPerSecond;
              lastGenerationSpeed.value = stats.nativeEvalTokensPerSecond;
            }
            if (stats.evalTokens > 0) {
              lastGenerationTokens.value = stats.evalTokens;
            }
          }).catchError((Object e) {
            _tryGetLog()?.warn(
              'Post-generation stats refresh failed: $e',
              source: 'LLM',
            );
          }),
        );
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
  ///
  /// When [expectedGenerationId] is provided, a late cancel for an older run
  /// returns `true` immediately without disturbing a newer generation.
  /// Returns `true` if stopped/completed cleanly, or `false` if waiting for
  /// stream teardown timed out.
  Future<bool> stopGeneration({String? expectedGenerationId}) async {
    final currentGenId = _activeGenerationId;
    final done = _activeGenDone;
    if (expectedGenerationId != null && currentGenId != expectedGenerationId) {
      return true;
    }
    if (currentGenId == null && done == null) {
      isGenerating.value = false;
      return true;
    }
    _stopRequested = true;
    await _activeEngine?.cancel();
    if (done != null && !done.isCompleted) {
      try {
        await done.future.timeout(const Duration(seconds: 3));
      } on TimeoutException {
        _tryGetLog()?.warn(
          'stopGeneration timed out after 3s waiting for $currentGenId teardown.',
          source: 'LLM',
        );
        return false;
      }
    }
    if (_activeGenerationId == currentGenId) {
      _activeGenerationId = null;
      _stopRequested = false;
      isGenerating.value = false;
    }
    if (identical(_activeGenDone, done)) {
      _activeGenDone = null;
    }
    return true;
  }

  /// Full native teardown — dispose engine & backend deterministically.
  Future<void> _fullTeardown() async {
    final engine = _activeEngine;
    _activeEngine = null;
    final activeGen = _activeGenerationId;
    final activeDone = _activeGenDone;
    if (engine != null) {
      try {
        await engine.unloadModel().timeout(const Duration(seconds: 5));
      } catch (e) {
        _tryGetLog()?.warn('unloadModel during teardown failed: $e', source: 'LLM');
      }
      try {
        await engine.dispose().timeout(const Duration(seconds: 5));
      } catch (e) {
        _tryGetLog()?.warn('dispose during teardown failed: $e', source: 'LLM');
      }
    }
    if (_activeGenerationId == activeGen) {
      _activeGenerationId = null;
      _stopRequested = false;
      isGenerating.value = false;
    }
    if (identical(_activeGenDone, activeDone)) {
      _activeGenDone = null;
    }
    isLoaded.value = false;
    loadedModelPath.value = '';
    tokensPerSecond.value = 0.0;
    runtimeStats.value = EngineRuntimeStats(engineType: activeEngineType.value);
  }

  /// Unload the current model, cancelling and awaiting any in-flight load
  /// (bounded) before tearing down the engine and releasing the wake lock.
  Future<void> unloadModel() async {
    cancelLoading();
    final unloadSeq = _loadSeq;
    final pendingLoad = _activeLoadOp;
    if (pendingLoad != null) {
      try {
        await pendingLoad.timeout(const Duration(seconds: 8));
      } on TimeoutException {
        _tryGetLog()?.warn(
          'unloadModel timed out waiting for in-flight load to abort; forcing teardown.',
          source: 'LLM',
        );
      } catch (_) {}
    }

    final stopped = await stopGeneration();
    if (!stopped) {
      _tryGetLog()?.warn(
        'unloadModel proceeding with bounded teardown after stopGeneration timeout.',
        source: 'LLM',
      );
    }
    await _fullTeardown();
    _resetLoadingState(stage: LoadStage.idle, onlyIfSeq: unloadSeq);
    await _tryGetWakelock()?.disable(holder: _wakelockHolder);
  }

  @override
  void onClose() {
    unawaited(unloadModel());
    super.onClose();
  }
}
