import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/screens/settings_screen.dart';
import 'package:portable_ai_flutter/services/chat_storage_service.dart';
import 'package:portable_ai_flutter/services/gguf_metadata.dart';
import 'package:portable_ai_flutter/services/llm_service.dart';

void main() {
  late Directory tempDir;
  late ChatStorageService storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('context-length-test-');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ChatModelAdapter());
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(MessageRoleAdapter());
    }
    if (!Hive.isAdapterRegistered(2)) {
      Hive.registerAdapter(MessageModelAdapter());
    }
    await Hive.openBox<ChatModel>('chats');
    await Hive.openBox('settings', bytes: Uint8List(0));
    storage = await ChatStorageService().init();
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  group('resolveContextLength', () {
    test('uses the automatic length when nothing is chosen', () {
      expect(
        LlmService.resolveContextLength(0),
        LlmService.automaticContextLength,
      );
    });

    test('uses the chosen length', () {
      expect(LlmService.resolveContextLength(16384), 16384);
      expect(LlmService.resolveContextLength(8192, modelLimit: 131072), 8192);
    });

    test('does not go past the limit of the model', () {
      expect(LlmService.resolveContextLength(32768, modelLimit: 8192), 8192);
      expect(LlmService.resolveContextLength(0, modelLimit: 1024), 1024);
    });
  });

  group('readGgufContextLength', () {
    Future<int?> read(List<int> bytes) async {
      final file = File('${tempDir.path}/model.gguf');
      await file.writeAsBytes(bytes);
      return readGgufContextLength(file.path);
    }

    test('finds the length after other kinds of values', () async {
      final gguf = _Gguf()
        ..string('general.architecture', 'gemma2')
        ..strings('general.tags', ['chat', 'uncensored'])
        ..uint32s('general.numbers', [1, 2, 3])
        ..uint32('gemma2.context_length', 8192);
      expect(await read(gguf.build()), 8192);
    });

    test('returns null when the model does not say', () async {
      final gguf = _Gguf()..string('general.architecture', 'llama');
      expect(await read(gguf.build()), isNull);
    });

    test('returns null for damaged or unrelated files', () async {
      final gguf = (_Gguf()..uint32('llama.context_length', 4096)).build();
      expect(await read(gguf.sublist(0, gguf.length - 6)), isNull);
      expect(await read(utf8.encode('not a model')), isNull);
      expect(await read(const []), isNull);
      expect(
        await readGgufContextLength('${tempDir.path}/missing.gguf'),
        isNull,
      );
    });
  });

  test('the choice is saved', () {
    expect(storage.contextLength, 0);
    storage.contextLength = 8192;
    expect(storage.contextLength, 8192);
  });

  testWidgets('choosing a length saves it and offers a reload', (tester) async {
    final llm = Get.put(LlmService());
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: ContextLengthSetting(storage: storage)),
      ),
    );

    await tester.tap(find.text('8192'));
    await tester.pump();
    expect(storage.contextLength, 8192);
    expect(find.text('Reload model'), findsNothing);

    llm.isLoaded.value = true;
    llm.contextTokens.value = 4096;
    await tester.pump();
    expect(find.text('Loaded model is using 4096 tokens.'), findsOneWidget);
    expect(find.text('Reload model'), findsOneWidget);

    llm.loadedContextSetting.value = 8192;
    await tester.pump();
    expect(find.text('Reload model'), findsNothing);
  });
}

/// Builds the header of a GGUF file.
class _Gguf {
  final _entries = BytesBuilder();
  int _count = 0;

  Uint8List _u32(int value) =>
      (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();

  Uint8List _u64(int value) =>
      (ByteData(8)..setUint64(0, value, Endian.little)).buffer.asUint8List();

  List<int> _text(String value) {
    final bytes = utf8.encode(value);
    return [..._u64(bytes.length), ...bytes];
  }

  void _entry(String key, int type, List<int> value) {
    _count++;
    _entries.add([..._text(key), ..._u32(type), ...value]);
  }

  void string(String key, String value) => _entry(key, 8, _text(value));

  void uint32(String key, int value) => _entry(key, 4, _u32(value));

  void uint32s(String key, List<int> values) => _entry(key, 9, [
    ..._u32(4),
    ..._u64(values.length),
    for (final value in values) ..._u32(value),
  ]);

  void strings(String key, List<String> values) => _entry(key, 9, [
    ..._u32(8),
    ..._u64(values.length),
    for (final value in values) ..._text(value),
  ]);

  List<int> build() => [
    ...utf8.encode('GGUF'),
    ..._u32(3),
    ..._u64(0),
    ..._u64(_count),
    ..._entries.toBytes(),
  ];
}
