import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Reads the longest context a GGUF model was trained for.
///
/// Only the start of the file is read, so this is fast even for large models.
/// Returns null when the file is not a GGUF or does not say.
Future<int?> readGgufContextLength(String path) async {
  RandomAccessFile? file;
  try {
    file = await File(path).open();
    final reader = _GgufReader(file);
    if (await reader.uint32() != _ggufMagic) return null;
    final version = await reader.uint32();
    if (version < 2) return null;
    await reader.uint64(); // tensor count
    final entries = await reader.uint64();

    for (var i = 0; i < entries; i++) {
      final key = await reader.string();
      final type = await reader.uint32();
      // Tokenizer data follows the model settings and can be very large.
      if (key.startsWith('tokenizer.')) return null;
      if (key.endsWith('.context_length')) {
        final length = switch (type) {
          4 || 5 => await reader.uint32(),
          10 || 11 => await reader.uint64(),
          _ => 0,
        };
        return length > 0 ? length : null;
      }
      await reader.skipValue(type);
    }
  } catch (_) {
    // A damaged header is reported by the engine when the model loads.
  } finally {
    await file?.close();
  }
  return null;
}

const _ggufMagic = 0x46554747; // "GGUF", little-endian

class _GgufReader {
  static const _maxStringBytes = 16 * 1024 * 1024;

  final RandomAccessFile _file;

  _GgufReader(this._file);

  Future<ByteData> _bytes(int count) async {
    final bytes = await _file.read(count);
    if (bytes.length < count) throw const FormatException('Unexpected end');
    return ByteData.sublistView(bytes);
  }

  Future<int> uint32() async => (await _bytes(4)).getUint32(0, Endian.little);

  Future<int> uint64() async => (await _bytes(8)).getInt64(0, Endian.little);

  Future<String> string() async {
    final length = await uint64();
    if (length < 0 || length > _maxStringBytes) {
      throw const FormatException('Bad string length');
    }
    final data = await _bytes(length);
    return utf8.decode(Uint8List.sublistView(data), allowMalformed: true);
  }

  Future<void> _skip(int count) async {
    if (count < 0) throw const FormatException('Bad length');
    await _file.setPosition(await _file.position() + count);
  }

  Future<void> skipValue(int type) async {
    if (type == 8) return _skip(await uint64());
    if (type != 9) return _skip(_sizeOf(type));

    final itemType = await uint32();
    final count = await uint64();
    if (itemType != 8) return _skip(_sizeOf(itemType) * count);
    for (var i = 0; i < count; i++) {
      await _skip(await uint64());
    }
  }

  int _sizeOf(int type) => switch (type) {
    0 || 1 || 7 => 1,
    2 || 3 => 2,
    4 || 5 || 6 => 4,
    10 || 11 || 12 => 8,
    _ => throw const FormatException('Unknown value type'),
  };
}
