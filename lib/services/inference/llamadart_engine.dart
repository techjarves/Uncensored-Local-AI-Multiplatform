import 'dart:async';
import 'dart:io';

import 'package:get/get.dart';
import 'package:llamadart/llamadart.dart';

import '../log_service.dart';
import 'gguf_inspector.dart';
import 'inference_engine.dart';

/// Thrown internally when a model load is cancelled before completion.
class ModelLoadCancelledException implements Exception {
  final String message;
  const ModelLoadCancelledException([this.message = 'Model load cancelled.']);

  @override
  String toString() => message;
}

/// Unified `llamadart 0.6.10` engine supporting both [EngineType.standard] and
/// experimental conservative low-memory [EngineType.edge] profiles.
///
/// NOTE: Both profiles execute on the linked `llamadart` (`b8638`) native
/// runtime with OS `mmap`. Smolmaxxing's custom `O_DIRECT` MoE pager, dense
/// weight streaming, and custom ARM64 kernels are NOT linked here; see
/// [EngineCapabilities] for exact runtime truth.
class LlamaDartInferenceEngine implements InferenceEngine {
  static const Duration defaultGpuLoadTimeout = Duration(seconds: 120);
  static const Duration defaultCpuLoadTimeout = Duration(seconds: 180);
  static const Duration _teardownTimeout = Duration(seconds: 5);

  @override
  final EngineType engineType;

  LlamaBackend? _backend;
  LlamaEngine? _engine;
  String? _loadedPath;
  EngineLoadConfig? _lastConfig;
  String _backendName = 'unloaded';
  int _resolvedGpuLayers = 0;
  double _loadMs = 0;
  double _lastTtftMs = 0;
  double _lastTokensPerSecond = 0;
  String _lastFinishReason = '';
  bool _usedCpuFallback = false;

  LlamaDartInferenceEngine({this.engineType = EngineType.standard});

  LogService? _tryGetLog() {
    try {
      return Get.find<LogService>();
    } catch (_) {
      return null;
    }
  }

  @override
  bool get isReady => _engine != null && _loadedPath != null;

  @override
  String? get loadedModelPath => _loadedPath;

  @override
  Future<void> initialize() async {
    // Backend is instantiated per load for deterministic cleanup.
  }

  @override
  Future<ModelInspectionResult> inspectModel(
    String path, {
    int? contextSize,
    int? deviceRamBytes,
  }) {
    return GgufInspector.inspect(
      path,
      engineType: engineType,
      contextSize: contextSize ?? _defaultContextSize(),
      deviceRamBytes: deviceRamBytes,
    );
  }

  int _defaultContextSize() {
    if (engineType == EngineType.edge) return 512;
    if (Platform.isAndroid || Platform.isIOS) return 1024;
    return 2048;
  }

  /// Resolves safe Edge vs Standard loading parameters.
  ModelParams buildModelParams(
    EngineLoadConfig config, {
    required bool forceCpu,
  }) {
    final isEdge = config.engineType == EngineType.edge;
    final profile = isEdge ? SpeedProfile.edge : config.speedProfile;
    final ctx = (config.contextSize > 0 ? config.contextSize : _defaultContextSize())
        .clamp(16, 16384);

    // Smolmaxxing finding: large micro-batches (e.g. -ub 128+) spike compute
    // scratch RAM sharply; keep Edge ubatch small and bounded.
    final rawBatch = config.batchSize > 0
        ? config.batchSize
        : (isEdge ? 128 : profile.defaultBatchSize);
    final batch = rawBatch.clamp(16, ctx);
    final rawMicroBatch = config.microBatchSize > 0
        ? config.microBatchSize
        : (isEdge ? 32 : profile.defaultMicroBatchSize);
    final microBatch = rawMicroBatch.clamp(8, batch);

    final cpuCount = Platform.numberOfProcessors;
    final defaultThreads = isEdge
        ? (cpuCount >= 4 ? 2 : 1)
        : (cpuCount > 4 ? 4 : 0);
    final threads = config.threads > 0 ? config.threads : defaultThreads;
    final explicitThreadsBatch = config.numberOfThreadsBatch > 0
        ? config.numberOfThreadsBatch
        : config.threadsBatch;
    // `0` tells llamadart to auto-use all CPU cores for prompt prefill.
    final threadsBatch = explicitThreadsBatch > 0
        ? explicitThreadsBatch
        : (isEdge ? threads : 0);

    final backend = forceCpu || isEdge ? GpuBackend.cpu : config.preferredBackend;
    final gpuLayers =
        forceCpu || isEdge || backend == GpuBackend.cpu ? 0 : config.gpuLayers;

    return ModelParams(
      contextSize: ctx,
      gpuLayers: gpuLayers,
      preferredBackend: backend,
      numberOfThreads: threads,
      numberOfThreadsBatch: threadsBatch,
      batchSize: batch,
      microBatchSize: microBatch,
    );
  }

