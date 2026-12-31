import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:portable_ai_flutter/models/chat_model.dart';
import 'package:portable_ai_flutter/models/message_model.dart';
import 'package:portable_ai_flutter/services/chat_storage_service.dart';
import 'package:portable_ai_flutter/services/inference/inference_engine.dart';
import 'package:portable_ai_flutter/services/llm_service.dart';
import 'package:portable_ai_flutter/services/local_api_server_service.dart';
import 'package:portable_ai_flutter/services/log_service.dart';

class _FakeEngine implements InferenceEngine {
  @override
  final EngineType engineType;
  bool _ready = true;
  bool cancelled = false;

  _FakeEngine(this.engineType);

  @override
  bool get isReady => _ready;

  @override
  String? get loadedModelPath => _ready ? '/tmp/fake.gguf' : null;

  @override
  Future<void> initialize() async {}

  @override
  Future<ModelInspectionResult> inspectModel(
    String path, {
    int? contextSize,
    int? deviceRamBytes,
  }) async {
    return ModelInspectionResult(
      path: path,
      isValidGguf: true,
      architecture: 'gemma2',
      fileSizeBytes: 1024 * 1024,
      compatibility: ModelCompatibilityLabel.edgeCompatible,
    );
  }

  @override
  Future<EngineRuntimeStats> loadModel(
    String path,
    EngineLoadConfig config, {
    void Function(LoadStage stage, String message)? onStageChanged,
    bool Function()? isCancelled,
    Duration? timeout,
  }) async {
    _ready = true;
    return EngineRuntimeStats(
      engineType: engineType,
      backendName: 'cpu',
      contextSize: config.contextSize,
      batchSize: config.batchSize,
      microBatchSize: config.microBatchSize,
      threads: config.threads,
    );
  }

  @override
  Stream<GenerationChunk> generate(GenerationRequest request) async* {
    cancelled = false;
    for (final word in ['hello ', 'world']) {
      if (cancelled) break;
      await Future.delayed(const Duration(milliseconds: 5));
      if (cancelled) break;
      yield GenerationChunk(text: word);
    }
    yield const GenerationChunk(text: '', finishReason: 'stop');
  }

  @override
  Future<void> cancel() async {
    cancelled = true;
  }

  @override
  Future<int> countTokens(String text) async =>
      text.trim().isEmpty ? 0 : text.trim().split(RegExp(r'\s+')).length;

  @override
  EngineCapabilities getCapabilities() => EngineCapabilities.forEngine(engineType);

  @override
  Future<EngineRuntimeStats> getRuntimeStatistics() async =>
      EngineRuntimeStats(engineType: engineType, backendName: 'cpu');

  @override
  Future<void> unloadModel() async {
    _ready = false;
  }

  @override
  Future<void> dispose() => unloadModel();
}

