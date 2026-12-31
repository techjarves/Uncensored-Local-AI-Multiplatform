import 'package:llamadart/llamadart.dart';

/// Identifies which OwnMind inference backend profile is selected.
enum EngineType {
  standard,
  edge;

  static EngineType fromStorage(String? raw) {
    return switch (raw?.toLowerCase()) {
      'edge' => EngineType.edge,
      _ => EngineType.standard,
    };
  }

  String get storageValue => name;

  String get displayName => switch (this) {
        EngineType.standard => 'Standard Engine',
        EngineType.edge => 'Edge Engine (Experimental)',
      };
}

/// Real `llamadart 0.6.10` inference speed tuning presets.
///
/// NOTE: `flashAttention` remains `false` because flash attention is disabled
/// inside `llamadart 0.6.10`.
enum SpeedProfile {
  fastest,
  balanced,
  quality,
  edge;

  static SpeedProfile fromStorage(String? raw) {
    return switch (raw?.toLowerCase()) {
      'fastest' => SpeedProfile.fastest,
      'quality' => SpeedProfile.quality,
      'edge' => SpeedProfile.edge,
      _ => SpeedProfile.balanced,
    };
  }

  String get storageValue => name;

  String get displayName => switch (this) {
        SpeedProfile.fastest => 'Fastest',
        SpeedProfile.balanced => 'Balanced',
        SpeedProfile.quality => 'Quality',
        SpeedProfile.edge => 'Edge (Low RAM)',
      };

  String get description => switch (this) {
        SpeedProfile.fastest =>
          'Instant token streaming, all-core prefill, min-P pruning.',
        SpeedProfile.balanced =>
          'Instant token streaming, all-core prefill, balanced sampling.',
        SpeedProfile.quality =>
          'Lower isolate overhead, broader nucleus sampling for prose.',
        SpeedProfile.edge =>
          'Conservative RAM caps, CPU-only guard, small micro-batch.',
      };

  /// Native worker flush threshold by token pieces (`llamadart` default is `8`).
  int get streamBatchTokenThreshold => switch (this) {
        SpeedProfile.fastest => 1,
        SpeedProfile.balanced => 1,
        SpeedProfile.quality => 4,
        SpeedProfile.edge => 2,
      };

  /// Native worker flush threshold by byte size (`llamadart` default is `512`).
  int get streamBatchByteThreshold => switch (this) {
        SpeedProfile.fastest => 64,
        SpeedProfile.balanced => 64,
        SpeedProfile.quality => 256,
        SpeedProfile.edge => 128,
      };

  /// KV prompt prefix reuse enabled across all modes for fast multi-turn TTFT.
  bool get reusePromptPrefix => true;

  /// Min-P sampling threshold (`0.05` in fastest, `0.0` disabled elsewhere).
  double get minP => switch (this) {
        SpeedProfile.fastest => 0.05,
        SpeedProfile.balanced => 0.0,
        SpeedProfile.quality => 0.0,
        SpeedProfile.edge => 0.0,
      };

  int get topK => switch (this) {
        SpeedProfile.fastest => 20,
        SpeedProfile.balanced => 40,
        SpeedProfile.quality => 40,
        SpeedProfile.edge => 32,
      };

  double get topP => switch (this) {
        SpeedProfile.fastest => 0.85,
        SpeedProfile.balanced => 0.9,
        SpeedProfile.quality => 0.95,
        SpeedProfile.edge => 0.9,
      };

  int get defaultBatchSize => switch (this) {
        SpeedProfile.fastest => 512,
        SpeedProfile.balanced => 256,
        SpeedProfile.quality => 256,
        SpeedProfile.edge => 128,
      };

  int get defaultMicroBatchSize => switch (this) {
        SpeedProfile.fastest => 128,
        SpeedProfile.balanced => 64,
        SpeedProfile.quality => 64,
        SpeedProfile.edge => 32,
      };

  /// Prefill thread count (`0` = auto all cores in `llamadart`).
  int get defaultNumberOfThreadsBatch => 0;

  /// Honestly disabled inside `llamadart 0.6.10`.
  bool get flashAttention => false;

  EngineType get recommendedEngineType =>
      this == SpeedProfile.edge ? EngineType.edge : EngineType.standard;
}

/// Real generation-time speed tuning parameters mapped directly to `llamadart`.
class EngineGenerationConfig {
  final SpeedProfile speedProfile;
  final bool reusePromptPrefix;
  final int streamBatchTokenThreshold;
  final int streamBatchByteThreshold;
  final double minP;
  final int topK;
  final double topP;

  /// Honestly disabled inside `llamadart 0.6.10`.
  final bool flashAttention;

