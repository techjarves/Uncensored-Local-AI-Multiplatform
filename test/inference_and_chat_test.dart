import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:llamadart/llamadart.dart';
import 'package:portable_ai_flutter/controllers/chat_controller.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/services/chat_storage_service.dart';
import 'package:portable_ai_flutter/services/inference/inference_engine.dart';
import 'package:portable_ai_flutter/services/inference/llamadart_engine.dart';
import 'package:portable_ai_flutter/services/llm_service.dart';
import 'package:portable_ai_flutter/services/log_service.dart';
import 'package:portable_ai_flutter/services/wakelock_service.dart';

class _ControlledEngine implements InferenceEngine {
  @override
  final EngineType engineType;
  bool _ready = false;
  bool failGpuOnce = false;
  bool simulateFallback = false;
  bool hangGeneration = false;
  Completer<void>? loadGate;
  Completer<void>? hangRelease;
  int loadAttempts = 0;
  double? lastTemp;
  bool _cancelled = false;
  List<String> tokensToEmit = ['Hello', ' ', 'OwnMind'];
  Duration delayPerToken = const Duration(milliseconds: 5);

  _ControlledEngine(this.engineType);

  @override
  bool get isReady => _ready;

  @override
  String? get loadedModelPath => _ready ? '/tmp/model.gguf' : null;

  @override
  Future<void> initialize() async {}

  @override
  Future<ModelInspectionResult> inspectModel(
    String path, {
    int? contextSize,
    int? deviceRamBytes,
  }) async {
    return ModelInspectionResult(
      path: path,
      isValidGguf: true,
      architecture: 'gemma2',
      fileSizeBytes: 1024,
      compatibility: ModelCompatibilityLabel.edgeCompatible,
    );
  }

  @override
  Future<EngineRuntimeStats> loadModel(
    String path,
    EngineLoadConfig config, {
    void Function(LoadStage stage, String message)? onStageChanged,
    bool Function()? isCancelled,
    Duration? timeout,
  }) async {
    loadAttempts++;
    onStageChanged?.call(LoadStage.allocating, 'Allocating runtime...');
    onStageChanged?.call(LoadStage.loadingWeights, 'Loading weights...');

    if (loadGate != null) {
      await loadGate!.future;
    }
    if (isCancelled?.call() == true) {
      onStageChanged?.call(LoadStage.cancelled, 'Load cancelled.');
      throw const ModelLoadCancelledException();
    }

    var usedFallback = false;
    if (simulateFallback) {
      usedFallback = true;
      onStageChanged?.call(
        LoadStage.fallingBackToCpu,
        'GPU load failed — retrying on CPU...',
      );
      onStageChanged?.call(LoadStage.loadingWeights, 'Loading weights (CPU)...');
    } else if (failGpuOnce && config.preferredBackend != GpuBackend.cpu) {
      failGpuOnce = false;
      throw Exception('Vulkan init failed');
    }

    onStageChanged?.call(LoadStage.warmingUp, 'Initializing context...');
    _ready = true;
    onStageChanged?.call(LoadStage.ready, 'Ready!');
    return EngineRuntimeStats(
      engineType: engineType,
      backendName: usedFallback ? 'cpu' : config.preferredBackend.name,
      contextSize: config.contextSize,
      batchSize: config.batchSize,
      microBatchSize: config.microBatchSize,
      threads: config.threads,
      usedCpuFallback: usedFallback,
    );
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request) async* {
    _cancelled = false;
    lastTemp = request.params.temp;
    if (hangGeneration) {
      hangRelease = Completer<void>();
      await hangRelease!.future;
      yield const GenerationChunk(text: '', finishReason: 'stop');
      return;
    }
    for (final t in tokensToEmit) {
      if (_cancelled) break;
      await Future.delayed(delayPerToken);
      if (_cancelled) break;
      yield GenerationChunk(text: t);
    }
    yield const GenerationChunk(text: '', finishReason: 'stop');
  }

  @override
  Future<void> cancel() async {
    _cancelled = true;
  }

  @override
  Future<int> countTokens(String text) async => text.length;

  @override
  EngineCapabilities getCapabilities() => EngineCapabilities.forEngine(engineType);

  @override
  Future<EngineRuntimeStats> getRuntimeStatistics() async =>
      EngineRuntimeStats(engineType: engineType, backendName: 'cpu');