void main() {
  late Directory tempDir;
  late LocalApiServerService apiServer;
  late ChatStorageService storage;
  late LlmService llm;

  setUp(() async {
    Get.testMode = true;
    tempDir = await Directory.systemTemp.createTemp('ownmind_api_test_');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(ChatModelAdapter());
      Hive.registerAdapter(MessageModelAdapter());
      Hive.registerAdapter(MessageRoleAdapter());
    }
    await Hive.openBox<ChatModel>('chats');
    await Hive.openBox('settings');
    await Hive.openBox('models_meta');

    llm = Get.put<LlmService>(
      LlmService(engineFactory: (t) => _FakeEngine(t)),
    );
    storage = Get.put<ChatStorageService>(ChatStorageService());
    await storage.init();
    apiServer = Get.put<LocalApiServerService>(LocalApiServerService());
  });

  tearDown(() async {
    await apiServer.stop(persist: false);
    Get.reset();
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('init keeps the localhost server disabled by default', () async {
    await apiServer.init();
    expect(apiServer.isRunning.value, isFalse);
    expect(storage.localApiServerEnabled, isFalse);
  });

  test('init auto-starts server when enabled in storage', () async {
    storage.localApiServerEnabled = true;
    final port = await _findFreePort();
    storage.localApiServerPort = port;

    await apiServer.init();
    expect(apiServer.isRunning.value, isTrue);

    final health = await _getResponse('http://127.0.0.1:$port/healthz');
    expect(health.statusCode, HttpStatus.ok);
    final body = jsonDecode(health.body) as Map<String, dynamic>;
    expect(body['base_url'], 'http://127.0.0.1:$port/v1');
    expect(body['auth_required'], isFalse);
  });

  test('serves /v1/models and returns 503 when no model is loaded', () async {
    final port = await _findFreePort();
    await apiServer.start(requestedPort: port);

    final models = await _getResponse('http://127.0.0.1:$port/v1/models');
    expect(models.statusCode, HttpStatus.ok);
    final modelsJson = jsonDecode(models.body) as Map<String, dynamic>;
    expect(modelsJson['data'], isEmpty);

    final completion = await _postJson(
      'http://127.0.0.1:$port/v1/chat/completions',
      {
        'model': 'local',
        'messages': [
          {'role': 'user', 'content': 'Hi'},
        ],
      },
    );
    expect(completion.statusCode, HttpStatus.serviceUnavailable);
    final err = jsonDecode(completion.body) as Map<String, dynamic>;
    expect((err['error'] as Map)['code'], 'model_not_loaded');
  });

  test('enforces Bearer token auth when enabled and denies wildcard CORS', () async {
    final port = await _findFreePort();
    apiServer.setAuthEnabled(true);
    final token = apiServer.authToken.value;
    expect(token, isNotEmpty);
    await apiServer.start(requestedPort: port);

    final unauth = await _getResponse(
      'http://127.0.0.1:$port/v1/models',
      headers: {'Origin': 'https://evil.example'},
    );
    expect(unauth.statusCode, HttpStatus.unauthorized);
    expect(unauth.headers.value('access-control-allow-origin'), isNull);

    final auth = await _getResponse(
      'http://127.0.0.1:$port/v1/models',
      headers: {'Authorization': 'Bearer $token'},
    );
    expect(auth.statusCode, HttpStatus.ok);
  });

  test('rejects oversized request bodies with HTTP 413', () async {
    final modelFile = File('${tempDir.path}/dummy.gguf');
    await modelFile.writeAsBytes([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0]);
    await llm.loadModel(modelFile.path);

    final port = await _findFreePort();
    await apiServer.start(requestedPort: port);

    final huge = 'a' * (LocalApiServerService.maxRequestBodyBytes + 100);
    final resp = await _postJson(
      'http://127.0.0.1:$port/v1/chat/completions',
      {
        'model': 'local',
        'messages': [
          {'role': 'user', 'content': huge},
        ],
      },
    );
    expect(resp.statusCode, HttpStatus.requestEntityTooLarge);
  });

  test('setAllInterfaces enables mandatory auth and rebinds server', () async {
    final port = await _findFreePort();
    await apiServer.start(requestedPort: port);
    expect(apiServer.isAuthRequired, isFalse);

    await apiServer.setAllInterfaces(true);
    expect(apiServer.isRunning.value, isTrue);
    expect(apiServer.allInterfaces.value, isTrue);
    expect(apiServer.isAuthRequired, isTrue);
    expect(apiServer.authToken.value, isNotEmpty);

    final unauth = await _getResponse('http://127.0.0.1:$port/v1/models');
    expect(unauth.statusCode, HttpStatus.unauthorized);
  });

  test('constantTimeEquals compares tokens accurately', () {
    expect(LocalApiServerService.constantTimeEquals('om_abc', 'om_abc'), isTrue);
    expect(LocalApiServerService.constantTimeEquals('om_abc', 'om_abd'), isFalse);
    expect(LocalApiServerService.constantTimeEquals('om_abc', 'om_abcd'), isFalse);
  });

  test('rejects non-loopback Host header (DNS rebinding) with HTTP 403', () async {
    final port = await _findFreePort();
    expect(await apiServer.start(requestedPort: port), isTrue);

    final evilHost = await _getResponse(
      'http://127.0.0.1:$port/v1/models',
      headers: {HttpHeaders.hostHeader: 'evil.attacker.com:$port'},
    );
    expect(evilHost.statusCode, HttpStatus.forbidden);
    final err = jsonDecode(evilHost.body) as Map<String, dynamic>;
    expect((err['error'] as Map)['code'], 'invalid_host');

    final localhostOk = await _getResponse(
      'http://127.0.0.1:$port/v1/models',
      headers: {HttpHeaders.hostHeader: 'localhost:$port'},
    );
    expect(localhostOk.statusCode, HttpStatus.ok);

    final ipOk = await _getResponse(
      'http://127.0.0.1:$port/v1/models',
      headers: {HttpHeaders.hostHeader: '127.0.0.1:$port'},
    );
    expect(ipOk.statusCode, HttpStatus.ok);
  });

  test('start and setPort return bool and enforce port bounds', () async {
    final port1 = await _findFreePort();
    final port2 = await _findFreePort();

    expect(await apiServer.start(requestedPort: port1), isTrue);
    expect(apiServer.port.value, port1);

    // Out-of-bounds ports return false without dropping the active server.
    expect(await apiServer.setPort(80), isFalse);
    expect(apiServer.errorMessage.value, isNotEmpty);
    expect(apiServer.isRunning.value, isTrue);
    expect(apiServer.port.value, port1);

    expect(await apiServer.setPort(70000), isFalse);
    expect(apiServer.port.value, port1);

    // Valid port switches cleanly and returns true.
    expect(await apiServer.setPort(port2), isTrue);
    expect(apiServer.port.value, port2);
    expect(apiServer.isRunning.value, isTrue);

    // Binding to a port already occupied by another socket returns false.
    final blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final started = await apiServer.start(
        requestedPort: blocker.port,
        forceRestart: true,
      );
      expect(started, isFalse);
    } finally {
      await blocker.close();
    }
  });

  test('enforces maxMessagesCount and maxStopSequences caps', () async {
    final modelFile = File('${tempDir.path}/dummy_caps.gguf');
    await modelFile.writeAsBytes([0x47, 0x47, 0x55, 0x46, 3, 0, 0, 0]);
    await llm.loadModel(modelFile.path);

    final port = await _findFreePort();
    expect(await apiServer.start(requestedPort: port), isTrue);

    final tooManyMessages = List.generate(
      LocalApiServerService.maxMessagesCount + 1,
      (i) => {'role': 'user', 'content': 'm$i'},
    );
    final msgResp = await _postJson(
      'http://127.0.0.1:$port/v1/chat/completions',
      {'model': 'local', 'messages': tooManyMessages},
    );
    expect(msgResp.statusCode, HttpStatus.badRequest);
    final msgErr = jsonDecode(msgResp.body) as Map<String, dynamic>;
    expect((msgErr['error'] as Map)['param'], 'messages');

    final tooManyStops = List.generate(
      LocalApiServerService.maxStopSequences + 1,
      (i) => 'STOP_$i',
    );
    final stopResp = await _postJson(
      'http://127.0.0.1:$port/v1/chat/completions',
      {
        'model': 'local',
        'messages': [
          {'role': 'user', 'content': 'hello'},
        ],
        'stop': tooManyStops,
      },
    );
    expect(stopResp.statusCode, HttpStatus.badRequest);
    final stopErr = jsonDecode(stopResp.body) as Map<String, dynamic>;
    expect((stopErr['error'] as Map)['param'], 'stop');
  });

  test('LogService.redactPaths masks /sdcard/, om_..., Bearer ..., file://, and URL queries', () {
    const sample = 'Loaded file:///storage/emulated/0/Download/model.gguf '
        'from /sdcard/OwnMind/models/qwen.gguf '
        'key=om_deadbeef12345678 '
        'hdr="Authorization: Bearer sk_live_secret_token" '
        'raw=Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig '
        'url=https://huggingface.co/repo/resolve/main/m.gguf?token=hf_12345&download=1';

    final redacted = LogService.redactPaths(sample);
    expect(redacted, isNot(contains('/storage/emulated/0/Download/')));
    expect(redacted, isNot(contains('/sdcard/OwnMind/models/')));
    expect(redacted, contains('<path>/model.gguf'));
    expect(redacted, contains('<path>/qwen.gguf'));
    expect(redacted, isNot(contains('om_deadbeef12345678')));
    expect(redacted, contains('om_<redacted>'));
    expect(redacted, isNot(contains('sk_live_secret_token')));
    expect(redacted, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    expect(redacted, contains('Bearer <redacted>'));
    expect(redacted, isNot(contains('hf_12345')));
    expect(redacted, contains('https://huggingface.co/repo/resolve/main/m.gguf?<redacted>'));
    expect(LogService.redactForDisplay(sample), redacted);
  });
}

Future<int> _findFreePort() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = server.port;
  await server.close();
  return port;
}

class _SimpleResponse {
  final int statusCode;
  final String body;
  final HttpHeaders headers;
  _SimpleResponse(this.statusCode, this.body, this.headers);
}

Future<_SimpleResponse> _getResponse(
  String url, {
  Map<String, String>? headers,
}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    headers?.forEach((k, v) => req.headers.set(k, v));
    final resp = await req.close();
    final body = await utf8.decoder.bind(resp).join();
    return _SimpleResponse(resp.statusCode, body, resp.headers);
  } finally {
    client.close(force: true);
  }
}

Future<_SimpleResponse> _postJson(
  String url,
  Map<String, dynamic> payload,
) async {
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse(url));
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(payload));
    final resp = await req.close();
    final body = await utf8.decoder.bind(resp).join();
    return _SimpleResponse(resp.statusCode, body, resp.headers);
  } finally {
    client.close(force: true);
  }
}
