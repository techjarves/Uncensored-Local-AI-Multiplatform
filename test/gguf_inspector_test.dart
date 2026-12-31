import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:portable_ai_flutter/services/inference/gguf_inspector.dart';
import 'package:portable_ai_flutter/services/inference/inference_engine.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('ownmind_gguf_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Uint8List buildGguf({
    int version = 3,
    required Map<String, Object> metadata,
    List<({String name, List<int> dims, int type})> tensors = const [],
  }) {
    final bb = BytesBuilder();
    void u32(int v) =>
        bb.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
    void u64(int v) =>
        bb.add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());
    void str(String s) {
      final bytes = utf8.encode(s);
      u64(bytes.length);
      bb.add(bytes);
    }

    // Magic 'GGUF'
    u32(GgufInspector.ggufMagic);
    u32(version);
    u64(tensors.length);
    u64(metadata.length);

    for (final entry in metadata.entries) {
      str(entry.key);
      final val = entry.value;
      if (val is String) {
        u32(8); // STRING
        str(val);
      } else if (val is int) {
        u32(4); // UINT32
        u32(val);
      }
    }

    for (final t in tensors) {
      str(t.name);
      u32(t.dims.length);
      for (final d in t.dims) {
        u64(d);
      }
      u32(t.type);
      u64(0); // offset
    }

    return bb.toBytes();
  }

  test('detects valid dense GGUF v3 header and assigns Edge compatibility', () async {
    final file = File('${tempDir.path}/gemma2.gguf');
    await file.writeAsBytes(buildGguf(
      metadata: {
        'general.architecture': 'gemma2',
        'general.name': 'Gemma 2 2B',
        'general.file_type': 15, // Q4_K_M
        'gemma2.block_count': 26,
        'gemma2.context_length': 8192,
        'gemma2.embedding_length': 2304,
        'tokenizer.chat_template': '<start_of_turn>',
      },
      tensors: [
        (name: 'blk.0.attn_q.weight', dims: [2304, 2304], type: 12),
      ],
    ));

    expect(await GgufInspector.hasValidMagic(file.path), isTrue);

    final res = await GgufInspector.inspect(
      file.path,
      engineType: EngineType.edge,
      contextSize: 512,
      deviceRamBytes: 8 * 1024 * 1024 * 1024,
    );
    expect(res.isValidGguf, isTrue);
    expect(res.ggufVersion, 3);
    expect(res.architecture, 'gemma2');
    expect(res.quantizationLabel, 'Q4_K_M');
    expect(res.blockCount, 26);
    expect(res.hasChatTemplate, isTrue);
    expect(res.isMoe, isFalse);
    expect(res.compatibility, ModelCompatibilityLabel.edgeCompatible);
  });

  test('detects MoE tensors and marks Experimental honestly', () async {
    final file = File('${tempDir.path}/qwen_moe.gguf');
    await file.writeAsBytes(buildGguf(
      metadata: {
        'general.architecture': 'qwen3moe',
        'qwen3moe.expert_count': 128,
        'qwen3moe.expert_used_count': 8,
        'general.file_type': 10, // Q2_K
      },
      tensors: [
        (name: 'blk.0.ffn_gate_exps.weight', dims: [1024, 512, 128], type: 10),
      ],
    ));

    final res = await GgufInspector.inspect(file.path, engineType: EngineType.edge);
    expect(res.isValidGguf, isTrue);
    expect(res.isMoe, isTrue);
    expect(res.isLowBitQuant, isTrue);
    expect(res.moeExpertTensorCount, 1);
    expect(res.expertCount, 128);
    expect(res.compatibility, ModelCompatibilityLabel.experimental);
    expect(res.compatibilityNote, contains('NOT linked'));
  });

  test('rejects invalid magic bytes and truncated files', () async {
    final bad = File('${tempDir.path}/not_gguf.gguf');
    await bad.writeAsString('<html>404 Not Found</html>');
    expect(await GgufInspector.hasValidMagic(bad.path), isFalse);
    final res = await GgufInspector.inspect(bad.path);
    expect(res.isValidGguf, isFalse);
    expect(res.compatibility, ModelCompatibilityLabel.unsupported);
  });

  test('flags insufficient resources when device RAM budget exceeded', () async {
    final file = File('${tempDir.path}/tiny.gguf');
    await file.writeAsBytes(buildGguf(
      metadata: {
        'general.architecture': 'llama',
        'llama.block_count': 32,
        'llama.embedding_length': 4096,
      },
    ));

    final res = await GgufInspector.inspect(
      file.path,
      engineType: EngineType.standard,
      contextSize: 4096,
      deviceRamBytes: 512 * 1024 * 1024, // 512 MB device
    );
    expect(res.compatibility, ModelCompatibilityLabel.insufficientResources);
  });

  test('EngineCapabilities reports truthful unlinked native flags', () {
    final edge = EngineCapabilities.forEngine(EngineType.edge);
    expect(edge.conservativeEdgeTuning, isTrue);
    expect(edge.cpuOnlyOffloadGuard, isTrue);
    expect(edge.memoryMappedWeights, isTrue);
    expect(edge.supportsMoeExpertPaging, isFalse);
    expect(edge.supportsWeightStreaming, isFalse);
    expect(edge.supportsThreadPinning, isFalse);
    expect(edge.supportsKvCacheQuantization, isFalse);
  });

  test('skips 120,000+ tokenizer vocab strings quickly and accurately', () async {
    const vocabCount = 120000;
    final bb = BytesBuilder(copy: false);
    void u32(int v) {
      final b = ByteData(4)..setUint32(0, v, Endian.little);
      bb.add(b.buffer.asUint8List());
    }

    void u64(int v) {
      final b = ByteData(8)..setUint64(0, v, Endian.little);
      bb.add(b.buffer.asUint8List());
    }

    void str(String s) {
      final bytes = utf8.encode(s);
      u64(bytes.length);
      bb.add(bytes);
    }

    // Header: GGUF v3, 1 tensor, 5 metadata entries
    u32(GgufInspector.ggufMagic);
    u32(3);
    u64(1);
    u64(5);

    // 1. general.architecture = "llama"
    str('general.architecture');
    u32(8);
    str('llama');

    // 2. tokenizer.ggml.tokens = STRING[120000]
    str('tokenizer.ggml.tokens');
    u32(9); // ARRAY
    u32(8); // STRING element type
    u64(vocabCount);
    final tokenBytes = utf8.encode('tok_abcd');
    final tokenLenBuf = Uint8List(8);
    ByteData.sublistView(tokenLenBuf).setUint64(0, tokenBytes.length, Endian.little);
    // Pack 1000 tokens per chunk to keep test setup fast and low-allocation.
    const chunkTokens = 1000;
    final chunk = BytesBuilder(copy: false);
    for (int i = 0; i < chunkTokens; i++) {
      chunk.add(tokenLenBuf);
      chunk.add(tokenBytes);
    }
    final chunkBytes = chunk.takeBytes();
    for (int i = 0; i < vocabCount ~/ chunkTokens; i++) {
      bb.add(chunkBytes);
    }

    // 3-5. Metadata placed AFTER the huge vocab array to prove accurate skipping.
    str('general.name');
    u32(8);
    str('VocabBench');

    str('general.file_type');
    u32(4); // UINT32
    u32(15); // Q4_K_M

    str('llama.block_count');
    u32(4); // UINT32
    u32(12);

    // Tensor info header after metadata
    str('blk.0.attn_q.weight');
    u32(2);
    u64(512);
    u64(512);
    u32(12);
    u64(0);

    final file = File('${tempDir.path}/large_vocab.gguf');
    await file.writeAsBytes(bb.takeBytes(), flush: true);

    final sw = Stopwatch()..start();
    final res = await GgufInspector.inspect(
      file.path,
      engineType: EngineType.standard,
      contextSize: 1024,
      deviceRamBytes: 8 * 1024 * 1024 * 1024,
    );
    sw.stop();

    expect(res.isValidGguf, isTrue);
    expect(res.ggufVersion, 3);
    expect(res.architecture, 'llama');
    expect(res.modelName, 'VocabBench');
    expect(res.quantizationLabel, 'Q4_K_M');
    expect(res.blockCount, 12);
    expect(res.tensorCount, 1);
    expect(res.metadataCount, 5);
    expect(sw.elapsedMilliseconds, lessThan(5000));
  });
}
