import 'dart:io';
import 'dart:isolate';

import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/attachment_model.dart';
import 'attachment_reader.dart';
import 'chat_storage_service.dart';
import 'knowledge_search.dart';
import 'log_service.dart';

/// A document in the knowledge library, stored as the text read from it.
class KnowledgeDocument {
  final String path;
  final int bytes;

  const KnowledgeDocument({required this.path, required this.bytes});

  String get name => documentName(path);
}

/// Keeps documents on the device and finds the parts that fit a question.
class KnowledgeService extends GetxService {
  static const maxFileBytes = 200 * 1024 * 1024;

  final documents = <KnowledgeDocument>[].obs;
  final isEnabled = true.obs;

  late final Directory _directory;

  Future<KnowledgeService> init({Directory? directory}) async {
    _directory =
        directory ??
        Directory(
          p.join((await getApplicationDocumentsDirectory()).path, 'knowledge'),
        );
    await _directory.create(recursive: true);
    isEnabled.value = Get.find<ChatStorageService>().useKnowledge;
    await _refresh();
    return this;
  }

  void setEnabled(bool value) {
    isEnabled.value = value;
    Get.find<ChatStorageService>().useKnowledge = value;
  }

  /// Adds a text file or PDF, and replaces a document with the same name.
  ///
  /// Throws an [AttachmentException] when the file has no text to read.
  Future<void> add(String path, {String? name}) async {
    if (await File(path).length() > maxFileBytes) {
      throw const AttachmentException('The file is larger than 200 MB.');
    }
    final target = p.join(_directory.path, '${name ?? p.basename(path)}.txt');
    await _import(path, target);
    await _refresh();
  }

  // Static, so that the isolate is not sent this service.
  static Future<void> _import(String path, String target) => Isolate.run(() {
    final text = extractText(File(path).readAsBytesSync());
    // Written under another name first, so that a full disk can't leave half
    // a document behind.
    File('$target.part')
      ..writeAsStringSync(text)
      ..renameSync(target);
  });

  Future<void> remove(KnowledgeDocument document) async {
    await File(document.path).delete();
    await _refresh();
  }

  /// Finds passages for [question], fewer of them when [contextSize] is small.
  Future<List<AttachmentModel>> findPassages(
    String question,
    int contextSize,
  ) async {
    if (!isEnabled.value || documents.isEmpty) return const [];
    final count = contextSize >= 4096
        ? 3
        : contextSize >= 2048
        ? 2
        : 1;
    try {
      final passages = await _search(
        [for (final document in documents) document.path],
        question,
        count,
      );
      return [
        for (final passage in passages)
          AttachmentModel(
            name: [
              passage.document,
              if (passage.section.isNotEmpty) passage.section,
            ].join(' › '),
            text: passage.text,
            isPassage: true,
          ),
      ];
    } catch (e) {
      // The question can still be answered without the library.
      Get.find<LogService>().error(
        'Knowledge search failed: $e',
        source: 'Knowledge',
      );
      return const [];
    }
  }

  static Future<List<KnowledgePassage>> _search(
    List<String> paths,
    String question,
    int count,
  ) => Isolate.run(() => searchKnowledge(paths, question, count: count));

  Future<void> _refresh() async {
    final found = <KnowledgeDocument>[];
    await for (final file in _directory.list()) {
      if (file is File && file.path.endsWith('.txt')) {
        found.add(
          KnowledgeDocument(path: file.path, bytes: await file.length()),
        );
      }
    }
    found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    documents.value = found;
  }
}
