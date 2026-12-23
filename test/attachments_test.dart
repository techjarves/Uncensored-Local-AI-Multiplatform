import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:pdfium_flutter/pdfium_flutter.dart';
import 'package:portable_ai_flutter/models/attachment_model.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/services/attachment_fitter.dart';
import 'package:portable_ai_flutter/services/attachment_reader.dart';
import 'package:portable_ai_flutter/widgets/attachment_chip.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('attachments-test-');
  });

  tearDown(() => tempDir.delete(recursive: true));

  Matcher failsWith(String message) => throwsA(
    isA<AttachmentException>().having(
      (e) => e.message,
      'message',
      contains(message),
    ),
  );

  group('readAttachment', () {
    Future<AttachmentModel> read(String name, List<int> bytes) async {
      final file = File('${tempDir.path}/$name');
      await file.writeAsBytes(bytes);
      return readAttachment(file.path);
    }

    test('reads text in any language', () async {
      final file = await read('notes.md', utf8.encode('# مرحبا\r\nHéllo 🙂'));
      expect(file.name, 'notes.md');
      expect(file.text, '# مرحبا\nHéllo 🙂');
      expect(file.isComplete, isTrue);
    });

    test('drops the byte order mark', () async {
      final file = await read('a.txt', [0xEF, 0xBB, 0xBF, 0x68, 0x69]);
      expect(file.text, 'hi');
    });

    test('reads UTF-16 and Latin-1', () async {
      expect((await read('a.txt', [0xFF, 0xFE, 0x68, 0, 0x69, 0])).text, 'hi');
      expect((await read('b.txt', [0xFE, 0xFF, 0, 0x68, 0, 0x69])).text, 'hi');
      expect((await read('c.txt', [0x63, 0x61, 0x66, 0xE9])).text, 'café');
    });

    test('explains why a file can not be attached', () async {
      await expectLater(
        read('a.png', [0x89, 0x50, 0, 0, 1]),
        failsWith('Only PDF'),
      );
      await expectLater(read('empty.txt', []), failsWith('No text'));
    });

    test('keeps the start of a very long file', () async {
      final file = await read(
        'log.txt',
        utf8.encode('a' * (maxAttachmentCharacters * 2)),
      );
      expect(file.text.length, maxAttachmentCharacters);
      expect(file.usedPercent, 50);
    });
  });

  group('extractText from a PDF', () {
    // Tests have to say where the library is, and only for this isolate.
    setUpAll(() {
      final library = Directory('build/native_assets')
          .listSync(recursive: true)
          .whereType<File>()
          .firstWhere((file) => p.basename(file.path).contains('pdfium'));
      loadPdfium(modulePath: library.absolute.path);
    });

    test('reads the pages in order', () {
      expect(
        extractText(_pdf(['First page', 'Second page'])),
        'First page\n\nSecond page',
      );
    });

    test('explains why a PDF can not be attached', () {
      expect(() => extractText(_pdf([''])), failsWith('No text'));
      expect(
        () => extractText(utf8.encode('%PDF-1.4 nothing')),
        failsWith('damaged'),
      );
    });
  });

  group('fitAttachments', () {
    // One token for each character makes the numbers easy to follow.
    Future<int> countTokens(String text) async => text.length;

    MessageModel message(
      String text, [
      List<AttachmentModel> files = const [],
    ]) =>
        MessageModel(role: MessageRole.user, content: text, attachments: files);

    Future<int> fit(List<MessageModel> messages, int contextSize) async {
      await fitAttachments(
        messages,
        systemPrompt: 'Be brief.',
        contextSize: contextSize,
        countTokens: countTokens,
      );
      return messages
          .map((m) => m.toLlamaMessage()['content']!.length)
          .reduce((a, b) => a + b);
    }

    AttachmentModel lines(String name, int count) =>
        AttachmentModel(name: name, text: 'line of text\n' * count);

    test('keeps files that fit whole', () async {
      final file = lines('a.txt', 10);
      await fit([
        message('Hi', [file]),
      ], 4096);
      expect(file.isComplete, isTrue);
    });

    test('cuts a long file at a line and leaves room for a reply', () async {
      final file = lines('a.txt', 1000);
      final used = await fit([
        message('Hi', [file]),
      ], 4096);
      expect(used, lessThan(4096 - 1024));
      expect(used, greaterThan(2500));
      expect(file.text.substring(0, file.usedLength), endsWith('text'));
      expect(
        message('Hi', [file]).toLlamaMessage()['content'],
        contains('Only the first ${file.usedPercent}% of this file fits'),
      );
    });

    test('keeps a small file whole next to a long one', () async {
      final long = lines('long.txt', 1000);
      final small = lines('small.txt', 10);
      await fit([
        message('Hi', [long]),
        message('And this?', [small]),
      ], 4096);
      expect(small.isComplete, isTrue);
      expect(long.usedPercent, inInclusiveRange(1, 99));
    });

    test('uses more of a file when the context gets longer', () async {
      final file = lines('a.txt', 1000);
      final messages = [
        message('Hi', [file]),
      ];
      await fit(messages, 2048);
      final before = file.usedLength;
      await fit(messages, 32768);
      expect(file.usedLength, greaterThan(before));
      expect(file.isComplete, isTrue);
    });

    test('leaves the text out when there is no room', () async {
      final file = lines('a.txt', 1000);
      await fit([
        message('x' * 2000, [file]),
      ], 2048);
      expect(file.usedLength, 0);
      expect(file.toPrompt(), contains('no room'));
    });
  });

  test('messages keep their files, and older messages have none', () async {
    Hive.init(tempDir.path);
    Hive
      ..registerAdapter(ChatModelAdapter())
      ..registerAdapter(MessageRoleAdapter())
      ..registerAdapter(_OldMessageAdapter());
    var box = await Hive.openBox<ChatModel>('chats');
    await box.put(
      'old',
      ChatModel(
        id: 'old',
        messages: [MessageModel(role: MessageRole.user, content: 'Hi')],
      ),
    );
    await box.close();

    Hive
      ..registerAdapter(MessageModelAdapter(), override: true)
      ..registerAdapter(AttachmentModelAdapter());
    box = await Hive.openBox<ChatModel>('chats');
    expect(box.get('old')!.messages.single.content, 'Hi');
    expect(box.get('old')!.messages.single.attachments, isEmpty);

    final chat = ChatModel(
      id: 'new',
      messages: [
        MessageModel(
          role: MessageRole.user,
          content: '',
          attachments: [
            AttachmentModel(name: 'a.txt', text: 'hello', usedLength: 2),
          ],
        ),
      ],
    )..autoTitle();
    await box.put('new', chat);
    await box.close();
    box = await Hive.openBox<ChatModel>('chats');
    final file = box.get('new')!.messages.single.attachments.single;
    expect(file.text, 'hello');
    expect(file.usedPercent, 40);
    expect(box.get('new')!.title, 'a.txt');
    await Hive.close();
  });

  testWidgets('a chip says when only a part was used', (tester) async {
    final file = AttachmentModel(
      name: 'report.pdf',
      text: 'x' * 100,
      usedLength: 40,
    );
    var removed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            AttachmentChip(attachment: file),
            AttachmentChip(attachment: file, onRemove: () => removed = true),
          ],
        ),
      ),
    );
    expect(find.text('report.pdf'), findsNWidgets(2));
    expect(find.text('Too long, first 40% used'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove'));
    expect(removed, isTrue);
  });
}

