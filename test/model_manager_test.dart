import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:portable_ai_flutter/models/ai_model_info.dart';
import 'package:portable_ai_flutter/models/download_state.dart';
import 'package:portable_ai_flutter/services/model_manager.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    Get.testMode = true;
    tempDir = await Directory.systemTemp.createTemp('ownmind_mm_test_');
  });

  tearDown(() async {
    Get.reset();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  AiModelInfo modelFor({
    String filename = 'test.gguf',
    String url = 'https://example.com/test.gguf',
    String? sha256,
  }) =>
      AiModelInfo(
        id: 't1',
        name: 'Test',
        filename: filename,
        url: url,
        sizeGb: 0.001,
        minRamGb: 4,
        label: 'CUSTOM',
        badge: '',
        systemPrompt: '',
        sha256: sha256,
      );

  test('sanitizeFilename blocks path traversal and non-gguf files', () {
    final mm = ModelManager(modelsDirOverride: tempDir.path);
    expect(() => mm.sanitizeFilename('../../etc/passwd'), throwsFormatException);
    expect(() => mm.sanitizeFilename('foo/bar.txt'), throwsFormatException);
    expect(() => mm.sanitizeFilename('..'), throwsFormatException);
    expect(mm.sanitizeFilename('nested/dir/model.GGUF'), 'model.GGUF');
  });

  test('downloadModel rejects HTTP 404 without creating .gguf', () async {
    final mm = ModelManager(
      modelsDirOverride: tempDir.path,
      httpClientFactory: () => MockClient((req) async {
        return http.Response('Not Found', 404);
      }),
    );

    await expectLater(mm.downloadModel(modelFor()), throwsA(isA<HttpException>()));
    expect(await File('${tempDir.path}/test.gguf').exists(), isFalse);
  });

  test('downloadModel deletes stale .part on HTTP 416', () async {
    final part = File('${tempDir.path}/test.gguf.part');
    await part.writeAsBytes([1, 2, 3, 4]);

    final mm = ModelManager(
      modelsDirOverride: tempDir.path,
      httpClientFactory: () => MockClient((req) async {
        return http.Response('', 416);
      }),
    );

    await expectLater(mm.downloadModel(modelFor()), throwsA(isA<HttpException>()));
    expect(await part.exists(), isFalse);
  });

  test('downloadModel restarts cleanly when Range request gets 200 OK', () async {
    final part = File('${tempDir.path}/test.gguf.part');
    await part.writeAsBytes([0xFF, 0xFF, 0xFF, 0xFF]);

    final validPayload = [0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0, 1, 2];
    final expectedHash = sha256.convert(validPayload).toString();

    final mm = ModelManager(
      modelsDirOverride: tempDir.path,
      httpClientFactory: () => MockClient((req) async {
        return http.Response.bytes(validPayload, 200);
      }),
    );

    await mm.downloadModel(modelFor(sha256: expectedHash));
    final out = File('${tempDir.path}/test.gguf');
    expect(await out.exists(), isTrue);
    expect(await out.readAsBytes(), equals(validPayload));
  });

  test('downloadModel rejects SHA-256 mismatch and deletes .part', () async {
    final validPayload = [0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0];
    final mm = ModelManager(
      modelsDirOverride: tempDir.path,
      httpClientFactory: () => MockClient((req) async {
        return http.Response.bytes(validPayload, 200);
      }),
    );

    await expectLater(
      mm.downloadModel(modelFor(sha256: 'deadbeef')),
      throwsA(isA<FormatException>()),
    );
    expect(await File('${tempDir.path}/test.gguf').exists(), isFalse);
    expect(await File('${tempDir.path}/test.gguf.part').exists(), isFalse);
  });

  test('downloadModel rejects non-HTTPS URLs by default', () async {
    final mm = ModelManager(modelsDirOverride: tempDir.path);
    await expectLater(
      mm.downloadModel(modelFor(url: 'http://insecure.example/model.gguf')),
      throwsA(isA<FormatException>()),
    );
  });

  test('importModelFromStream cleans up .part on cancel', () async {
    final mm = ModelManager(modelsDirOverride: tempDir.path);
    int chunkIdx = 0;
    final stream = Stream<List<int>>.fromIterable([
      [1, 2, 3],
      [4, 5, 6],
    ]);

    await mm.importModelFromStream(
      filename: 'imp.gguf',
      stream: stream,
      totalBytes: 6,
      checkCancelled: () => ++chunkIdx >= 2,
    );

    expect(await File('${tempDir.path}/imp.gguf').exists(), isFalse);
    expect(await File('${tempDir.path}/imp.gguf.part').exists(), isFalse);
  });

  test('DownloadPhase getters accurately reflect active phase', () {
    final ds = DownloadState(
      filename: 'm.gguf',
      totalBytes: 1000,
      phase: DownloadPhase.connecting,
    );
    expect(ds.isConnecting, isTrue);
    expect(ds.isResuming, isFalse);
    expect(ds.isVerifying, isFalse);

    ds.phase = DownloadPhase.resuming;
    expect(ds.isConnecting, isFalse);
    expect(ds.isResuming, isTrue);
    expect(ds.isVerifying, isFalse);

    ds.phase = DownloadPhase.verifying;
    expect(ds.isConnecting, isFalse);
    expect(ds.isResuming, isFalse);
    expect(ds.isVerifying, isTrue);

    for (final p in [
      DownloadPhase.downloading,
      DownloadPhase.completed,
      DownloadPhase.failed,
      DownloadPhase.cancelled,
    ]) {
      ds.phase = p;
      expect(ds.isConnecting, isFalse);
      expect(ds.isResuming, isFalse);
      expect(ds.isVerifying, isFalse);
    }
  });

  test('DownloadState clamps remainingStr, progress, and eta when downloaded exceeds estimate', () {
    final ds = DownloadState(
      filename: 'm.gguf',
      totalBytes: 1024,
      receivedBytes: 2048,
      speedBytesPerSec: 512,
    );
    expect(ds.progress, 1.0);
    expect(ds.percent, 100.0);
    expect(ds.remainingStr, '0 B');
    expect(ds.eta, Duration.zero);
    expect(ds.etaStr, '0s');
    expect(ds.errorMessage, isNull);

    ds.phase = DownloadPhase.failed;
    ds.errorMessage = 'Network reset';
    expect(ds.errorMessage, 'Network reset');
  });
}
