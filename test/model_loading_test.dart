import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:llamadart/llamadart.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/services/chat_storage_service.dart';
import 'package:portable_ai_flutter/services/llm_service.dart';

/// An engine whose background isolate died while starting.
class _DeadBackend implements LlamaBackend {
  @override
  Future<String> getBackendName() => Completer<String>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('reports an engine that does not start', () async {
    await expectLater(
      LlmService.waitForEngine(
        _DeadBackend(),
        timeout: const Duration(milliseconds: 10),
      ),
      throwsA(
        predicate((e) => e.toString().contains('engine did not start')),
      ),
    );
  });

  group('with a damaged model file', () {
    late Directory dir;
    late LlmService llm;
    late String model;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('model-loading-test-');
      model = '${dir.path}/damaged.gguf';
      await File(model).writeAsString('GGUF${'x' * 100}');
      Hive.init(dir.path);
      if (!Hive.isAdapterRegistered(0)) {
        Hive.registerAdapter(ChatModelAdapter());
      }
      await Hive.openBox<ChatModel>('chats');
      await Hive.openBox('settings');
      Get.put<ChatStorageService>(await ChatStorageService().init());
      llm = LlmService();
    });

    tearDown(() async {
      Get.reset();
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('progress stops when loading fails', () async {
      await expectLater(llm.loadModel(model), throwsA(anything));
      await Future.delayed(const Duration(milliseconds: 700));
      expect(llm.loadingProgress.value, 0);
      expect(llm.isLoadingModel.value, isFalse);
    });

    test('a load that is replaced still ends', () async {
      final first = llm.loadModel(model).then((_) {}, onError: (_) {});
      await Future.delayed(const Duration(milliseconds: 20));
      final second = llm.loadModel(model);
      await expectLater(second, throwsA(anything));
      await first;
      expect(llm.isLoadingModel.value, isFalse);
    });

    test('unloading cancels a load', () async {
      final load = llm.loadModel(model).then((_) {}, onError: (_) {});
      await llm.unloadModel();
      await load;
      expect(llm.isLoadingModel.value, isFalse);
      expect(llm.isLoaded.value, isFalse);
    });
  });
}
