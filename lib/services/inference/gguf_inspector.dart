import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'inference_engine.dart';

/// Pure-Dart pre-load GGUF binary header parser.
///
/// Reads magic, version, metadata KV pairs, and (optionally) tensor headers
/// sequentially via a buffered [RandomAccessFile] inside [Isolate.run] without
/// mapping or loading model weights into RAM or stalling the UI isolate.
class GgufInspector {
  static const int ggufMagic = 0x46554747; // 'GGUF' little-endian
  static const int _maxStringLen = 1024 * 1024; // 1 MB guard against corrupt files
  static const int _maxKvEntries = 4096;
  static const int _maxTensorEntriesToScan = 8192;
  static const int _bufferSize = 256 * 1024; // 256 KB read-ahead buffer

  /// Lightweight magic-byte check used after downloads/imports.
  static Future<bool> hasValidMagic(String path) async {
    final file = File(path);
    if (!await file.exists()) return false;
    final raf = await file.open(mode: FileMode.read);
    try {
      final len = await raf.length();
      if (len < 4) return false;
      final bytes = await raf.read(4);
      if (bytes.length < 4) return false;
      final bd = ByteData.sublistView(bytes);
      return bd.getUint32(0, Endian.little) == ggufMagic;
    } catch (_) {
      return false;
    } finally {
      await raf.close();
    }
  }

  /// Inspect a GGUF file header without loading weights into native memory.
  /// Runs in a background isolate with a 256 KB buffered reader so large
  /// tokenizer arrays are skipped in milliseconds without blocking UI frames.
  static Future<ModelInspectionResult> inspect(
    String path, {
    EngineType engineType = EngineType.standard,
    int contextSize = 1024,
    int? deviceRamBytes,
  }) {
    return Isolate.run(
      () => _inspectSync(
        path,
        engineType: engineType,
        contextSize: contextSize,
        deviceRamBytes: deviceRamBytes,
      ),
    );
  }

