import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/attachment_model.dart';
import 'pdf_text.dart';

/// Explains to the user why a file can't be attached.
class AttachmentException implements Exception {
  final String message;

  const AttachmentException(this.message);

  @override
  String toString() => message;
}

const _maxFileBytes = 50 * 1024 * 1024;

/// More text than any context length can hold, so that chats stay small.
const maxAttachmentCharacters = 500000;

/// Reads the text of a PDF or of any plain text file, such as notes or code.
///
/// Throws an [AttachmentException] when the file has no text to read.
Future<AttachmentModel> readAttachment(String path, {String? name}) async {
  final file = File(path);
  if (await file.length() > _maxFileBytes) {
    throw const AttachmentException('The file is larger than 50 MB.');
  }

  final text = await Isolate.run(
    () => extractText(File(path).readAsBytesSync()),
  );
  return AttachmentModel(
    name: name ?? p.basename(path),
    text: text.substring(0, safeCut(text, maxAttachmentCharacters)),
    fullLength: text.length,
  );
}

/// Shortens [end] if needed, so that it does not split a character in [text].
int safeCut(String text, int end) {
  if (end >= text.length) return text.length;
  if (end > 0 && (text.codeUnitAt(end - 1) & 0xFC00) == 0xD800) return end - 1;
  return end;
}

/// Finds the text in the contents of a file.
String extractText(Uint8List bytes) {
  final String text;
  if (_startsWith(bytes, const [0x25, 0x50, 0x44, 0x46, 0x2D])) {
    try {
      text = readPdfText(bytes);
    } on PdfPasswordException {
      throw const AttachmentException('The PDF is protected by a password.');
    } on FormatException {
      throw const AttachmentException('The PDF is damaged.');
    }
  } else {
    text = decodeText(bytes).replaceAll('\r\n', '\n');
  }
  if (text.trim().isEmpty) {
    throw const AttachmentException(
      'No text was found. Scanned pages and pictures can\'t be read.',
    );
  }
  return text;
}

/// Decodes UTF-8, UTF-16 with a byte order mark, or else Latin-1.
String decodeText(Uint8List bytes) {
  if (_startsWith(bytes, const [0xFF, 0xFE])) {
    return _decodeUtf16(bytes, Endian.little);
  }
  if (_startsWith(bytes, const [0xFE, 0xFF])) {
    return _decodeUtf16(bytes, Endian.big);
  }
  // Text files don't have zero bytes, but almost all other files do.
  if (bytes.contains(0)) {
    throw const AttachmentException(
      'Only PDF and text files, such as notes or code, can be attached.',
    );
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

String _decodeUtf16(Uint8List bytes, Endian endian) {
  final data = ByteData.sublistView(bytes);
  return String.fromCharCodes([
    for (var i = 2; i + 1 < bytes.length; i += 2) data.getUint16(i, endian),
  ]);
}

bool _startsWith(Uint8List bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

/// Deletes the copy that the file picker makes on phones.
///
/// On desktop the picker returns the user's own file, which is left alone.
Future<void> deletePickerCopy(String? path) async {
  if (path == null || !(Platform.isAndroid || Platform.isIOS)) return;
  try {
    final cache = await getTemporaryDirectory();
    if (p.isWithin(cache.path, path)) await File(path).delete();
  } catch (_) {
    // The system clears its cache when space is needed.
  }
}
