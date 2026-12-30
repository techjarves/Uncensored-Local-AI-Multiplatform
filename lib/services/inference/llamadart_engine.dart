import 'dart:async';
import 'dart:io';

import 'package:llamadart/llamadart.dart';

import 'gguf_inspector.dart';
import 'inference_engine.dart';

/// Unified `llamadart 0.6.10` engine supporting both [EngineType.standard] and
/// experimental conservative low-memory [EngineType.edge] profiles.
///
/// NOTE: Both profiles execute on the linked `llamadart` (`b8638`) native
/// runtime with OS `mmap`. Smolmaxxing's custom `O_DIRECT` MoE pager, dense
/// weight streaming, and custom ARM64 kernels are NOT linked here; see
/// [EngineCapabilities] for exact runtime truth.
class LlamaDartInferenceEngine implements InferenceEngine {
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
    final ctx = (config.contextSize > 0 ? config.contextSize : _defaultContextSize())
        .clamp(16, 16384);

    // Smolmaxxing finding: large micro-batches (e.g. -ub 128+) spike compute
    // scratch RAM sharply; keep Edge ubatch small and bounded.
    final rawBatch = config.batchSize > 0 ? config.batchSize : (isEdge ? 128 : 256);
    final batch = rawBatch.clamp(16, ctx);
    final rawMicroBatch = config.microBatchSize > 0
        ? config.microBatchSize
        : (isEdge ? 32 : 64);
    final microBatch = rawMicroBatch.clamp(8, batch);

    final cpuCount = Platform.numberOfProcessors;
    final defaultThreads = isEdge
        ? (cpuCount >= 4 ? 2 : 1)
        : (cpuCount > 4 ? 4 : 0);
    final threads = config.threads > 0 ? config.threads : defaultThreads;
    final threadsBatch = config.threadsBatch > 0 ? config.threadsBatch : threads;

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

  @override
  Future<EngineRuntimeStats> loadModel(
    String path,
    EngineLoadConfig config,
  ) async {
    await unloadModel();
    _usedCpuFallback = false;

    final stopwatch = Stopwatch()..start();
    final attemptParams = buildModelParams(config, forceCpu: false);

    try {
      await _attemptLoad(path, attemptParams);
    } catch (e) {
      await unloadModel();
      final canFallback = config.enableCpuFallback &&
          attemptParams.preferredBackend != GpuBackend.cpu;
      if (!canFallback) rethrow;

      _usedCpuFallback = true;
      final cpuParams = buildModelParams(config, forceCpu: true);
      await _attemptLoad(path, cpuParams);
    }

    stopwatch.stop();
    _loadMs = stopwatch.elapsedMilliseconds.toDouble();
    _loadedPath = path;
    _lastConfig = config;

    return getRuntimeStatistics();
  }

  Future<void> _attemptLoad(String path, ModelParams params) async {
    _backend = LlamaBackend();
    _engine = LlamaEngine(_backend!);
    await _engine!.loadModel(path, modelParams: params);
    try {
      _backendName = await _engine!.getBackendName();
    } catch (_) {
      _backendName = params.preferredBackend.name;
    }
    try {
      _resolvedGpuLayers =
          await _engine!.getResolvedGpuLayers() ?? params.gpuLayers;
    } catch (_) {
      _resolvedGpuLayers = params.gpuLayers;
    }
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
      params: request.params,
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
  }

  @override
  Future<void> cancel() async {
    try {
      _engine?.cancelGeneration();
    } catch (_) {}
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

    if (engine != null) {
      try {
        engine.cancelGeneration();
      } catch (_) {}
      try {
        await engine.unloadModel();
      } catch (_) {}
      try {
        await engine.dispose();
      } catch (_) {}
    } else if (backend != null) {
      try {
        await backend.dispose();
      } catch (_) {}
    }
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
      } catch (_) {}
    }

    final cfg = _lastConfig;
    final params = cfg != null
        ? buildModelParams(cfg, forceCpu: _usedCpuFallback)
        : null;

    return EngineRuntimeStats(
      engineType: engineType,
      backendName: _backendName,
      resolvedGpuLayers: _resolvedGpuLayers,
      contextSize: params?.contextSize ?? 0,
      batchSize: params?.batchSize ?? 0,
      microBatchSize: params?.microBatchSize ?? 0,
      threads: params?.numberOfThreads ?? 0,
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