  static ModelInspectionResult _inspectSync(
    String path, {
    required EngineType engineType,
    required int contextSize,
    required int? deviceRamBytes,
  }) {
    final file = File(path);
    if (!file.existsSync()) {
      return ModelInspectionResult(
        path: path,
        isValidGguf: false,
        compatibility: ModelCompatibilityLabel.unknown,
        compatibilityNote: 'Model file not found on disk.',
        error: 'File not found',
      );
    }

    final fileSizeBytes = file.lengthSync();
    if (fileSizeBytes < 24) {
      return ModelInspectionResult(
        path: path,
        isValidGguf: false,
        fileSizeBytes: fileSizeBytes,
        compatibility: ModelCompatibilityLabel.unsupported,
        compatibilityNote: 'File is too small to be a valid GGUF model.',
        error: 'Truncated GGUF header',
      );
    }

    final raf = file.openSync(mode: FileMode.read);
    try {
      final reader = _BufferedGgufReader(raf, fileSizeBytes, _bufferSize);
      final magic = reader.readUint32();
      if (magic != ggufMagic) {
        return ModelInspectionResult(
          path: path,
          isValidGguf: false,
          fileSizeBytes: fileSizeBytes,
          compatibility: ModelCompatibilityLabel.unsupported,
          compatibilityNote: 'Invalid file signature (expected GGUF header).',
          error: 'Invalid GGUF magic bytes',
        );
      }

      final version = reader.readUint32();
      if (version < 2 || version > 3) {
        return ModelInspectionResult(
          path: path,
          isValidGguf: false,
          ggufVersion: version,
          fileSizeBytes: fileSizeBytes,
          compatibility: ModelCompatibilityLabel.unsupported,
          compatibilityNote: 'Unsupported GGUF version ($version). Expected v2 or v3.',
          error: 'Unsupported GGUF version',
        );
      }

      final tensorCount = reader.readUint64();
      final metadataCount = reader.readUint64();
      if (tensorCount < 0 || metadataCount < 0) {
        return ModelInspectionResult(
          path: path,
          isValidGguf: false,
          ggufVersion: version,
          fileSizeBytes: fileSizeBytes,
          compatibility: ModelCompatibilityLabel.unsupported,
          compatibilityNote: 'Invalid negative/overflowed GGUF header counts.',
          error: 'Invalid GGUF header counts',
        );
      }

      String? architecture;
      String? modelName;
      int? fileType;
      int? blockCount;
      int? contextLength;
      int? embeddingLength;
      int? expertCount;
      int? expertUsedCount;
      int? headCount;
      bool hasChatTemplate = false;

      final kvToRead = metadataCount.clamp(0, _maxKvEntries);
      bool truncatedMetadata = metadataCount > _maxKvEntries;
      for (int i = 0; i < kvToRead; i++) {
        if (reader.remaining < 12) {
          truncatedMetadata = true;
          break;
        }
        final key = reader.readString();
        final type = reader.readUint32();
        final value = reader.readValue(type);

        if (key == 'general.architecture' && value is String) {
          architecture = value;
        } else if (key == 'general.name' && value is String) {
          modelName = value;
        } else if (key == 'general.file_type' && value is int) {
          fileType = value;
        } else if (key == 'tokenizer.chat_template' && value is String) {
          hasChatTemplate = value.isNotEmpty;
        } else if (key.endsWith('.block_count') && value is int) {
          blockCount = value;
        } else if (key.endsWith('.context_length') && value is int) {
          contextLength = value;
        } else if (key.endsWith('.embedding_length') && value is int) {
          embeddingLength = value;
        } else if (key.endsWith('.expert_count') && value is int) {
          expertCount = value;
        } else if (key.endsWith('.expert_used_count') && value is int) {
          expertUsedCount = value;
        } else if (key.endsWith('.attention.head_count') && value is int) {
          headCount = value;
        }
      }

      // Scan tensor info headers to detect MoE *_exps.weight tensors and byte split.
      int moeTensorCount = 0;
      int estimatedExpertBytes = 0;
      int totalTensorBytes = 0;
      if (!truncatedMetadata && tensorCount > 0 && tensorCount <= _maxTensorEntriesToScan) {
        for (int i = 0; i < tensorCount; i++) {
          if (reader.remaining < 16) break;
          final tensorName = reader.readString();
          final nDims = reader.readUint32();
          if (nDims > 8) break;
          int elements = 1;
          for (int d = 0; d < nDims; d++) {
            final dim = reader.readUint64();
            if (dim <= 0) {
              elements = 0;
            } else if (elements > 0) {
              elements = (elements > 0x7FFFFFFFFFFFFFFF ~/ dim) ? 0 : elements * dim;
            }
          }
          final ggmlType = reader.readUint32();
          reader.readUint64(); // offset
          final bytes = _estimateTensorBytes(elements, ggmlType);
          totalTensorBytes += bytes;
          if (tensorName.contains('_exps.weight') || tensorName.contains('_exps.')) {
            moeTensorCount++;
            estimatedExpertBytes += bytes;
          }
        }
      }

      final isMoe = (expertCount ?? 0) > 1 || moeTensorCount > 0;
      final effectiveExpertBytes =
          estimatedExpertBytes > 0 ? estimatedExpertBytes : 0;
      final baseWeightsBytes =
          totalTensorBytes > 0 ? totalTensorBytes : fileSizeBytes;
      final estimatedResidentBytes =
          (baseWeightsBytes - effectiveExpertBytes).clamp(0, fileSizeBytes);

      final layers = blockCount ?? 32;
      final embd = embeddingLength ?? 2048;
      // Approximate fp16 KV cache: 2 (K+V) * layers * ctx * embd * 2 bytes.
      // Assumes conservative ratio when GQA head_count_kv isn't parsed separately.
      final kvScale = (isMoe || (headCount ?? 0) >= 16) ? 0.5 : 1.0;
      final estimatedKvCacheBytes =
          (2 * layers * contextSize * embd * 2 * kvScale).round();

      // Compute scratch + runtime overhead heuristic (not equal to raw file size!).
      final scratchOverheadBytes =
          engineType == EngineType.edge ? 192 * 1024 * 1024 : 384 * 1024 * 1024;
      final estimatedMinRamBytes =
          fileSizeBytes + estimatedKvCacheBytes + scratchOverheadBytes;

      final quantLabel = _quantLabelFromFileType(fileType);
      final (compat, note) = _classifyCompatibility(
        engineType: engineType,
        architecture: architecture,
        fileSizeBytes: fileSizeBytes,
        isMoe: isMoe,
        estimatedMinRamBytes: estimatedMinRamBytes,
        deviceRamBytes: deviceRamBytes,
        quantLabel: quantLabel,
      );

      return ModelInspectionResult(
        path: path,
        isValidGguf: true,
        ggufVersion: version,
        fileSizeBytes: fileSizeBytes,
        tensorCount: tensorCount,
        metadataCount: metadataCount,
        architecture: architecture,
        modelName: modelName,
        fileType: fileType,
        quantizationLabel: quantLabel,
        blockCount: blockCount,
        contextLength: contextLength,
        embeddingLength: embeddingLength,
        expertCount: expertCount,
        expertUsedCount: expertUsedCount,
        headCount: headCount,
        hasChatTemplate: hasChatTemplate,
        isMoe: isMoe,
        moeExpertTensorCount: moeTensorCount,
        estimatedExpertBytes: effectiveExpertBytes,
        estimatedResidentBytes: estimatedResidentBytes,
        estimatedKvCacheBytes: estimatedKvCacheBytes,
        estimatedMinRamBytes: estimatedMinRamBytes,
        compatibility: compat,
        compatibilityNote: note,
      );
    } catch (e) {
      return ModelInspectionResult(
        path: path,
        isValidGguf: false,
        fileSizeBytes: fileSizeBytes,
        compatibility: ModelCompatibilityLabel.unknown,
        compatibilityNote: 'Failed to parse GGUF header metadata.',
        error: e.toString(),
      );
    } finally {
      raf.closeSync();
    }
  }