  /// Applies active [SpeedProfile] generation tuning onto [base] using real
  /// `llamadart 0.6.10` parameters (`reusePromptPrefix`, stream batch
  /// thresholds, `minP`, `topK`, `topP`).
  GenerationParams buildGenerationParams(
    GenerationParams base, {
    EngineLoadConfig? config,
  }) {
    final cfg = config ?? _lastConfig;
    final genCfg = cfg != null
        ? cfg.toGenerationConfig()
        : EngineGenerationConfig.forProfile(
            engineType == EngineType.edge
                ? SpeedProfile.edge
                : SpeedProfile.balanced,
          );
    return genCfg.applyTo(base);
  }

  @override
  Future<EngineRuntimeStats> loadModel(
    String path,
    EngineLoadConfig config, {
    void Function(LoadStage stage, String message)? onStageChanged,
    bool Function()? isCancelled,
    Duration? timeout,
  }) async {
    final log = _tryGetLog();
    await unloadModel();
    _usedCpuFallback = false;

    if (isCancelled?.call() == true) {
      onStageChanged?.call(LoadStage.cancelled, 'Load cancelled.');
      throw const ModelLoadCancelledException();
    }

    final stopwatch = Stopwatch()..start();
    final attemptParams = buildModelParams(config, forceCpu: false);
    final isGpuAttempt = attemptParams.preferredBackend != GpuBackend.cpu;
    final firstTimeout =
        timeout ?? (isGpuAttempt ? defaultGpuLoadTimeout : defaultCpuLoadTimeout);

    try {
      await _attemptLoad(
        path,
        attemptParams,
        timeout: firstTimeout,
        onStageChanged: onStageChanged,
        isCancelled: isCancelled,
      );
    } on ModelLoadCancelledException {
      await unloadModel();
      onStageChanged?.call(LoadStage.cancelled, 'Load cancelled.');
      rethrow;
    } catch (e) {
      log?.warn(
        'Model load attempt failed '
        '(backend=${attemptParams.preferredBackend.name}): $e',
        source: 'Engine',
      );
      await unloadModel();

      if (isCancelled?.call() == true) {
        onStageChanged?.call(LoadStage.cancelled, 'Load cancelled.');
        throw const ModelLoadCancelledException();
      }

      final lower = e.toString().toLowerCase();
      final isInvalidFile = lower.contains('does not appear to be gguf') ||
          lower.contains('invalid gguf') ||
          lower.contains('not a valid gguf') ||
          lower.contains('file not found');
      final canFallback =
          config.enableCpuFallback && isGpuAttempt && !isInvalidFile;
      if (!canFallback) rethrow;

      _usedCpuFallback = true;
      onStageChanged?.call(
        LoadStage.fallingBackToCpu,
        'GPU load failed — retrying on CPU...',
      );
      log?.info('Falling back to CPU backend after GPU failure.', source: 'Engine');

      final cpuParams = buildModelParams(config, forceCpu: true);
      final cpuTimeout = timeout ?? defaultCpuLoadTimeout;
      await _attemptLoad(
        path,
        cpuParams,
        timeout: cpuTimeout,
        onStageChanged: onStageChanged,
        isCancelled: isCancelled,
      );
    }

    if (isCancelled?.call() == true) {
      await unloadModel();
      onStageChanged?.call(LoadStage.cancelled, 'Load cancelled.');
      throw const ModelLoadCancelledException();
    }

    stopwatch.stop();
    _loadMs = stopwatch.elapsedMilliseconds.toDouble();
    _loadedPath = path;
    _lastConfig = config;
    onStageChanged?.call(LoadStage.ready, 'Ready!');

    return getRuntimeStatistics();
  }

