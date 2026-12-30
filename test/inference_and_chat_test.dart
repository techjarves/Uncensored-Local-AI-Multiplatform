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
import 'package:portable_ai_flutter/services/llm_service.dart';
import 'package:portable_ai_flutter/services/log_service.dart';
import 'package:portable_ai_flutter/services/wakelock_service.dart';

class _ControlledEngine implements InferenceEngine {
  @override
  final EngineType engineType;
  bool _ready = false;
  bool failGpuOnce = false;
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
  Future<EngineRuntimeStats> loadModel(String path, EngineLoadConfig config) async {
    loadAttempts++;
    if (failGpuOnce && config.preferredBackend != GpuBackend.cpu) {
      failGpuOnce = false;
      throw Exception('Vulkan init failed');
    }
    _ready = true;
    return EngineRuntimeStats(
      engineType: engineType,
      backendName: config.preferredBackend.name,
      contextSize: config.contextSize,
      batchSize: config.batchSize,
      microBatchSize: config.microBatchSize,
      threads: config.threads,
    );
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request) async* {
    _cancelled = false;
    lastTemp = request.params.temp;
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
    Get.reset();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('sendMessage forwards temperature and blocks re-entrant sends', () async {
    chatCtrl.newChat();
    chatCtrl.updateTemperature(0.25);
    fakeEngine.delayPerToken = const Duration(milliseconds: 25);

    final f1 = chatCtrl.sendMessage('First');
    await Future.delayed(const Duration(milliseconds: 5));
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
}