  static (ModelCompatibilityLabel, String) _classifyCompatibility({
    required EngineType engineType,
    required String? architecture,
    required int fileSizeBytes,
    required bool isMoe,
    required int estimatedMinRamBytes,
    required int? deviceRamBytes,
    required String? quantLabel,
  }) {
    final gb = fileSizeBytes / (1024 * 1024 * 1024);
    final estGb = estimatedMinRamBytes / (1024 * 1024 * 1024);

    if (deviceRamBytes != null && deviceRamBytes > 0) {
      // Reserve ~30% for Android OS / UI / Flutter engine.
      final usableBudget = (deviceRamBytes * 0.70).round();
      if (estimatedMinRamBytes > usableBudget) {
        return (
          ModelCompatibilityLabel.insufficientResources,
          'Estimated runtime RAM (${estGb.toStringAsFixed(1)} GB incl. KV/buffers) exceeds safe budget for this device.',
        );
      }
    }

    if (isMoe) {
      return (
        ModelCompatibilityLabel.experimental,
        'MoE architecture detected (${architecture ?? 'unknown'}). '
            'Native O_DIRECT expert paging is NOT linked in this build; relies on OS mmap.',
      );
    }

    final q = (quantLabel ?? '').toUpperCase();
    if (q.contains('TQ1') || q.contains('TQ2') || q.contains('Q1')) {
      return (
        ModelCompatibilityLabel.experimental,
        'Ultra-low-bit quant ($quantLabel) detected. Custom Smolmaxxing ARM64 kernels are not linked.',
      );
    }

    if (engineType == EngineType.edge) {
      if (gb <= 5.5) {
        return (
          ModelCompatibilityLabel.edgeCompatible,
          'Fits Edge memory-safe profile (smaller ctx/ubatch, CPU-only guard, OS mmap).',
        );
      }
      return (
        ModelCompatibilityLabel.experimental,
        'Large model (${gb.toStringAsFixed(1)} GB). OS mmap works only if device has sufficient free RAM.',
      );
    }

    return (
      ModelCompatibilityLabel.standardCompatible,
      'Valid GGUF (${architecture ?? 'unknown'}, ${quantLabel ?? 'unknown quant'}).',
    );
  }

  static String? _quantLabelFromFileType(int? fileType) {
    if (fileType == null) return null;
    return switch (fileType) {
      0 => 'ALL_F32',
      1 => 'MOSTLY_F16',
      2 => 'Q4_0',
      3 => 'Q4_1',
      7 => 'Q8_0',
      8 => 'Q5_0',
      9 => 'Q5_1',
      10 => 'Q2_K',
      11 => 'Q3_K_S',
      12 => 'Q3_K_M',
      13 => 'Q3_K_L',
      14 => 'Q4_K_S',
      15 => 'Q4_K_M',
      16 => 'Q5_K_S',
      17 => 'Q5_K_M',
      18 => 'Q6_K',
      19 => 'IQ2_XXS',
      20 => 'IQ2_XS',
      21 => 'Q2_K_S',
      22 => 'IQ3_XS',
      23 => 'IQ3_XXS',
      24 => 'IQ1_S',
      25 => 'IQ4_NL',
      26 => 'IQ3_S',
      27 => 'IQ3_M',
      28 => 'IQ2_S',
      29 => 'IQ2_M',
      30 => 'IQ4_XS',
      31 => 'IQ1_M',
      32 => 'BF16',
      36 => 'TQ1_0',
      37 => 'TQ2_0',
      _ => 'FT_$fileType',
    };
  }