  const EngineGenerationConfig({
    this.speedProfile = SpeedProfile.balanced,
    this.reusePromptPrefix = true,
    this.streamBatchTokenThreshold = 1,
    this.streamBatchByteThreshold = 64,
    this.minP = 0.0,
    this.topK = 40,
    this.topP = 0.9,
    this.flashAttention = false,
  });

  factory EngineGenerationConfig.forProfile(SpeedProfile profile) {
    return EngineGenerationConfig(
      speedProfile: profile,
      reusePromptPrefix: profile.reusePromptPrefix,
      streamBatchTokenThreshold: profile.streamBatchTokenThreshold,
      streamBatchByteThreshold: profile.streamBatchByteThreshold,
      minP: profile.minP,
      topK: profile.topK,
      topP: profile.topP,
      flashAttention: false,
    );
  }

  /// Applies this config onto [base] without clobbering explicit non-default
  /// caller overrides (e.g. `temp`, `penalty`, `maxTokens`, `stopSequences`).
  GenerationParams applyTo(GenerationParams base) {
    final usesDefaultTokenThreshold = base.streamBatchTokenThreshold ==
        GenerationParams.defaultStreamBatchTokenThreshold;
    final usesDefaultByteThreshold = base.streamBatchByteThreshold ==
        GenerationParams.defaultStreamBatchByteThreshold;

    return base.copyWith(
      reusePromptPrefix: reusePromptPrefix,
      streamBatchTokenThreshold: usesDefaultTokenThreshold
          ? streamBatchTokenThreshold
          : base.streamBatchTokenThreshold,
      streamBatchByteThreshold: usesDefaultByteThreshold
          ? streamBatchByteThreshold
          : base.streamBatchByteThreshold,
      minP: base.minP == 0.0 ? minP : base.minP,
      topK: base.topK == 40 ? topK : base.topK,
      topP: base.topP == 0.9 ? topP : base.topP,
    );
  }
}

/// Honest compatibility classification shown to users before loading a model.
enum ModelCompatibilityLabel {
  standardCompatible('Standard compatible'),
  edgeCompatible('Edge compatible'),
  experimental('Experimental'),
  unsupported('Unsupported'),
  insufficientResources('Insufficient resources'),
  unknown('Unknown');

  final String text;
  const ModelCompatibilityLabel(this.text);
}

/// Explicit, truthful capability flags for the active runtime.
///
/// Flags that require a custom patched native `llama.cpp` build (such as
/// Smolmaxxing's `O_DIRECT` MoE pager, dense weight streaming, or thread
/// pinning) MUST remain `false` unless that native backend is actually linked.
class EngineCapabilities {
  final EngineType engineType;
  final String runtimeName;
  final bool usesStandardLlamaCppRuntime;
  final bool memoryMappedWeights;
  final bool conservativeEdgeTuning;
  final bool cpuOnlyOffloadGuard;
  final bool moeMetadataDetection;
  final bool supportsMoeExpertPaging;
  final bool supportsWeightStreaming;
  final bool supportsCustomArm64Kernels;
  final bool supportsThreadPinning;
  final bool supportsKvCacheQuantization;
  final bool supportsRepackFlashCache;
  final bool flashAttention;

  const EngineCapabilities({
    required this.engineType,
    required this.runtimeName,
    this.usesStandardLlamaCppRuntime = true,
    this.memoryMappedWeights = true,
    this.conservativeEdgeTuning = false,
    this.cpuOnlyOffloadGuard = false,
    this.moeMetadataDetection = true,
    this.supportsMoeExpertPaging = false,
    this.supportsWeightStreaming = false,
    this.supportsCustomArm64Kernels = false,
    this.supportsThreadPinning = false,
    this.supportsKvCacheQuantization = false,
    this.supportsRepackFlashCache = false,
    this.flashAttention = false,
  });

  factory EngineCapabilities.forEngine(
    EngineType type, {
    String runtimeName = 'llamadart 0.6.10 (llama.cpp b8638)',
  }) {
    if (type == EngineType.edge) {
      return EngineCapabilities(
        engineType: EngineType.edge,
        runtimeName: runtimeName,
        usesStandardLlamaCppRuntime: true,
        memoryMappedWeights: true,
        conservativeEdgeTuning: true,
        cpuOnlyOffloadGuard: true,
        moeMetadataDetection: true,
        // Requires custom patched ARM64 native build (not linked in stock llamadart).
        supportsMoeExpertPaging: false,
        supportsWeightStreaming: false,
        supportsCustomArm64Kernels: false,
        supportsThreadPinning: false,
        supportsKvCacheQuantization: false,
        supportsRepackFlashCache: false,
        // Disabled inside llamadart 0.6.10.
        flashAttention: false,
      );
    }
    return EngineCapabilities(
      engineType: EngineType.standard,
      runtimeName: runtimeName,
      usesStandardLlamaCppRuntime: true,
      memoryMappedWeights: true,
      conservativeEdgeTuning: false,
      cpuOnlyOffloadGuard: false,
      moeMetadataDetection: true,
      supportsMoeExpertPaging: false,
      supportsWeightStreaming: false,
      supportsCustomArm64Kernels: false,
      supportsThreadPinning: false,
      supportsKvCacheQuantization: false,
      supportsRepackFlashCache: false,
      // Disabled inside llamadart 0.6.10.
      flashAttention: false,
    );
  }