  Future<void> _attemptLoad(
    String path,
    ModelParams params, {
    required Duration timeout,
    void Function(LoadStage stage, String message)? onStageChanged,
    bool Function()? isCancelled,
  }) async {
    final log = _tryGetLog();
    final backendLabel = params.preferredBackend.name.toUpperCase();
    onStageChanged?.call(
      LoadStage.allocating,
      'Allocating $backendLabel runtime...',
    );

    final backend = LlamaBackend();
    final engine = LlamaEngine(backend);
    _backend = backend;
    _engine = engine;

    if (isCancelled?.call() == true) {
      await _disposePairBounded(engine, backend);
      throw const ModelLoadCancelledException();
    }

    onStageChanged?.call(
      LoadStage.loadingWeights,
      'Loading model weights ($backendLabel)...',
    );

    // Note: llamadart 0.6.10 executes native llama_model_load_from_file
    // synchronously inside its worker isolate. We race the load future against
    // timeout and cancellation polling so Dart never hangs indefinitely.
    final completer = Completer<void>();
    var abandoned = false;
    var pairDisposed = false;

    Timer? cancelPoll;
    if (isCancelled != null) {
      cancelPoll = Timer.periodic(const Duration(milliseconds: 200), (timer) {
        if (completer.isCompleted) {
          timer.cancel();
          return;
        }
        if (isCancelled()) {
          timer.cancel();
          abandoned = true;
          completer.completeError(const ModelLoadCancelledException());
        }
      });
    }

    final timeoutTimer = Timer(timeout, () {
      if (completer.isCompleted) return;
      abandoned = true;
      completer.completeError(
        TimeoutException(
          'Model load timed out after ${timeout.inSeconds}s ($backendLabel). '
          'The native backend may be stalled compiling shaders or allocating RAM.',
          timeout,
        ),
      );
    });

    final nativeLoad = engine.loadModel(path, modelParams: params);
    unawaited(
      nativeLoad.then(
        (_) {
          if (abandoned) {
            unawaited(_disposePairBounded(engine, backend));
            return;
          }
          if (!completer.isCompleted) completer.complete();
        },
        onError: (Object error, StackTrace stackTrace) {
          if (abandoned) {
            log?.warn(
              'Abandoned native load eventually failed ($backendLabel): $error',
              source: 'Engine',
            );
            unawaited(_disposePairBounded(engine, backend));
            return;
          }
          if (!completer.isCompleted) {
            completer.completeError(error, stackTrace);
          }
        },
      ),
    );

    try {
      await completer.future;
    } catch (e) {
      if (e is TimeoutException) {
        log?.error(e.message ?? 'Model load timed out.', source: 'Engine');
      }
      if (!pairDisposed) {
        pairDisposed = await _disposePairBounded(engine, backend);
      }
      rethrow;
    } finally {
      cancelPoll?.cancel();
      timeoutTimer.cancel();
    }

    if (isCancelled?.call() == true) {
      if (!pairDisposed) {
        pairDisposed = await _disposePairBounded(engine, backend);
      }
      throw const ModelLoadCancelledException();
    }

    onStageChanged?.call(LoadStage.warmingUp, 'Initializing context...');
    try {
      _backendName = await engine.getBackendName();
    } catch (e) {
      log?.warn('getBackendName failed: $e', source: 'Engine');
      _backendName = params.preferredBackend.name;
    }
    try {
      _resolvedGpuLayers =
          await engine.getResolvedGpuLayers() ?? params.gpuLayers;
    } catch (e) {
      log?.warn('getResolvedGpuLayers failed: $e', source: 'Engine');
      _resolvedGpuLayers = params.gpuLayers;
    }

    // llamadart 0.6.10 can silently resolve GPU/auto requests to CPU without
    // throwing (e.g. Vulkan lib present with no ICD) while still echoing the
    // requested gpuLayers count. Normalize honestly and surface CPU fallback.
    final resolvedIsCpu = _backendName.trim().toUpperCase() == 'CPU';
    if (resolvedIsCpu) {
      _resolvedGpuLayers = 0;
      if (params.preferredBackend != GpuBackend.cpu || params.gpuLayers > 0) {
        if (params.preferredBackend != GpuBackend.cpu && !_usedCpuFallback) {
          _usedCpuFallback = true;
          onStageChanged?.call(
            LoadStage.fallingBackToCpu,
            'GPU backend unavailable — running on CPU',
          );
        }
        log?.warn(
          'Requested backend ${params.preferredBackend.name} '
          '(gpuLayers=${params.gpuLayers}) silently resolved to CPU; '
          'normalized resolvedGpuLayers=0.',
          source: 'Engine',
        );
      }
    }
  }