  /// Rough byte size estimator per GGML tensor type for resident vs expert split.
  static int _estimateTensorBytes(int elements, int ggmlType) {
    if (elements <= 0) return 0;
    final bpe = switch (ggmlType) {
      0 => 4.0, // F32
      1 || 30 => 2.0, // F16 / BF16
      2 => 18 / 32, // Q4_0
      3 => 20 / 32, // Q4_1
      6 => 22 / 32, // Q5_0
      7 => 24 / 32, // Q5_1
      8 => 34 / 32, // Q8_0
      10 => 84 / 256, // Q2_K
      11 => 110 / 256, // Q3_K
      12 => 144 / 256, // Q4_K
      13 => 176 / 256, // Q5_K
      14 => 210 / 256, // Q6_K
      16 => 66 / 256, // IQ2_XXS
      17 => 74 / 256, // IQ2_XS
      18 => 98 / 256, // IQ3_XXS
      19 => 50 / 256, // IQ1_S
      20 => 18 / 32, // IQ4_NL
      21 => 110 / 256, // IQ3_S
      22 => 82 / 256, // IQ2_S
      23 => 136 / 256, // IQ4_XS
      29 => 56 / 256, // IQ1_M
      34 => 54 / 256, // TQ1_0
      35 => 66 / 256, // TQ2_0
      _ => 0.5625, // fallback ~4.5 bpw
    };
    return (elements * bpe).round();
  }
}

class _BufferedGgufReader {
  final RandomAccessFile _raf;
  final int _length;
  final Uint8List _buf;
  final ByteData _bd;
  int _bufPos = 0;
  int _bufEnd = 0;
  int _filePos = 0;

  _BufferedGgufReader._(this._raf, this._length, this._buf, this._bd);

  factory _BufferedGgufReader(
    RandomAccessFile raf,
    int length,
    int bufferSize,
  ) {
    final buf = Uint8List(bufferSize);
    return _BufferedGgufReader._(raf, length, buf, ByteData.sublistView(buf));
  }

  int get remaining => _length - _filePos;

  void _ensureAvailable(int count) {
    if (count < 0 || count > remaining) {
      throw FormatException(
        'Unexpected EOF while reading GGUF ($count bytes at $_filePos)',
      );
    }
    final available = _bufEnd - _bufPos;
    if (available >= count) return;

    if (available > 0 && _bufPos > 0) {
      _buf.setRange(0, available, _buf, _bufPos);
    }
    _bufPos = 0;
    _bufEnd = available;

    while (_bufEnd < count) {
      final read = _raf.readIntoSync(_buf, _bufEnd, _buf.length);
      if (read <= 0) {
        throw FormatException(
          'Truncated GGUF read (got $_bufEnd, expected $count)',
        );
      }
      _bufEnd += read;
    }
  }

  Uint8List _readBytesLarge(int count) {
    if (count < 0 || count > remaining) {
      throw FormatException(
        'Unexpected EOF while reading GGUF ($count bytes at $_filePos)',
      );
    }
    final out = Uint8List(count);
    final available = _bufEnd - _bufPos;
    int offset = 0;
    if (available > 0) {
      final toCopy = available < count ? available : count;
      out.setRange(0, toCopy, _buf, _bufPos);
      _bufPos += toCopy;
      offset += toCopy;
    }
    while (offset < count) {
      final read = _raf.readIntoSync(out, offset, count);
      if (read <= 0) {
        throw FormatException(
          'Truncated GGUF read (got $offset, expected $count)',
        );
      }
      offset += read;
    }
    _filePos += count;
    return out;
  }

  void _skip(int count) {
    if (count < 0 || count > remaining) {
      throw FormatException(
        'Unexpected EOF while skipping GGUF ($count bytes at $_filePos)',
      );
    }
    if (count == 0) return;

    final available = _bufEnd - _bufPos;
    if (count <= available) {
      _bufPos += count;
      _filePos += count;
      return;
    }

    _filePos += count;
    _bufPos = 0;
    _bufEnd = 0;
    _raf.setPositionSync(_filePos);
  }

  int readUint8() {
    _ensureAvailable(1);
    final v = _buf[_bufPos];
    _bufPos += 1;
    _filePos += 1;
    return v;
  }