  Map<String, dynamic> toJson() => {
        'engineType': engineType.storageValue,
        'runtimeName': runtimeName,
        'usesStandardLlamaCppRuntime': usesStandardLlamaCppRuntime,
        'memoryMappedWeights': memoryMappedWeights,
        'conservativeEdgeTuning': conservativeEdgeTuning,
        'cpuOnlyOffloadGuard': cpuOnlyOffloadGuard,
        'moeMetadataDetection': moeMetadataDetection,
        'supportsMoeExpertPaging': supportsMoeExpertPaging,
        'supportsWeightStreaming': supportsWeightStreaming,
        'supportsCustomArm64Kernels': supportsCustomArm64Kernels,
        'supportsThreadPinning': supportsThreadPinning,
        'supportsKvCacheQuantization': supportsKvCacheQuantization,
        'supportsRepackFlashCache': supportsRepackFlashCache,
        'flashAttention': flashAttention,
      };
}

/// Result of inspecting a local GGUF file header before loading it.
class ModelInspectionResult {
  final String path;
  final bool isValidGguf;
  final int ggufVersion;
  final int fileSizeBytes;
  final int tensorCount;
  final int metadataCount;
  final String? architecture;
  final String? modelName;
  final int? fileType;
  final String? quantizationLabel;
  final int? blockCount;
  final int? contextLength;
  final int? embeddingLength;
  final int? expertCount;
  final int? expertUsedCount;
  final int? headCount;
  final bool hasChatTemplate;
  final bool isMoe;
  final int moeExpertTensorCount;
  final int estimatedExpertBytes;
  final int estimatedResidentBytes;
  final int estimatedKvCacheBytes;
  final int estimatedMinRamBytes;
  final ModelCompatibilityLabel compatibility;
  final String compatibilityNote;
  final String? error;

  const ModelInspectionResult({
    required this.path,
    required this.isValidGguf,
    this.ggufVersion = 0,
    this.fileSizeBytes = 0,
    this.tensorCount = 0,
    this.metadataCount = 0,
    this.architecture,
    this.modelName,
    this.fileType,
    this.quantizationLabel,
    this.blockCount,
    this.contextLength,
    this.embeddingLength,
    this.expertCount,
    this.expertUsedCount,
    this.headCount,
    this.hasChatTemplate = false,
    this.isMoe = false,
    this.moeExpertTensorCount = 0,
    this.estimatedExpertBytes = 0,
    this.estimatedResidentBytes = 0,
    this.estimatedKvCacheBytes = 0,
    this.estimatedMinRamBytes = 0,
    this.compatibility = ModelCompatibilityLabel.unknown,
    this.compatibilityNote = '',
    this.error,
  });

  double get fileSizeGb => fileSizeBytes / (1024 * 1024 * 1024);
  double get estimatedMinRamGb => estimatedMinRamBytes / (1024 * 1024 * 1024);
  double get estimatedExpertGb => estimatedExpertBytes / (1024 * 1024 * 1024);
  bool get isLowBitQuant {
    final q = (quantizationLabel ?? '').toUpperCase();
    return q.contains('Q1') ||
        q.contains('Q2') ||
        q.contains('IQ1') ||
        q.contains('IQ2') ||
        q.contains('TQ1') ||
        q.contains('TQ2');
  }
}

/// Configuration passed to [InferenceEngine.loadModel].
class EngineLoadConfig {
  final EngineType engineType;
  final SpeedProfile speedProfile;
  final int contextSize;
  final int batchSize;
  final int microBatchSize;
  final int threads;
  final int threadsBatch;

  /// Prefill thread count (`0` = auto all cores in `llamadart`).
  /// Takes precedence over [threadsBatch] when greater than `0`.
  final int numberOfThreadsBatch;

  final int gpuLayers;
  final GpuBackend preferredBackend;
  final bool enableCpuFallback;
  final bool enableMemoryAwareGuard;
  final bool reusePromptPrefix;
  final int streamBatchTokenThreshold;
  final int streamBatchByteThreshold;
  final double minP;

