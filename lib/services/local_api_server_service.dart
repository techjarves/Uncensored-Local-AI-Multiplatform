import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:get/get.dart';
import 'package:llamadart/llamadart.dart';

import 'chat_storage_service.dart';
import 'llm_service.dart';
import 'log_service.dart';
import 'wakelock_service.dart';

class LocalApiServerService extends GetxService {
  static const defaultHost = '127.0.0.1';
  static const defaultPort = 4891;
  static const maxRequestBodyBytes = 2 * 1024 * 1024; // 2 MB DoS guard
  static const Duration bodyReadTimeout = Duration(seconds: 20);
  static const int maxMessagesCount = 256;
  static const int maxStopSequences = 16;
  static const String _wakelockHolder = 'api_server';

  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();

  HttpServer? _server;
  StreamSubscription<HttpRequest>? _subscription;
  InternetAddress? _boundAddress;
  Future<void> _lifecycleOp = Future<void>.value();
  bool _requestInFlight = false;
  String? _cachedDeviceIp;

  final isRunning = false.obs;
  final isStarting = false.obs;
  final errorMessage = ''.obs;
  final port = defaultPort.obs;
  final allInterfaces = false.obs;
  final authEnabled = false.obs;
  final authToken = ''.obs;
  final allowedOrigins = ''.obs;

  String get host => allInterfaces.value ? '0.0.0.0' : defaultHost;
  String get baseUrl {
    if (allInterfaces.value) {
      final ip = _cachedDeviceIp;
      return 'http://${ip ?? '<device-ip>'}:${port.value}/v1';
    }
    return 'http://$defaultHost:${port.value}/v1';
  }

  /// Auth is enforced if explicitly enabled OR whenever bound to all interfaces (`0.0.0.0`).
  bool get isAuthRequired => authEnabled.value || allInterfaces.value;
  bool get isBusy => _requestInFlight || _llm.isGenerating.value;
  bool get hasLoadedModel => _llm.isLoaded.value;
  String get modelId => _llm.publicModelId;

  void _logWarn(String message) {
    try {
      if (Get.isRegistered<LogService>()) {
        Get.find<LogService>().warn(
          LogService.redactPaths(message),
          source: 'LocalAPI',
        );
      }
    } catch (_) {}
  }

  void _logError(String message) {
    try {
      if (Get.isRegistered<LogService>()) {
        Get.find<LogService>().error(
          LogService.redactPaths(message),
          source: 'LocalAPI',
        );
      }
    } catch (_) {}
  }