/// Writes messages the way the app did before they could have files.
class _OldMessageAdapter extends TypeAdapter<MessageModel> {
  @override
  final int typeId = 2;

  @override
  MessageModel read(BinaryReader reader) => throw UnimplementedError();

  @override
  void write(BinaryWriter writer, MessageModel obj) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(obj.role)
      ..writeByte(1)
      ..write(obj.content)
      ..writeByte(2)
      ..write(obj.timestamp)
      ..writeByte(3)
      ..write(obj.imageBase64)
      ..writeByte(4)
      ..write(obj.imageMimeType);
  }
}

/// Builds a PDF with one line of text on each page.
Uint8List _pdf(List<String> pages) {
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count ${pages.length} /Kids ['
        '${[for (var i = 0; i < pages.length; i++) '${4 + i * 2} 0 R'].join(' ')}'
        '] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    for (final (i, text) in pages.indexed) ...[
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] '
          '/Resources << /Font << /F1 3 0 R >> >> /Contents ${5 + i * 2} 0 R >>',
      () {
        final content = 'BT /F1 18 Tf 20 100 Td ($text) Tj ET';
        return '<< /Length ${content.length} >>\nstream\n$content\nendstream';
      }(),
    ],
  ];
  final out = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final (i, object) in objects.indexed) {
    offsets.add(out.length);
    out.write('${i + 1} 0 obj\n$object\nendobj\n');
  }
  final xref = out.length;
  out.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    out.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  out.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return latin1.encode(out.toString());
}
