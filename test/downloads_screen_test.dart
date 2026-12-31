import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:portable_ai_flutter/controllers/model_controller.dart';
import 'package:portable_ai_flutter/controllers/theme_controller.dart';
import 'package:portable_ai_flutter/models/ai_model_info.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/models/download_state.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/screens/downloads_screen.dart';
import 'package:portable_ai_flutter/services/chat_storage_service.dart';
import 'package:portable_ai_flutter/services/llm_service.dart';
import 'package:portable_ai_flutter/services/model_manager.dart';
import 'package:portable_ai_flutter/theme/app_theme.dart';

void main() {
  late Directory tempDir;
  late Directory hiveDir;

  setUp(() async {
    Get.testMode = true;
    tempDir = await Directory.systemTemp.createTemp('ownmind_dl_test_');
    hiveDir = await Directory.systemTemp.createTemp('ownmind_hive_test_');
    Hive.init(hiveDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(ChatModelAdapter());
      Hive.registerAdapter(MessageModelAdapter());
      Hive.registerAdapter(MessageRoleAdapter());
    }
    await Hive.openBox('settings');
    await Hive.openBox('models_meta');
    await Hive.openBox<ChatModel>('chats');
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await hiveDir.exists()) await hiveDir.delete(recursive: true);
  });

  AiModelInfo makeModel(String id, String name, String filename, int bytes) {
    return AiModelInfo(
      id: id,
      name: name,
      repoId: 'org/$id',
      filename: filename,
      url: 'https://huggingface.co/org/$id/resolve/main/$filename',
      sizeGb: bytes / (1024 * 1024 * 1024),
      sizeBytes: bytes,
      quant: 'Q4_K_M',
      minRamGb: 2,
      label: 'UNCENSORED',
      badge: 'UNDER 1GB',
      systemPrompt: '',
    );
  }

  Future<ModelManager> registerDeps() async {
    final storage = ChatStorageService();
    await storage.init();
    final manager = ModelManager(modelsDirOverride: tempDir.path);
    final llm = LlmService();
    Get.put<ChatStorageService>(storage, permanent: true);
    Get.put<ModelManager>(manager, permanent: true);
    Get.put<LlmService>(llm, permanent: true);
    Get.put<ThemeController>(ThemeController(), permanent: true);
    Get.put<ModelController>(ModelController(), permanent: true);
    return manager;
  }

  test('ModelManager scans & deletes partial downloads and manages history', () async {
    final manager = await registerDeps();
    final model = makeModel('tiny', 'Tiny Qwen 0.5B', 'tiny-qwen.gguf', 400000000);
    manager.catalog.add(model);

    final partFile = File('${tempDir.path}/tiny-qwen.gguf.part');
    final etagFile = File('${tempDir.path}/tiny-qwen.gguf.part.etag');
    await partFile.writeAsBytes(List<int>.filled(102400, 1));
    await etagFile.writeAsString('"abc123"');

    final partials = await manager.scanPartialDownloads();
    expect(partials.length, 1);
    expect(partials.first.filename, 'tiny-qwen.gguf');
    expect(partials.first.bytesDownloaded, 102400);
    expect(partials.first.canResume, isTrue);
    expect(partials.first.modelInfo?.name, 'Tiny Qwen 0.5B');

    manager.downloadHistory.add(
      DownloadState(
        filename: 'done.gguf',
        displayName: 'Done Model',
        totalBytes: 500000,
        receivedBytes: 500000,
        isActive: false,
        phase: DownloadPhase.completed,
      ),
    );
    expect(manager.downloadHistory.length, 1);
    manager.clearDownloadHistory();
    expect(manager.downloadHistory, isEmpty);

    await manager.deletePartialDownload('tiny-qwen.gguf');
    expect(await partFile.exists(), isFalse);
    expect(await etagFile.exists(), isFalse);
    expect(manager.partialDownloads, isEmpty);
  });

  testWidgets('DownloadsScreen renders empty state and active/paused/completed/failed items with filters',
      (WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final manager = (await tester.runAsync(registerDeps))!;

    // Empty state
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.light,
        home: const DownloadsScreen(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('No active downloads'), findsOneWidget);
    expect(find.text('Browse Models'), findsOneWidget);

    // Populate active, paused, completed, and failed entries
    final activeModel =
        makeModel('active-m', 'Active Qwen 0.6B', 'active-qwen.gguf', 400 * 1024 * 1024);
    final pausedModel =
        makeModel('paused-m', 'Paused Llama 1B', 'paused-llama.gguf', 800 * 1024 * 1024);
    manager.catalog.addAll([activeModel, pausedModel]);

    manager.activeDownloads['active-qwen.gguf'] = DownloadState(
      filename: 'active-qwen.gguf',
      displayName: activeModel.name,
      repoId: activeModel.repoId,
      quant: activeModel.quant,
      modelInfo: activeModel,
      totalBytes: 400 * 1024 * 1024,
      receivedBytes: 200 * 1024 * 1024,
      speedBytesPerSec: 12 * 1024 * 1024,
      phase: DownloadPhase.downloading,
    );
    manager.partialDownloads.add(
      PartialDownloadInfo(
        filename: 'paused-llama.gguf',
        bytesDownloaded: 200 * 1024 * 1024,
        totalBytes: 800 * 1024 * 1024,
        lastModified: DateTime.now(),
        modelInfo: pausedModel,
      ),
    );
    manager.downloadHistory.addAll([
      DownloadState(
        filename: 'done-gemma.gguf',
        displayName: 'Completed Gemma 1B',
        totalBytes: 700 * 1024 * 1024,
        receivedBytes: 700 * 1024 * 1024,
        isActive: false,
        phase: DownloadPhase.completed,
      ),
      DownloadState(
        filename: 'fail-phi.gguf',
        displayName: 'Failed Phi 3.5',
        totalBytes: 1000 * 1024 * 1024,
        receivedBytes: 10 * 1024 * 1024,
        isActive: false,
        phase: DownloadPhase.failed,
        errorMessage: 'HTTP 416',
      ),
    ]);
    manager.tick.value++;

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Downloading 1 model'), findsOneWidget);
    expect(find.text('Active Qwen 0.6B'), findsOneWidget);
    expect(find.text('Paused Llama 1B'), findsOneWidget);
    expect(find.text('Completed Gemma 1B'), findsOneWidget);
    expect(find.text('Failed Phi 3.5'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Pause all'), findsOneWidget);

    // Filter to Paused only
    await tester.tap(find.text('Paused'));
    await tester.pump();
    expect(find.text('Paused Llama 1B'), findsOneWidget);
    expect(find.text('Active Qwen 0.6B'), findsNothing);

    // Switch back to All and tap Pause all
    await tester.tap(find.text('All'));
    await tester.pump();
    await tester.tap(find.text('Pause all'));
    await tester.pump();
    expect(manager.activeDownloads, isEmpty);

    // Unmount widget cleanly so repeating animation controllers dispose.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
