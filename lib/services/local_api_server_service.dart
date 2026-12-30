import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:llamadart/llamadart.dart';

import 'chat_storage_service.dart';
import 'llm_service.dart';
import 'wakelock_service.dart';

class LocalApiServerService extends GetxService {
  static const defaultHost = '127.0.0.1';
  static const defaultPort = 4891;
  static const maxRequestBodyBytes = 2 * 1024 * 1024; // 2 MB DoS guard
  static const String _wakelockHolder = 'api_server';

  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();

  HttpServer? _server;
  InternetAddress? _boundAddress;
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

  Future<void> start({int? requestedPort, bool forceRestart = false}) async {
    if (isStarting.value) return;

    final nextPort = _normalizePort(requestedPort ?? port.value);
    final targetAddress = allInterfaces.value
        ? InternetAddress.anyIPv4
        : InternetAddress.loopbackIPv4;

    if (!forceRestart &&
        isRunning.value &&
        nextPort == port.value &&
        _boundAddress?.address == targetAddress.address) {
      return;
    }

    // Bind new socket before tearing down old one if only port changed? No,
    // binding same port requires closing first; only restore on distinct port failure.
    final prevServer = _server;
    final prevPort = port.value;
    final prevAddr = _boundAddress;
    if (isRunning.value && prevServer != null) {
      await stop(persist: false);
    }

    isStarting.value = true;
    errorMessage.value = '';

    try {
      if (isAuthRequired && authToken.value.isEmpty) {
        authToken.value = _storage.ensureLocalApiAuthToken();
      }
      if (allInterfaces.value) {
        _cachedDeviceIp = await getDeviceIp();
      }

      _server = await HttpServer.bind(
        targetAddress,
        nextPort,
        shared: false,
      );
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
      } catch (_) {}

      unawaited(
        _server!
            .listen(
              _handleRequest,
              onError: (Object error) {
                errorMessage.value = error.toString();
              },
            )
            .asFuture<void>(),
      );
    } catch (e) {
      _server = null;
      _boundAddress = null;
      isRunning.value = false;
      errorMessage.value = e.toString();

      // Best-effort restore previous working server if switching port/interface failed.
      if (prevServer != null &&
          prevAddr != null &&
          (prevPort != nextPort || prevAddr.address != targetAddress.address)) {
        try {
          _server = await HttpServer.bind(prevAddr, prevPort, shared: false);
          _boundAddress = prevAddr;
          port.value = prevPort;
          isRunning.value = true;
          unawaited(
            _server!
                .listen(
                  _handleRequest,
                  onError: (Object error) {
                    errorMessage.value = error.toString();
                  },
                )
                .asFuture<void>(),
          );
        } catch (_) {}
      }
    } finally {
      isStarting.value = false;
    }
  }

  Future<void> stop({bool persist = true}) async {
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
    } catch (_) {}
  }

  Future<void> setPort(int nextPort) async {
    final normalized = _normalizePort(nextPort);
    if (!isRunning.value) {
      port.value = normalized;
      _storage.localApiServerPort = normalized;
      return;
    }
    final prevPort = port.value;
    await start(requestedPort: normalized, forceRestart: true);
    if (!isRunning.value || port.value != normalized) {
      port.value = prevPort;
      _storage.localApiServerPort = prevPort;
    }
  }

  Future<void> setAllInterfaces(bool value) async {
    final prev = allInterfaces.value;
    allInterfaces.value = value;
    if (value && authToken.value.isEmpty) {
      authToken.value = _storage.ensureLocalApiAuthToken();
    }
    if (value) {
      _cachedDeviceIp = await getDeviceIp();
    }
    if (isRunning.value) {
      await start(forceRestart: true);
      if (!isRunning.value || _boundAddress?.address != (value ? InternetAddress.anyIPv4.address : InternetAddress.loopbackIPv4.address)) {
        allInterfaces.value = prev;
        return;
      }
    }
    _storage.localApiAllInterfaces = value;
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
    } catch (_) {}
    return null;
  }

  int _normalizePort(int value) {
    if (value < 1024 || value > 65535) return defaultPort;
    return value;
  }

  /// Constant-time comparison to avoid timing side channels on bearer tokens.
  static bool constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    int diff = 0;
    for (int i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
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

    if (request.method == 'OPTIONS') {
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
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
    } catch (_) {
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

      await _writeJson(
        request.response,
        await _createChatCompletion(chatRequest),
      );
    } finally {
      _requestInFlight = false;
    }
  }

  Future<Map<String, dynamic>> _createChatCompletion(
    _ChatCompletionRequest request,
  ) async {
    final created = _unixSeconds();
    final id = _completionId();
    final buffer = StringBuffer();
    String finishReason = 'stop';

    await for (final chunk in _llm.generateChatCompletionChunks(
      messages: request.messages,
      params: request.params,
    )) {
      if (chunk.finishReason != null && chunk.finishReason!.isNotEmpty) {
        finishReason = chunk.finishReason!;
      }
      buffer.write(chunk.text);
    }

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

    unawaited(
      response.done.then((_) {
        if (!streamFinished) {
          clientDisconnected = true;
          unawaited(_llm.stopGeneration());
        }
      }).catchError((_) {
        if (!streamFinished) {
          clientDisconnected = true;
          unawaited(_llm.stopGeneration());
        }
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
      } catch (_) {
        clientDisconnected = true;
        await _llm.stopGeneration();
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
      await for (final chunk in _llm.generateChatCompletionChunks(
        messages: request.messages,
        params: request.params,
      )) {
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
    } catch (_) {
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
    await for (final chunk in request) {
      bytes.add(chunk);
      if (bytes.length > maxRequestBodyBytes) {
        throw const _OpenAiRequestException(
          'Request body exceeds maximum allowed size (2 MB).',
          statusCode: HttpStatus.requestEntityTooLarge,
        );
      }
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