  Future<T> _runSerialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final prev = _lifecycleOp;
    final next = prev.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    _lifecycleOp = next;
    return completer.future;
  }

  void _attachListener(HttpServer server) {
    _subscription = server.listen(
      _handleRequest,
      onError: (Object error) {
        errorMessage.value = error.toString();
        _logError('HTTP server error: $error');
      },
    );
  }

  Future<LocalApiServerService> init() async {
    port.value = _normalizePort(_storage.localApiServerPort);
    allInterfaces.value = _storage.localApiAllInterfaces;
    authEnabled.value = _storage.localApiAuthEnabled;
    authToken.value = _storage.localApiAuthToken;
    allowedOrigins.value = _storage.localApiAllowedOrigins;
    if (isAuthRequired && authToken.value.isEmpty) {
      authToken.value = _storage.ensureLocalApiAuthToken();
    }
    if (_storage.localApiServerEnabled) {
      await start();
    }
    return this;
  }

  Future<bool> start({int? requestedPort, bool forceRestart = false}) {
    return _runSerialized(
      () => _startImpl(
        requestedPort: requestedPort,
        forceRestart: forceRestart,
      ),
    );
  }

  Future<bool> _startImpl({
    int? requestedPort,
    bool forceRestart = false,
  }) async {
    final nextPort = _normalizePort(requestedPort ?? port.value);
    final targetAddress = allInterfaces.value
        ? InternetAddress.anyIPv4
        : InternetAddress.loopbackIPv4;

    if (!forceRestart &&
        isRunning.value &&
        nextPort == port.value &&
        _boundAddress?.address == targetAddress.address) {
      return true;
    }

    isStarting.value = true;
    errorMessage.value = '';

    final prevServer = _server;
    final prevPort = port.value;
    final prevAddr = _boundAddress;
    if (isRunning.value && prevServer != null) {
      await _stopImpl(persist: false);
    }

    try {
      if (isAuthRequired && authToken.value.isEmpty) {
        authToken.value = _storage.ensureLocalApiAuthToken();
      }
      if (allInterfaces.value) {
        _cachedDeviceIp = await getDeviceIp();
      }

      final server = await HttpServer.bind(
        targetAddress,
        nextPort,
        shared: false,
      );
      _server = server;
      _boundAddress = targetAddress;
      port.value = nextPort;
      _storage.localApiServerPort = nextPort;
      _storage.localApiServerEnabled = true;
      isRunning.value = true;

      try {
        final wakelockService = Get.find<WakelockService>();
        await wakelockService.enableForInference(
          modelName: 'Local API Server',
          holder: _wakelockHolder,
        );
      } catch (e) {
        _logWarn('Failed to acquire wakelock for Local API: $e');
      }

      _attachListener(server);
      return true;
    } catch (e) {
      _server = null;
      _boundAddress = null;
      isRunning.value = false;
      errorMessage.value = e.toString();
      _logError('Failed to start Local API on $host:$nextPort: $e');

      // Best-effort restore previous working server if switching port/interface failed.
      if (prevServer != null &&
          prevAddr != null &&
          (prevPort != nextPort || prevAddr.address != targetAddress.address)) {
        try {
          final restored = await HttpServer.bind(prevAddr, prevPort, shared: false);
          _server = restored;
          _boundAddress = prevAddr;
          port.value = prevPort;
          isRunning.value = true;
          _attachListener(restored);
          try {
            final wakelockService = Get.find<WakelockService>();
            await wakelockService.enableForInference(
              modelName: 'Local API Server',
              holder: _wakelockHolder,
            );
          } catch (wakelockErr) {
            _logWarn('Failed to re-acquire wakelock on restore: $wakelockErr');
          }
        } catch (restoreErr) {
          _logError('Failed to restore previous Local API listener: $restoreErr');
        }
      }
      return false;
    } finally {
      isStarting.value = false;
    }
  }

  Future<void> stop({bool persist = true}) {
    return _runSerialized(() => _stopImpl(persist: persist));
  }

  Future<void> _stopImpl({bool persist = true}) async {
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (e) {
        _logWarn('Error cancelling Local API listener subscription: $e');
      }
    }
    final server = _server;
    _server = null;
    _boundAddress = null;
    if (server != null) {
      await server.close(force: true);
    }
    isRunning.value = false;
    if (persist) {
      _storage.localApiServerEnabled = false;
    }
    try {
      final wakelockService = Get.find<WakelockService>();
      await wakelockService.disable(holder: _wakelockHolder);
    } catch (e) {
      _logWarn('Failed to release wakelock for Local API: $e');
    }
  }

  Future<bool> setPort(int nextPort) {
    return _runSerialized(() async {
      if (nextPort < 1024 || nextPort > 65535) {
        errorMessage.value = 'Port must be between 1024 and 65535.';
        return false;
      }
      if (!isRunning.value) {
        port.value = nextPort;
        _storage.localApiServerPort = nextPort;
        errorMessage.value = '';
        return true;
      }
      final prevPort = port.value;
      final ok = await _startImpl(requestedPort: nextPort, forceRestart: true);
      if (!ok || !isRunning.value || port.value != nextPort) {
        port.value = prevPort;
        _storage.localApiServerPort = prevPort;
        return false;
      }
      return true;
    });
  }

  Future<bool> setAllInterfaces(bool value) {
    return _runSerialized(() async {
      final prev = allInterfaces.value;
      allInterfaces.value = value;
      if (value && authToken.value.isEmpty) {
        authToken.value = _storage.ensureLocalApiAuthToken();
      }
      if (value) {
        _cachedDeviceIp = await getDeviceIp();
      }
      if (isRunning.value) {
        final expectedAddr = value
            ? InternetAddress.anyIPv4.address
            : InternetAddress.loopbackIPv4.address;
        final ok = await _startImpl(forceRestart: true);
        if (!ok ||
            !isRunning.value ||
            _boundAddress?.address != expectedAddr) {
          allInterfaces.value = prev;
          return false;
        }
      }
      _storage.localApiAllInterfaces = value;
      return true;
    });
  }

  void setAuthEnabled(bool value) {
    authEnabled.value = value;
    _storage.localApiAuthEnabled = value;
    if (value && authToken.value.isEmpty) {
      authToken.value = _storage.ensureLocalApiAuthToken();
    }
  }

  String regenerateAuthToken() {
    final token = _storage.regenerateLocalApiAuthToken();
    authToken.value = token;
    return token;
  }

  void setAllowedOrigins(String value) {
    allowedOrigins.value = value.trim();
    _storage.localApiAllowedOrigins = allowedOrigins.value;
  }

  /// Get the device's local network IP address.
  Future<String?> getDeviceIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (!addr.isLoopback) {
            _cachedDeviceIp = addr.address;
            return addr.address;
          }
        }
      }
    } catch (e) {
      _logWarn('Failed to determine device IP: $e');
    }
    return null;
  }

  int _normalizePort(int value) {
    if (value < 1024 || value > 65535) return defaultPort;
    return value;
  }

  /// Fixed-length SHA-256 constant-time comparison to avoid timing side
  /// channels on bearer tokens and token lengths.
  static bool constantTimeEquals(String a, String b) {
    final aDigest = sha256.convert(utf8.encode(a)).bytes;
    final bDigest = sha256.convert(utf8.encode(b)).bytes;
    int diff = 0;
    for (int i = 0; i < aDigest.length; i++) {
      diff |= aDigest[i] ^ bDigest[i];
    }
    return diff == 0;
  }

  bool _isValidLoopbackHost(HttpRequest request) {
    if (allInterfaces.value) return true;
    final hostHeader = request.headers.value(HttpHeaders.hostHeader);
    if (hostHeader == null || hostHeader.trim().isEmpty) return false;
    final normalized = hostHeader.trim().toLowerCase();
    final p = port.value;
    return normalized == '127.0.0.1:$p' ||
        normalized == 'localhost:$p' ||
        normalized == '[::1]:$p';
  }

  bool _isAuthorized(HttpRequest request) {
    if (!isAuthRequired) return true;
    final expected = authToken.value;
    if (expected.isEmpty) return false;
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.startsWith('Bearer ')) return false;
    final supplied = header.substring(7).trim();
    return constantTimeEquals(supplied, expected);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    _applyCorsHeaders(request, request.response);

    if (!_isValidLoopbackHost(request)) {
      await _writeError(
        request.response,
        HttpStatus.forbidden,
        'Invalid Host header for loopback API server.',
        type: 'invalid_request_error',
        code: 'invalid_host',
      );
      return;
    }

    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.noContent;
      await _safeClose(request.response);
      return;
    }

    try {
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/healthz') {
        await _writeJson(request.response, _healthJson());
        return;
      }

      if (!_isAuthorized(request)) {
        await _writeError(
          request.response,
          HttpStatus.unauthorized,
          'Missing or invalid API key. Pass Authorization: Bearer <token>.',
          type: 'authentication_error',
          code: 'invalid_api_key',
        );
        return;
      }

      if (request.method == 'GET' && path == '/v1/models') {
        await _writeJson(request.response, _modelsJson());
        return;
      }

      if (request.method == 'POST' && path == '/v1/chat/completions') {
        await _handleChatCompletions(request);
        return;
      }

      await _writeError(
        request.response,
        HttpStatus.notFound,
        'No route for `${request.method} $path`.',
        type: 'invalid_request_error',
        code: 'not_found',
      );
    } on _OpenAiRequestException catch (e) {
      await _writeError(
        request.response,
        e.statusCode,
        e.message,
        type: 'invalid_request_error',
        param: e.param,
      );
    } catch (e) {
      _logError('Unexpected error handling ${request.method} ${request.uri.path}: $e');
      await _writeError(
        request.response,
        HttpStatus.internalServerError,
        'Unexpected server error.',
        type: 'server_error',
      );
    }
  }

  Map<String, dynamic> _healthJson() {
    if (isAuthRequired) {
      return {
        'status': 'ok',
        'ready': hasLoadedModel,
        'busy': isBusy,
        'auth_required': true,
      };
    }
    return {
      'status': 'ok',
      'ready': hasLoadedModel,
      'model': hasLoadedModel ? modelId : null,
      'busy': isBusy,
      'auth_required': false,
      'host': host,
      'port': port.value,
      'base_url': baseUrl,
    };
  }

  Map<String, dynamic> _modelsJson() {
    final data = hasLoadedModel
        ? [
            {
              'id': modelId,
              'object': 'model',
              'created': 0,
              'owned_by': 'ownmind',
            },
          ]
        : <Map<String, dynamic>>[];

    return {'object': 'list', 'data': data};
  }

  Future<void> _handleChatCompletions(HttpRequest request) async {
    if (!hasLoadedModel) {
      await _writeError(
        request.response,
        HttpStatus.serviceUnavailable,
        'No model loaded. Load a model in OwnMind first.',
        type: 'invalid_request_error',
        code: 'model_not_loaded',
      );
      return;
    }

    if (isBusy) {
      await _writeError(
        request.response,
        HttpStatus.tooManyRequests,
        'Another generation is already in progress. Retry shortly.',
        type: 'server_error',
        code: 'busy',
      );
      return;
    }

    // Acquire lock BEFORE awaiting body read to eliminate TOCTOU race.
    _requestInFlight = true;
    try {
      final body = await _readJsonObject(request);
      final chatRequest = _parseChatCompletionRequest(body);

      if (chatRequest.stream) {
        await _streamChatCompletion(request.response, chatRequest);
        return;
      }

      final payload = await _createChatCompletion(
        request.response,
        chatRequest,
      );
      if (payload != null) {
        await _writeJson(request.response, payload);
      } else {
        await _safeClose(request.response);
      }
    } finally {
      _requestInFlight = false;
    }
  }

  Future<Map<String, dynamic>?> _createChatCompletion(
    HttpResponse response,
    _ChatCompletionRequest request,
  ) async {
    final created = _unixSeconds();
    final id = _completionId();
    final buffer = StringBuffer();
    String finishReason = 'stop';
    bool clientDisconnected = false;
    bool streamFinished = false;
    String? activeGenId;

    unawaited(
      response.done.then((_) {
        if (!streamFinished) {
          clientDisconnected = true;
          final genId = activeGenId;
          if (genId != null) {
            unawaited(_llm.stopGeneration(expectedGenerationId: genId));
          }
        }
      }).catchError((Object e) {
        if (!streamFinished) {
          clientDisconnected = true;
          _logWarn('Non-streaming client disconnected: $e');
          final genId = activeGenId;
          if (genId != null) {
            unawaited(_llm.stopGeneration(expectedGenerationId: genId));
          }
        }
      }),
    );

    try {
      final stream = _llm.generateChatCompletionChunks(
        messages: request.messages,
        params: request.params,
      );
      scheduleMicrotask(() {
        if (!streamFinished && activeGenId == null) {
          activeGenId = _llm.activeGenerationId;
        }
      });
      await for (final chunk in stream) {
        activeGenId ??= _llm.activeGenerationId;
        if (clientDisconnected) break;
        if (chunk.finishReason != null && chunk.finishReason!.isNotEmpty) {
          finishReason = chunk.finishReason!;
        }
        buffer.write(chunk.text);
      }
    } finally {
      streamFinished = true;
    }

    if (clientDisconnected) return null;

    final content = buffer.toString().trim();
    final usage = await _usageJson(request.messages, content);

    return {
      'id': id,
      'object': 'chat.completion',
      'created': created,
      'model': modelId,
      'choices': [
        {
          'index': 0,
          'message': {'role': 'assistant', 'content': content},
          'finish_reason': finishReason,
        },
      ],
      'usage': usage,
    };
  }

  Future<void> _streamChatCompletion(
    HttpResponse response,
    _ChatCompletionRequest request,
  ) async {
    final created = _unixSeconds();
    final id = _completionId();
    bool clientDisconnected = false;
    bool streamFinished = false;
    String? activeGenId;

    void cancelIfActive() {
      if (!streamFinished) {
        clientDisconnected = true;
        final genId = activeGenId;
        if (genId != null) {
          unawaited(_llm.stopGeneration(expectedGenerationId: genId));
        }
      }
    }

    unawaited(
      response.done.then((_) {
        cancelIfActive();
      }).catchError((Object e) {
        _logWarn('Streaming client disconnected: $e');
        cancelIfActive();
      }),
    );

    response.statusCode = HttpStatus.ok;
    response.headers
      ..contentType = ContentType('text', 'event-stream', charset: 'utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..set(HttpHeaders.connectionHeader, 'keep-alive');

    Future<bool> writeEvent(Map<String, dynamic> payload) async {
      if (clientDisconnected) return false;
      try {
        response.write('data: ${jsonEncode(payload)}\n\n');
        await response.flush();
        return true;
      } catch (e) {
        _logWarn('Failed writing SSE chunk: $e');
        clientDisconnected = true;
        final genId = activeGenId;
        if (!streamFinished && genId != null) {
          await _llm.stopGeneration(expectedGenerationId: genId);
        }
        return false;
      }
    }

    final ok = await writeEvent(
      _streamChunk(id: id, created: created, delta: {'role': 'assistant'}),
    );
    if (!ok) {
      streamFinished = true;
      await _safeClose(response);
      return;
    }

    String finishReason = 'stop';
    final fullText = StringBuffer();

    try {
      final stream = _llm.generateChatCompletionChunks(
        messages: request.messages,
        params: request.params,
      );
      scheduleMicrotask(() {
        if (!streamFinished && activeGenId == null) {
          activeGenId = _llm.activeGenerationId;
        }
      });
      await for (final chunk in stream) {
        activeGenId ??= _llm.activeGenerationId;
        if (clientDisconnected) break;
        if (chunk.finishReason != null && chunk.finishReason!.isNotEmpty) {
          finishReason = chunk.finishReason!;
        }
        if (chunk.text.isEmpty) continue;
        fullText.write(chunk.text);
        final wrote = await writeEvent(
          _streamChunk(
            id: id,
            created: created,
            delta: {'content': chunk.text},
          ),
        );
        if (!wrote) break;
      }
      // Mark stream finished immediately after await-for exits so late
      // response.done callbacks cannot cancel a subsequent generation.
      streamFinished = true;

      if (!clientDisconnected) {
        await writeEvent(
          _streamChunk(
            id: id,
            created: created,
            delta: <String, dynamic>{},
            finishReason: finishReason,
          ),
        );
        if (request.includeUsage) {
          final usage = await _usageJson(request.messages, fullText.toString());
          await writeEvent({
            'id': id,
            'object': 'chat.completion.chunk',
            'created': created,
            'model': modelId,
            'choices': <Map<String, dynamic>>[],
            'usage': usage,
          });
        }
        response.write('data: [DONE]\n\n');
        await response.flush();
      }
    } catch (e) {
      streamFinished = true;
      _logError('Streaming generation failed: $e');
      if (!clientDisconnected) {
        await writeEvent({
          'error': {
            'message': 'Model generation failed.',
            'type': 'server_error',
            'param': null,
            'code': 'generation_failed',
          },
        });
        try {
          response.write('data: [DONE]\n\n');
        } catch (_) {}
      }
    } finally {
      streamFinished = true;
      await _safeClose(response);
    }
  }

  Future<void> _safeClose(HttpResponse response) async {
    try {
      await response.close();
    } catch (_) {}
  }

  Map<String, dynamic> _streamChunk({
    required String id,
    required int created,
    required Map<String, dynamic> delta,
    String? finishReason,
  }) {
    return {
      'id': id,
      'object': 'chat.completion.chunk',
      'created': created,
      'model': modelId,
      'choices': [
        {'index': 0, 'delta': delta, 'finish_reason': finishReason},
      ],
    };
  }

  _ChatCompletionRequest _parseChatCompletionRequest(
    Map<String, dynamic> body,
  ) {
    if (body['tools'] is List && (body['tools'] as List).isNotEmpty) {
      throw const _OpenAiRequestException(
        'Tool calling is not supported by this local API server yet.',
        param: 'tools',
      );
    }

    final rawMessages = body['messages'];
    if (rawMessages is! List || rawMessages.isEmpty) {
      throw const _OpenAiRequestException(
        '`messages` must be a non-empty array.',
        param: 'messages',
      );
    }
    if (rawMessages.length > maxMessagesCount) {
      throw const _OpenAiRequestException(
        '`messages` array cannot contain more than $maxMessagesCount entries.',
        param: 'messages',
      );
    }

    final messages = rawMessages
        .map((raw) => _parseMessage(raw))
        .toList(growable: false);

    final maxTokens =
        _readInt(body['max_completion_tokens'], 'max_completion_tokens') ??
        _readInt(body['max_tokens'], 'max_tokens');

    var params = const GenerationParams(penalty: 1.0, topP: 0.95, minP: 0.05);

    if (maxTokens != null) {
      if (maxTokens < 1 || maxTokens > 32768) {
        throw const _OpenAiRequestException(
          '`max_tokens` must be between 1 and 32768.',
          param: 'max_tokens',
        );
      }
      params = params.copyWith(maxTokens: maxTokens);
    }

    final temperature = _readDouble(body['temperature'], 'temperature');
    if (temperature != null) {
      if (temperature < 0.0 || temperature > 2.0) {
        throw const _OpenAiRequestException(
          '`temperature` must be between 0.0 and 2.0.',
          param: 'temperature',
        );
      }
      params = params.copyWith(temp: temperature);
    }

    final topP = _readDouble(body['top_p'], 'top_p');
    if (topP != null) {
      if (topP <= 0.0 || topP > 1.0) {
        throw const _OpenAiRequestException(
          '`top_p` must be between 0.0 (exclusive) and 1.0.',
          param: 'top_p',
        );
      }
      params = params.copyWith(topP: topP);
    }

    final seed = _readInt(body['seed'], 'seed');
    if (seed != null) {
      params = params.copyWith(seed: seed);
    }

    final stops = _parseStop(body['stop']);
    if (stops.isNotEmpty) {
      params = params.copyWith(stopSequences: stops);
    }

    bool includeUsage = false;
    final streamOptions = body['stream_options'];
    if (streamOptions is Map && streamOptions['include_usage'] is bool) {
      includeUsage = streamOptions['include_usage'] as bool;
    }

    return _ChatCompletionRequest(
      messages: messages,
      params: params,
      stream: _readBool(body['stream'], 'stream') ?? false,
      includeUsage: includeUsage,
    );
  }

  LlamaChatMessage _parseMessage(Object? raw) {
    if (raw is! Map) {
      throw const _OpenAiRequestException('Each message must be an object.');
    }

    final roleRaw = raw['role'];
    final contentRaw = raw['content'];
    if (roleRaw is! String || roleRaw.trim().isEmpty) {
      throw const _OpenAiRequestException(
        'Message role must be a non-empty string.',
        param: 'messages.role',
      );
    }

    final role = switch (roleRaw) {
      'developer' || 'system' => LlamaChatRole.system,
      'user' => LlamaChatRole.user,
      'assistant' => LlamaChatRole.assistant,
      'tool' => LlamaChatRole.tool,
      _ => throw _OpenAiRequestException(
          'Unsupported message role `$roleRaw`.',
          param: 'messages.role',
        ),
    };

    final content = _parseMessageContent(contentRaw);
    return LlamaChatMessage.fromText(role: role, text: content);
  }

  String _parseMessageContent(Object? raw) {
    if (raw == null) return '';
    if (raw is String) return raw;
    if (raw is List) {
      final buffer = StringBuffer();
      for (final part in raw) {
        if (part is! Map) {
          throw const _OpenAiRequestException(
            'Message content parts must be objects.',
          );
        }
        final type = part['type'];
        if (type == 'text' && part['text'] is String) {
          buffer.write(part['text'] as String);
        } else {
          throw const _OpenAiRequestException(
            'Only text message content is supported by this local API server.',
            param: 'messages.content',
          );
        }
      }
      return buffer.toString();
    }
    throw const _OpenAiRequestException(
      'Message content must be a string or text content parts.',
      param: 'messages.content',
    );
  }

  List<String> _parseStop(Object? raw) {
    if (raw == null) return const [];
    if (raw is String) return [raw];
    if (raw is List && raw.every((item) => item is String)) {
      if (raw.length > maxStopSequences) {
        throw const _OpenAiRequestException(
          '`stop` array cannot contain more than $maxStopSequences sequences.',
          param: 'stop',
        );
      }
      return raw.cast<String>();
    }
    throw const _OpenAiRequestException(
      '`stop` must be a string or an array of strings.',
      param: 'stop',
    );
  }

  int? _readInt(Object? raw, String param) {
    if (raw == null) return null;
    if (raw is int) return raw;
    throw _OpenAiRequestException('`$param` must be an integer.', param: param);
  }

  double? _readDouble(Object? raw, String param) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble();
    throw _OpenAiRequestException('`$param` must be a number.', param: param);
  }

  bool? _readBool(Object? raw, String param) {
    if (raw == null) return null;
    if (raw is bool) return raw;
    throw _OpenAiRequestException('`$param` must be a boolean.', param: param);
  }

  Future<Map<String, dynamic>> _readJsonObject(HttpRequest request) async {
    final declaredLength = request.contentLength;
    if (declaredLength > maxRequestBodyBytes) {
      throw const _OpenAiRequestException(
        'Request body exceeds maximum allowed size (2 MB).',
        statusCode: HttpStatus.requestEntityTooLarge,
      );
    }

    final bytes = BytesBuilder(copy: false);
    final deadline = DateTime.now().add(bodyReadTimeout);
    try {
      final stream = request.timeout(
        bodyReadTimeout,
        onTimeout: (sink) => sink.addError(
          TimeoutException('Request body read timed out.'),
        ),
      );
      await for (final chunk in stream) {
        if (DateTime.now().isAfter(deadline)) {
          throw TimeoutException('Request body read timed out.');
        }
        bytes.add(chunk);
        if (bytes.length > maxRequestBodyBytes) {
          throw const _OpenAiRequestException(
            'Request body exceeds maximum allowed size (2 MB).',
            statusCode: HttpStatus.requestEntityTooLarge,
          );
        }
      }
    } on TimeoutException {
      _logWarn('Request body read timed out after ${bodyReadTimeout.inSeconds}s.');
      throw const _OpenAiRequestException(
        'Request body read timed out.',
        statusCode: HttpStatus.requestTimeout,
      );
    }

    try {
      final raw = utf8.decode(bytes.takeBytes());
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      throw const _OpenAiRequestException('Request body must be valid JSON.');
    }
    throw const _OpenAiRequestException('Request body must be a JSON object.');
  }

  Future<Map<String, int>> _usageJson(
    List<LlamaChatMessage> messages,
    String completion,
  ) async {
    final promptText = messages
        .map((m) => '${m.role.name}: ${m.content}')
        .join('\n');
    final promptTokens = await _llm.countTokens(promptText);
    final completionTokens = await _llm.countTokens(completion);
    return {
      'prompt_tokens': promptTokens,
      'completion_tokens': completionTokens,
      'total_tokens': promptTokens + completionTokens,
    };
  }

  Future<void> _writeJson(
    HttpResponse response,
    Map<String, dynamic> body, {
    int statusCode = HttpStatus.ok,
  }) async {
    response.headers.contentType ??= ContentType.json;
    response.statusCode = statusCode;
    response.write(jsonEncode(body));
    await response.close();
  }

  Future<void> _writeError(
    HttpResponse response,
    int statusCode,
    String message, {
    String type = 'invalid_request_error',
    String? code,
    String? param,
  }) {
    return _writeJson(response, {
      'error': {'message': message, 'type': type, 'param': param, 'code': code},
    }, statusCode: statusCode);
  }

  /// Applies CORS strictly only for explicitly configured origins (no blind `*`).
  void _applyCorsHeaders(HttpRequest request, HttpResponse response) {
    final rawAllowed = allowedOrigins.value.trim();
    if (rawAllowed.isEmpty) return;

    final origin = request.headers.value('origin');
    if (origin == null || origin.isEmpty) return;

    final allowedSet = rawAllowed
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();

    if (allowedSet.contains(origin)) {
      response.headers
        ..set(HttpHeaders.accessControlAllowOriginHeader, origin)
        ..set(HttpHeaders.varyHeader, 'Origin')
        ..set(HttpHeaders.accessControlAllowMethodsHeader, 'GET, POST, OPTIONS')
        ..set(
          HttpHeaders.accessControlAllowHeadersHeader,
          'authorization, content-type',
        );
    }
  }

  int _unixSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  String _completionId() {
    final rng = Random.secure();
    final suffix = List<int>.generate(6, (_) => rng.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return 'chatcmpl-${DateTime.now().microsecondsSinceEpoch}-$suffix';
  }

  @override
  Future<void> onClose() async {
    await stop();
    super.onClose();
  }
}

class _ChatCompletionRequest {
  final List<LlamaChatMessage> messages;
  final GenerationParams params;
  final bool stream;
  final bool includeUsage;

  const _ChatCompletionRequest({
    required this.messages,
    required this.params,
    required this.stream,
    required this.includeUsage,
  });
}

class _OpenAiRequestException implements Exception {
  final String message;
  final String? param;
  final int statusCode;

  const _OpenAiRequestException(
    this.message, {
    this.param,
    this.statusCode = HttpStatus.badRequest,
  });
}