  @override
  Future<void> unloadModel() async {
    _ready = false;
  }

  @override
  Future<void> dispose() => unloadModel();
}

void main() {
  late Directory tempDir;
  late File fakeModel;
  late _ControlledEngine fakeEngine;
  late LlmService llm;
  late ChatStorageService storage;
  late ChatController chatCtrl;

  setUp(() async {
    Get.testMode = true;
    tempDir = await Directory.systemTemp.createTemp('ownmind_chat_test_');
    fakeModel = File('${tempDir.path}/model.gguf');
    await fakeModel.writeAsBytes([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0]);

    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(ChatModelAdapter());
      Hive.registerAdapter(MessageModelAdapter());
      Hive.registerAdapter(MessageRoleAdapter());
    }
    await Hive.openBox<ChatModel>('chats');
    await Hive.openBox('settings');
    await Hive.openBox('models_meta');

    storage = Get.put<ChatStorageService>(ChatStorageService());
    await storage.init();

    fakeEngine = _ControlledEngine(EngineType.edge);
    llm = Get.put<LlmService>(LlmService(engineFactory: (_) => fakeEngine));
    await llm.init();
    await llm.loadModel(fakeModel.path, engineType: EngineType.edge);

    chatCtrl = Get.put<ChatController>(ChatController());
  });

  tearDown(() async {
    if (fakeEngine.hangRelease != null && !fakeEngine.hangRelease!.isCompleted) {
      fakeEngine.hangRelease!.complete();
    }
    if (fakeEngine.loadGate != null && !fakeEngine.loadGate!.isCompleted) {
      fakeEngine.loadGate!.complete();
    }
    Get.reset();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('sendMessage forwards temperature and blocks re-entrant sends', () async {
    chatCtrl.newChat();
    chatCtrl.updateTemperature(0.25);
    fakeEngine.delayPerToken = const Duration(milliseconds: 120);

    final f1 = chatCtrl.sendMessage('First');
    await Future.delayed(const Duration(milliseconds: 10));
    final f2 = chatCtrl.sendMessage('Duplicate');
    await Future.wait([f1, f2]);

    expect(fakeEngine.lastTemp, closeTo(0.25, 0.001));
    expect(chatCtrl.activeChat!.messages.length, 2); // 1 user + 1 assistant
    expect(chatCtrl.activeChat!.messages.last.content, 'Hello OwnMind');
  });

  test('deleteAllChats permanently clears Hive storage', () async {
    chatCtrl.newChat();
    await chatCtrl.sendMessage('Remember me');
    expect(storage.getAllChats().isNotEmpty, isTrue);

    await chatCtrl.deleteAllChats();
    expect(chatCtrl.chats, isEmpty);
    expect(chatCtrl.activeChatId.value, isNull);
    expect(storage.getAllChats(), isEmpty);
  });

  test('deleteChat during generation does not resurrect chat in Hive', () async {
    chatCtrl.newChat();
    final chatId = chatCtrl.activeChatId.value!;
    fakeEngine.tokensToEmit = ['a', 'b', 'c', 'd', 'e'];
    fakeEngine.delayPerToken = const Duration(milliseconds: 20);

    final genFuture = chatCtrl.sendMessage('Long reply');
    await Future.delayed(const Duration(milliseconds: 15));
    await chatCtrl.deleteChat(chatId);
    await genFuture;

    expect(storage.getChat(chatId), isNull);
    expect(chatCtrl.chats.any((c) => c.id == chatId), isFalse);
  });

  test('switchChat does not mutate globalSystemPrompt', () {
    chatCtrl.setGlobalSystemPrompt('GLOBAL_DEFAULT');
    chatCtrl.newChat();
    final firstChatId = chatCtrl.activeChatId.value!;
    chatCtrl.updateSystemPrompt('CUSTOM_FOR_CHAT_1');

    chatCtrl.newChat();
    expect(chatCtrl.activeChat!.systemPrompt, 'GLOBAL_DEFAULT');

    chatCtrl.switchChat(firstChatId);
    expect(chatCtrl.globalSystemPrompt.value, 'GLOBAL_DEFAULT');
    expect(chatCtrl.systemPrompt.value, 'CUSTOM_FOR_CHAT_1');
  });

  test('WakelockService reference counts concurrent holders', () async {
    final wake = WakelockService();
    await wake.enableForDownload(holder: 'dl:1');
    await wake.enableForInference(holder: 'llm');
    expect(wake.activeHolderCount, 2);
    expect(wake.isWakeLockActive.value, isTrue);

    await wake.disable(holder: 'dl:1');
    expect(wake.activeHolderCount, 1);
    expect(wake.isWakeLockActive.value, isTrue);

    await wake.disable(holder: 'llm');
    expect(wake.activeHolderCount, 0);
    expect(wake.isWakeLockActive.value, isFalse);
  });

  test('LogService.exportAll redacts absolute device paths', () {
    final logs = LogService();
    logs.error('Missing /data/user/0/com.portableai/files/models/gemma.gguf');
    final exported = logs.exportAll();
    expect(exported, contains('=== OwnMind Logs ==='));
    expect(exported, isNot(contains('/data/user/0/com.portableai')));
    expect(exported, contains('<path>/gemma.gguf'));
  });

  test('LlmService reports honest LoadStage transitions and indeterminate progress', () async {
    final recorded = <({LoadStage stage, bool indet, double progress})>[];
    final worker = ever<LoadStage>(llm.loadingStage, (stage) {
      recorded.add((
        stage: stage,
        indet: llm.isLoadingIndeterminate.value,
        progress: llm.loadingProgress.value,
      ));
    });
    addTearDown(worker.dispose);

    await llm.loadModel(fakeModel.path, engineType: EngineType.edge);

    final stages = recorded.map((e) => e.stage).toList();
    expect(stages, containsAllInOrder([
      LoadStage.inspecting,
      LoadStage.allocating,
      LoadStage.loadingWeights,
      LoadStage.warmingUp,
      LoadStage.ready,
    ]));

    for (final entry in recorded) {
      if (entry.stage != LoadStage.ready) {
        expect(entry.indet, isTrue, reason: 'stage=${entry.stage} must be indeterminate');
        expect(entry.progress, 0.0, reason: 'stage=${entry.stage} must not fake progress %');
      } else {
        expect(entry.indet, isFalse);
        expect(entry.progress, 1.0);
      }
    }
  });

  test('LlmService cancelLoading aborts active load and skips queued load', () async {
    await llm.unloadModel();
    fakeEngine.loadAttempts = 0;
    fakeEngine.loadGate = Completer<void>();

    final load1 = llm.loadModel(fakeModel.path, engineType: EngineType.edge);
    await Future.delayed(const Duration(milliseconds: 20));
    final load2 = llm.loadModel(fakeModel.path, engineType: EngineType.edge);

    llm.cancelLoading();
    fakeEngine.loadGate!.complete();
    await Future.wait([load1, load2]);

    expect(fakeEngine.loadAttempts, 1);
    expect(llm.isLoaded.value, isFalse);
    expect(llm.isLoadingModel.value, isFalse);
    expect(llm.loadingStage.value, LoadStage.cancelled);
  });

  test('LlmService unloadModel cancels active load cleanly', () async {
    await llm.unloadModel();
    fakeEngine.loadGate = Completer<void>();

    final loadFuture = llm.loadModel(fakeModel.path, engineType: EngineType.edge);
    await Future.delayed(const Duration(milliseconds: 20));

    final unloadFuture = llm.unloadModel();
    fakeEngine.loadGate!.complete();
    await Future.wait([loadFuture, unloadFuture]);

    expect(llm.isLoaded.value, isFalse);
    expect(llm.loadedModelPath.value, isEmpty);
    expect(llm.isLoadingModel.value, isFalse);
    expect(llm.loadingStage.value, LoadStage.idle);
  });

  test('LlmService stopGeneration honors expectedGenerationId and returns false on timeout', () async {
    fakeEngine.tokensToEmit = ['a', 'b', 'c', 'd', 'e'];
    fakeEngine.delayPerToken = const Duration(milliseconds: 25);

    final chunks = <String>[];
    final sub = llm.generateChatCompletionChunks(
      messages: [LlamaChatMessage.fromText(role: LlamaChatRole.user, text: 'hi')],
    ).listen((c) => chunks.add(c.text));

    await Future.delayed(const Duration(milliseconds: 10));
    final activeId = llm.activeGenerationId;
    expect(activeId, isNotNull);

    // Late cancel for a stale generation must NOT stop the active run.
    final staleResult = await llm.stopGeneration(expectedGenerationId: 'gen_stale_999');
    expect(staleResult, isTrue);
    expect(llm.activeGenerationId, activeId);
    expect(llm.isGenerating.value, isTrue);

    // Matching generation ID stops cleanly and returns true.
    final stopResult = await llm.stopGeneration(expectedGenerationId: activeId);
    expect(stopResult, isTrue);
    await sub.cancel();
    expect(llm.isGenerating.value, isFalse);

    // Hung stream causes stopGeneration to return false after timeout.
    fakeEngine.hangGeneration = true;
    final hungSub = llm.generateChatCompletionChunks(
      messages: [LlamaChatMessage.fromText(role: LlamaChatRole.user, text: 'hang')],
    ).listen((_) {});
    await Future.delayed(const Duration(milliseconds: 10));
    final timedOut = await llm.stopGeneration();
    expect(timedOut, isFalse);

    fakeEngine.hangRelease?.complete();
    fakeEngine.hangGeneration = false;
    await hungSub.cancel();
  });

  test('LlmService emits fallingBackToCpu stage and sets usedCpuFallback', () async {
    final stages = <LoadStage>[];
    final worker = ever<LoadStage>(llm.loadingStage, stages.add);
    addTearDown(worker.dispose);

    fakeEngine.simulateFallback = true;
    await llm.loadModel(fakeModel.path, engineType: EngineType.standard);

    expect(stages, contains(LoadStage.fallingBackToCpu));
    expect(llm.usedCpuFallback.value, isTrue);
    expect(llm.runtimeStats.value.usedCpuFallback, isTrue);
  });

  test('LlamaDartInferenceEngine.buildModelParams clamps Edge vs Standard and forces CPU on Edge', () {
    final edgeEngine = LlamaDartInferenceEngine(engineType: EngineType.edge);
    final clampedEdge = edgeEngine.buildModelParams(
      const EngineLoadConfig(
        engineType: EngineType.edge,
        preferredBackend: GpuBackend.vulkan,
        gpuLayers: 32,
        contextSize: 999999,
        batchSize: 4,
        microBatchSize: 2,
      ),
      forceCpu: false,
    );
    expect(clampedEdge.preferredBackend, GpuBackend.cpu);
    expect(clampedEdge.gpuLayers, 0);
    expect(clampedEdge.contextSize, 16384);
    expect(clampedEdge.batchSize, 16);
    expect(clampedEdge.microBatchSize, 8);

    final defaultEdge = edgeEngine.buildModelParams(
      const EngineLoadConfig(
        engineType: EngineType.edge,
        preferredBackend: GpuBackend.opencl,
        gpuLayers: 16,
        contextSize: 0,
        batchSize: 0,
        microBatchSize: 0,
      ),
      forceCpu: false,
    );
    expect(defaultEdge.preferredBackend, GpuBackend.cpu);
    expect(defaultEdge.gpuLayers, 0);
    expect(defaultEdge.contextSize, 512);
    expect(defaultEdge.batchSize, 128);
    expect(defaultEdge.microBatchSize, 32);

    final stdEngine = LlamaDartInferenceEngine(engineType: EngineType.standard);
    final stdGpu = stdEngine.buildModelParams(
      const EngineLoadConfig(
        engineType: EngineType.standard,
        preferredBackend: GpuBackend.vulkan,
        gpuLayers: 20,
        contextSize: 512,
        batchSize: 1024,
        microBatchSize: 512,
      ),
      forceCpu: false,
    );
    expect(stdGpu.preferredBackend, GpuBackend.vulkan);
    expect(stdGpu.gpuLayers, 20);
    expect(stdGpu.contextSize, 512);
    expect(stdGpu.batchSize, 512); // clamped to ctx
    expect(stdGpu.microBatchSize, 512); // clamped to batch

    final stdForcedCpu = stdEngine.buildModelParams(
      const EngineLoadConfig(
        engineType: EngineType.standard,
        preferredBackend: GpuBackend.vulkan,
        gpuLayers: 20,
      ),
      forceCpu: true,
    );
    expect(stdForcedCpu.preferredBackend, GpuBackend.cpu);
    expect(stdForcedCpu.gpuLayers, 0);
  });
}