  /// Disposes [engine]/[backend] with bounded timeouts so a blocked worker
  /// isolate cannot deadlock callers. Returns `true` if teardown completed
  /// cleanly, or `false` if any step timed out.
  Future<bool> _disposePairBounded(
    LlamaEngine? engine,
    LlamaBackend? backend,
  ) async {
    if (identical(_engine, engine)) _engine = null;
    if (identical(_backend, backend)) _backend = null;

    var clean = true;
    final log = _tryGetLog();
    if (engine != null) {
      try {
        engine.cancelGeneration();
      } catch (e) {
        log?.warn('cancelGeneration during teardown failed: $e', source: 'Engine');
      }
      try {
        await engine.unloadModel().timeout(_teardownTimeout);
      } on TimeoutException {
        clean = false;
        log?.warn(
          'Native unloadModel timed out after ${_teardownTimeout.inSeconds}s; '
          'worker isolate may still be finishing.',
          source: 'Engine',
        );
      } catch (e) {
        log?.warn('unloadModel error during teardown: $e', source: 'Engine');
      }
      try {
        await engine.dispose().timeout(_teardownTimeout);
      } on TimeoutException {
        clean = false;
        log?.warn(
          'Native engine.dispose timed out after ${_teardownTimeout.inSeconds}s.',
          source: 'Engine',
        );
      } catch (e) {
        log?.warn('engine.dispose error during teardown: $e', source: 'Engine');
      }
    } else if (backend != null) {
      try {
        await backend.dispose().timeout(_teardownTimeout);
      } on TimeoutException {
        clean = false;
        log?.warn(
          'Native backend.dispose timed out after ${_teardownTimeout.inSeconds}s.',
          source: 'Engine',
        );
      } catch (e) {
        log?.warn('backend.dispose error during teardown: $e', source: 'Engine');
      }
    }
    return clean;
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request) async* {
    if (!isReady) {
      throw StateError('No model is loaded.');
    }

    final stopwatch = Stopwatch()..start();
    int tokenCount = 0;
    double ttftMs = 0;
    String finishReason = 'stop';

    await for (final chunk in _engine!.create(
      request.messages,
      params: buildGenerationParams(request.params),
    )) {
      if (chunk.choices.isEmpty) continue;
      final choice = chunk.choices.first;
      final hasFinish =
          choice.finishReason != null && choice.finishReason!.isNotEmpty;
      if (hasFinish) {
        finishReason = choice.finishReason!;
      }
      final delta = choice.delta.content ?? '';
      if (delta.isEmpty) {
        if (hasFinish) {
          yield GenerationChunk(text: '', finishReason: choice.finishReason);
        }
        continue;
      }

      tokenCount++;
      if (tokenCount == 1) {
        ttftMs = stopwatch.elapsedMilliseconds.toDouble();
      }
      final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
      if (elapsedSec > 0) {
        _lastTokensPerSecond = tokenCount / elapsedSec;
      }

      yield GenerationChunk(text: delta, finishReason: choice.finishReason);
    }

    stopwatch.stop();
    _lastTtftMs = ttftMs;
    _lastFinishReason = finishReason;
    final totalSec = stopwatch.elapsedMilliseconds / 1000.0;
    if (totalSec > 0 && tokenCount > 0) {
      _lastTokensPerSecond = tokenCount / totalSec;
    }
    try {
      final perf = await _engine?.getPerformanceContext();
      if (perf != null && perf.evalMs > 0 && perf.evalTokens > 0) {
        _lastTokensPerSecond = perf.evalTokens / (perf.evalMs / 1000.0);
      }
    } catch (e) {
      _tryGetLog()?.warn(
        'getPerformanceContext after generate failed: $e',
        source: 'Engine',
      );
    }
  }

