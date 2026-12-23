import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:portable_ai_flutter/services/model_manager.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');

  late Directory tempDir;
  late ModelManager manager;
  late File original;

  File inLibrary(String name) => File(p.join(manager.modelsDir, name));

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('portable-ai-import-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => tempDir.path,
    );
    Hive.init(tempDir.path);
    await Hive.openBox('models_meta');
    manager = await ModelManager().init();

    // Several read chunks, so cancelling part-way is possible.
    original = File(p.join(tempDir.path, 'my files', 'model.gguf'));
    await original.create(recursive: true);
    await original.writeAsBytes(List.generate(300000, (i) => i % 251));
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathProvider, null);
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('desktop import keeps the original file', () async {
    final progress = <double>[];
    await manager.importPickedFile(
      original.path,
      'model.gguf',
      isTemporaryCopy: false,
      onProgress: progress.add,
    );

    expect(await original.exists(), isTrue);
    expect(
      await inLibrary('model.gguf').readAsBytes(),
      await original.readAsBytes(),
    );
    expect(manager.downloadedModels, contains('model.gguf'));
    expect(progress.last, 1.0);
  });

  test('mobile import moves the temporary copy', () async {
    await manager.importPickedFile(
      original.path,
      'model.gguf',
      isTemporaryCopy: true,
    );

    expect(await original.exists(), isFalse);
    expect(await inLibrary('model.gguf').exists(), isTrue);
  });

  test('cancelling keeps the original and an existing model', () async {
    await inLibrary('model.gguf').writeAsString('existing');
    var checks = 0;

    await manager.importModel(
      original.path,
      checkCancelled: () => ++checks > 1,
    );

    expect(await original.exists(), isTrue);
    expect(await inLibrary('model.gguf').readAsString(), 'existing');
    expect(
      Directory(manager.modelsDir).listSync().map((f) => p.basename(f.path)),
      ['model.gguf'],
    );
  });

  test('importing a file already in the library leaves it intact', () async {
    final existing = inLibrary('model.gguf');
    await existing.writeAsString('existing');

    await manager.importModel(
      p.join(manager.modelsDir, '..', 'models', 'model.gguf'),
    );

    expect(await existing.readAsString(), 'existing');
  });
}