  int readInt8() {
    _ensureAvailable(1);
    final v = _bd.getInt8(_bufPos);
    _bufPos += 1;
    _filePos += 1;
    return v;
  }

  int readUint16() {
    _ensureAvailable(2);
    final v = _bd.getUint16(_bufPos, Endian.little);
    _bufPos += 2;
    _filePos += 2;
    return v;
  }

  int readInt16() {
    _ensureAvailable(2);
    final v = _bd.getInt16(_bufPos, Endian.little);
    _bufPos += 2;
    _filePos += 2;
    return v;
  }

  int readUint32() {
    _ensureAvailable(4);
    final v = _bd.getUint32(_bufPos, Endian.little);
    _bufPos += 4;
    _filePos += 4;
    return v;
  }

  int readInt32() {
    _ensureAvailable(4);
    final v = _bd.getInt32(_bufPos, Endian.little);
    _bufPos += 4;
    _filePos += 4;
    return v;
  }

  double readFloat32() {
    _ensureAvailable(4);
    final v = _bd.getFloat32(_bufPos, Endian.little);
    _bufPos += 4;
    _filePos += 4;
    return v;
  }

  int readUint64() {
    _ensureAvailable(8);
    final v = _bd.getUint64(_bufPos, Endian.little);
    _bufPos += 8;
    _filePos += 8;
    return v;
  }

  int readInt64() {
    _ensureAvailable(8);
    final v = _bd.getInt64(_bufPos, Endian.little);
    _bufPos += 8;
    _filePos += 8;
    return v;
  }

  double readFloat64() {
    _ensureAvailable(8);
    final v = _bd.getFloat64(_bufPos, Endian.little);
    _bufPos += 8;
    _filePos += 8;
    return v;
  }

  String readString({bool skipContent = false}) {
    final len = readUint64();
    if (len < 0 || len > GgufInspector._maxStringLen) {
      throw FormatException('GGUF string too large: $len bytes');
    }
    if (skipContent) {
      _skip(len);
      return '';
    }
    if (len == 0) return '';
    if (len <= _buf.length) {
      _ensureAvailable(len);
      final s = utf8.decode(
        Uint8List.sublistView(_buf, _bufPos, _bufPos + len),
        allowMalformed: true,
      );
      _bufPos += len;
      _filePos += len;
      return s;
    }
    final bytes = _readBytesLarge(len);
    return utf8.decode(bytes, allowMalformed: true);
  }

  static const int _maxArrayDepth = 4;

  Object? readValue(int type, {int depth = 0}) {
    if (depth > _maxArrayDepth) {
      throw const FormatException('GGUF metadata array nesting too deep');
    }
    switch (type) {
      case 0: // UINT8
        return readUint8();
      case 1: // INT8
        return readInt8();
      case 2: // UINT16
        return readUint16();
      case 3: // INT16
        return readInt16();
      case 4: // UINT32
        return readUint32();
      case 5: // INT32
        return readInt32();
      case 6: // FLOAT32
        return readFloat32();
      case 7: // BOOL
        return readUint8() != 0;
      case 8: // STRING
        return readString(skipContent: false);
      case 9: // ARRAY
        final elemType = readUint32();
        final count = readUint64();
        if (count < 0) {
          throw const FormatException('Invalid negative/overflowed GGUF array count');
        }
        final fixedSize = _fixedScalarSize(elemType);
        if (fixedSize != null) {
          if (count > remaining ~/ fixedSize) {
            throw FormatException('GGUF array exceeds remaining file ($count * $fixedSize)');
          }
          _skip(fixedSize * count);
        } else if (elemType == 8) {
          // Each GGUF string element is at least an 8-byte uint64 length prefix.
          if (count > remaining ~/ 8) {
            throw FormatException('GGUF string array exceeds remaining file ($count entries)');
          }
          for (int i = 0; i < count; i++) {
            readString(skipContent: true);
          }
        } else {
          for (int i = 0; i < count; i++) {
            readValue(elemType, depth: depth + 1);
          }
        }
        return null;
      case 10: // UINT64
        return readUint64();
      case 11: // INT64
        return readInt64();
      case 12: // FLOAT64
        return readFloat64();
      default:
        throw FormatException('Unknown GGUF metadata value type: $type');
    }
  }

  static int? _fixedScalarSize(int type) {
    return switch (type) {
      0 || 1 || 7 => 1,
      2 || 3 => 2,
      4 || 5 || 6 => 4,
      10 || 11 || 12 => 8,
      _ => null,
    };
  }
}
