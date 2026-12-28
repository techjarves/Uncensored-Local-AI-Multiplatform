import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:portable_ai_flutter/models/attachment_model.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/screens/knowledge_screen.dart';
import 'package:portable_ai_flutter/services/attachment_reader.dart';
import 'package:portable_ai_flutter/services/chat_storage_service.dart';
import 'package:portable_ai_flutter/services/knowledge_search.dart';
import 'package:portable_ai_flutter/services/knowledge_service.dart';
import 'package:portable_ai_flutter/widgets/attachment_chip.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('knowledge-test-');
  });

  tearDown(() => tempDir.delete(recursive: true));

  String write(String name, String text) {
    final file = File('${tempDir.path}/$name');
    file.writeAsStringSync(text);
    return file.path;
  }

  group('searchKnowledge', () {
    final filler = [
      for (var i = 0; i < 40; i++)
        '# Topic $i\n\nPlain words about gardens, rivers and weather $i.',
    ].join('\n\n');

    test('finds the passage and names its section', () {
      final path = write('guide.md.txt', '''
$filler

# Services

## Persistence

Programs that start with Windows are often registered as services.

## Removal

Use the sc command to delete one.
''');
      final found = searchKnowledge([
        path,
      ], 'How do programs register a Windows service?');
      expect(found.first.document, 'guide.md');
      expect(found.first.section, 'Services › Persistence');
      expect(found.first.text, startsWith('Programs that start'));
    });

    test('ignores a wish about the length of the answer', () {
      final path = write(
        'guide.txt',
        '# Tides\n\nThe moon causes tides.\n\n$filler',
      );
      final found = searchKnowledge([
        path,
      ], 'What causes the tides? Answer briefly in three short sentences.');
      expect(found.first.section, 'Tides');
    });

    test('returns nothing when the documents do not fit', () {
      final path = write('guide.txt', '$filler\n\nThe capital has a river.');
      expect(searchKnowledge([path], 'hello, how are you?'), isEmpty);
      expect(
        searchKnowledge([path], 'What is the capital of France?'),
        isEmpty,
      );
      expect(searchKnowledge([path], ''), isEmpty);
      expect(searchKnowledge([], 'rivers'), isEmpty);
    });

    test('searches several files, in any language', () {
      final paths = [
        write('a.txt', filler),
        write(
          'b.txt',
          'Обратная разработка изучает программы.\n\n– “Größe” zählt.',
        ),
      ];
      final russian = searchKnowledge(paths, 'Обратная разработка?');
      expect(russian.single.document, 'b');
      expect(russian.single.text, contains('программы'));
      expect(searchKnowledge(paths, 'Größe').single.document, 'b');
    });

    test('splits long text without breaking it', () {
      final line = [for (var i = 0; i < 3000; i++) 'wörd$i'].join(' ');
      final path = write('long.txt', line);
      final found = searchKnowledge([path], 'wörd1500').single;
      expect(utf8.encode(found.text).length, lessThan(1700));
      expect(found.text, contains('wörd1500'));
      expect(found.text, isNot(contains('\uFFFD')));
    });

    test('does not take comments in code for headings', () {
      final path = write('code.txt', '''
# Scripts

```sh
# comment
run zebra
```

```sh
# never closed
```python
# Still code
```

# Next

The quokka page.
''');
      expect(searchKnowledge([path], 'zebra').single.section, 'Scripts');
      expect(searchKnowledge([path], 'quokka').single.section, 'Next');
    });
  });

  group('KnowledgeService', () {
    late KnowledgeService service;

    setUp(() async {
      Hive.init('${tempDir.path}/hive');
      await Hive.openBox('settings');
      await Hive.openBox<ChatModel>('chats');
      Get.put(await ChatStorageService().init());
      service = Get.put(KnowledgeService());
    });

    tearDown(() async {
      Get.reset();
      await Hive.close();
    });

    Future<void> init() =>
        service.init(directory: Directory('${tempDir.path}/knowledge'));

    test('adds, replaces, finds and removes documents', () async {
      await init();
      final path = write('notes.md', 'The quokka lives on Rottnest Island.');
      await service.add(path);
      await service.add(path);
      expect(service.documents.single.name, 'notes.md');

      final found = await service.findPassages(
        'Where does the quokka live?',
        0,
      );
      expect(found.single.isPassage, isTrue);
      expect(found.single.name, 'notes.md');

      service.setEnabled(false);
      expect(await service.findPassages('quokka', 0), isEmpty);

      await service.remove(service.documents.single);
      expect(service.documents, isEmpty);
      expect(File(path).existsSync(), isTrue);
    });

    test('explains why a file can not be added', () async {
      await init();
      await expectLater(
        service.add(write('empty.txt', ' ')),
        throwsA(isA<AttachmentException>()),
      );
      expect(service.documents, isEmpty);
    });

    testWidgets('the library lists its documents', (tester) async {
      await tester.runAsync(() async {
        await init();
        await service.add(write('notes.md', 'text'));
      });
      await tester.pumpWidget(const GetMaterialApp(home: KnowledgeScreen()));
      expect(find.text('notes.md'), findsOneWidget);
      expect(find.text('1 KB'), findsOneWidget);
    });
  });

  test('passages are marked as references for the model', () {
    final passage = AttachmentModel(name: 'a › b', text: 'x', isPassage: true);
    final message = MessageModel(
      role: MessageRole.user,
      content: 'Why?',
      attachments: [passage],
    );
    expect(
      message.toLlamaMessage()['content'],
      '--- Reference: a › b ---\nx\n--- End of reference ---\n\nWhy?',
    );
    passage.usedLength = 0;
    expect(message.toLlamaMessage()['content'], 'Why?');
  });

  testWidgets('a passage opens when it is tapped', (tester) async {
    final passage = AttachmentModel(
      name: 'guide.md › Services',
      text: 'The whole passage.',
      isPassage: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AttachmentChip(attachment: passage)),
      ),
    );
    await tester.tap(find.text('guide.md › Services'));
    await tester.pumpAndSettle();
    expect(find.text('The whole passage.'), findsOneWidget);
  });
}