  /// Honestly disabled inside `llamadart 0.6.10`.
  final bool flashAttention;

  const EngineLoadConfig({
    this.engineType = EngineType.standard,
    this.speedProfile = SpeedProfile.balanced,
    this.contextSize = 1024,
    this.batchSize = 256,
    this.microBatchSize = 64,
    this.threads = 0,
    this.threadsBatch = 0,
    this.numberOfThreadsBatch = 0,
    this.gpuLayers = 0,
    this.preferredBackend = GpuBackend.cpu,
    this.enableCpuFallback = true,
    this.enableMemoryAwareGuard = true,
    this.reusePromptPrefix = true,
    this.streamBatchTokenThreshold = 1,
    this.streamBatchByteThreshold = 64,
    this.minP = 0.0,
    this.flashAttention = false,
  });

  EngineGenerationConfig toGenerationConfig() {
    return EngineGenerationConfig(
      speedProfile: speedProfile,
      reusePromptPrefix: reusePromptPrefix,
      streamBatchTokenThreshold: streamBatchTokenThreshold,
      streamBatchByteThreshold: streamBatchByteThreshold,
      minP: minP,
      topK: speedProfile.topK,
      topP: speedProfile.topP,
      flashAttention: false,
    );
  }
}

/// Normalized runtime metrics reported by an [InferenceEngine].
class EngineRuntimeStats {
  final EngineType engineType;
  final SpeedProfile speedProfile;
  final String backendName;
  final int resolvedGpuLayers;
  final int contextSize;
  final int batchSize;
  final int microBatchSize;
  final int threads;
  final int threadsBatch;
  final double loadMs;
  final double promptEvalMs;
  final double evalMs;
  final double sampleMs;
  final int promptEvalTokens;
  final int evalTokens;
  final int reusedGraphs;
  final double lastTtftMs;
  final double lastTokensPerSecond;
  final String lastFinishReason;
  final bool usedCpuFallback;

  const EngineRuntimeStats({
    this.engineType = EngineType.standard,
    this.speedProfile = SpeedProfile.balanced,
    this.backendName = 'unloaded',
    this.resolvedGpuLayers = 0,
    this.contextSize = 0,
    this.batchSize = 0,
    this.microBatchSize = 0,
    this.threads = 0,
    this.threadsBatch = 0,
    this.loadMs = 0,
    this.promptEvalMs = 0,
    this.evalMs = 0,
    this.sampleMs = 0,
    this.promptEvalTokens = 0,
    this.evalTokens = 0,
    this.reusedGraphs = 0,
    this.lastTtftMs = 0,
    this.lastTokensPerSecond = 0,
    this.lastFinishReason = '',
    this.usedCpuFallback = false,
  });

  double get promptTokensPerSecond =>
      promptEvalMs > 0 ? promptEvalTokens / (promptEvalMs / 1000.0) : 0;

  double get nativeEvalTokensPerSecond =>
      evalMs > 0 ? evalTokens / (evalMs / 1000.0) : 0;
}

/// Input parameters for a single unified generation request.
class GenerationRequest {
  final List<LlamaChatMessage> messages;
  final GenerationParams params;
  final List<String> stopSequences;

  const GenerationRequest({
    required this.messages,
    this.params = const GenerationParams(),
    this.stopSequences = const [],
  });
}

/// Single streamed output delta with optional terminal finish reason.
class GenerationChunk {
  final String text;
  final String? finishReason;

  const GenerationChunk({
    required this.text,
    this.finishReason,
  });
}

/// Explicit, honest stages reported while loading a local GGUF model.
enum LoadStage {
  idle,
  unloadingPrevious,
  inspecting,
  allocating,
  loadingWeights,
  fallingBackToCpu,
  warmingUp,
  ready,
  cancelled,
  failed,
}

/// Unified OwnMind inference engine contract implemented by both Standard and
/// Edge engine profiles.
abstract class InferenceEngine {
  EngineType get engineType;
  bool get isReady;
  String? get loadedModelPath;

  Future<void> initialize();
  Future<ModelInspectionResult> inspectModel(
    String path, {
    int? contextSize,
    int? deviceRamBytes,
  });
  Future<EngineRuntimeStats> loadModel(
    String path,
    EngineLoadConfig config, {
    void Function(LoadStage stage, String message)? onStageChanged,
    bool Function()? isCancelled,
    Duration? timeout,
  });
  Future<void> unloadModel();
  Stream<GenerationChunk> generate(GenerationRequest request);
  Future<void> cancel();
  Future<int> countTokens(String text);
  EngineCapabilities getCapabilities();
  Future<EngineRuntimeStats> getRuntimeStatistics();
  Future<void> dispose();
}