  @override
  Future<void> cancel() async {
    try {
      _engine?.cancelGeneration();
    } catch (e) {
      _tryGetLog()?.warn('cancelGeneration failed: $e', source: 'Engine');
    }
  }

  @override
  Future<int> countTokens(String text) async {
    if (!isReady || text.isEmpty) return 0;
    return _engine!.getTokenCount(text);
  }

  @override
  Future<void> unloadModel() async {
    final engine = _engine;
    final backend = _backend;
    _engine = null;
    _backend = null;
    _loadedPath = null;
    _backendName = 'unloaded';
    _resolvedGpuLayers = 0;

    await _disposePairBounded(engine, backend);
  }

  @override
  EngineCapabilities getCapabilities() {
    return EngineCapabilities.forEngine(engineType);
  }

  @override
  Future<EngineRuntimeStats> getRuntimeStatistics() async {
    double promptEvalMs = 0;
    double evalMs = 0;
    double sampleMs = 0;
    int promptEvalTokens = 0;
    int evalTokens = 0;
    int reusedGraphs = 0;
    double nativeLoadMs = _loadMs;

    if (_engine != null) {
      try {
        final perf = await _engine!.getPerformanceContext();
        if (perf != null) {
          if (perf.loadMs > 0) nativeLoadMs = perf.loadMs;
          promptEvalMs = perf.promptEvalMs;
          evalMs = perf.evalMs;
          sampleMs = perf.sampleMs;
          promptEvalTokens = perf.promptEvalTokens;
          evalTokens = perf.evalTokens;
          reusedGraphs = perf.reusedGraphs;
        }
      } catch (e) {
        _tryGetLog()?.warn('getPerformanceContext failed: $e', source: 'Engine');
      }
    }

    final cfg = _lastConfig;
    final params = cfg != null
        ? buildModelParams(cfg, forceCpu: _usedCpuFallback)
        : null;

    return EngineRuntimeStats(
      engineType: engineType,
      speedProfile: cfg?.speedProfile ??
          (engineType == EngineType.edge
              ? SpeedProfile.edge
              : SpeedProfile.balanced),
      backendName: _backendName,
      resolvedGpuLayers: _resolvedGpuLayers,
      contextSize: params?.contextSize ?? 0,
      batchSize: params?.batchSize ?? 0,
      microBatchSize: params?.microBatchSize ?? 0,
      threads: params?.numberOfThreads ?? 0,
      threadsBatch: params?.numberOfThreadsBatch ?? 0,
      loadMs: nativeLoadMs,
      promptEvalMs: promptEvalMs,
      evalMs: evalMs,
      sampleMs: sampleMs,
      promptEvalTokens: promptEvalTokens,
      evalTokens: evalTokens,
      reusedGraphs: reusedGraphs,
      lastTtftMs: _lastTtftMs,
      lastTokensPerSecond: _lastTokensPerSecond,
      lastFinishReason: _lastFinishReason,
      usedCpuFallback: _usedCpuFallback,
    );
  }

  @override
  Future<void> dispose() => unloadModel();
}
