import 'dart:async';
import 'dart:math';

import 'package:get/get.dart';
import 'package:llamadart/llamadart.dart';

import '../models/chat_model.dart';
import '../models/message_model.dart';
import '../services/chat_storage_service.dart';
import '../services/llm_service.dart';

class ChatController extends GetxController {
  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();

  final chats = <ChatModel>[].obs;
  final activeChatId = RxnString();
  final isGenerating = false.obs;
  final streamedResponse = ''.obs;
  final temperature = 0.7.obs;

  /// Active chat's system prompt (kept separate from [globalSystemPrompt]).
  final systemPrompt = ''.obs;

  /// Global default system prompt applied to newly created chats.
  final globalSystemPrompt = ''.obs;

  String? _generatingChatId;
  int _runSeq = 0;
  int? _activeRunId;
  bool _stopRequested = false;

  static final RegExp _stopCleanupRegex = RegExp(
    r'<\|end\|>|<\|eot_id\|>|<\|endoftext\|>|<\|im_end\|>|<\|im_start\|>'
    r'|<end_of_turn>|<start_of_turn>|<\|assistant\|>|<\|user\|>|<\|system\|>'
    r'|<\|pad\|>|</s>|<s>|\[INST\]|\[/INST\]|\[end\]',
  );

  @override
  void onInit() {
    super.onInit();
    _loadChats();
    temperature.value = _storage.defaultTemperature;
    globalSystemPrompt.value = _storage.globalSystemPrompt;
    systemPrompt.value = globalSystemPrompt.value;
  }

  void _loadChats() {
    chats.value = _storage.getAllChats();
  }

  ChatModel? get activeChat {
    final id = activeChatId.value;
    if (id == null) return null;
    for (final c in chats) {
      if (c.id == id) return c;
    }
    return null;
  }

  String _generateId() {
    final rng = Random.secure();
    final rand = List<int>.generate(4, (_) => rng.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${DateTime.now().microsecondsSinceEpoch}_$rand';
  }

  /// Create a new chat inheriting [globalSystemPrompt] and switch to it.
  void newChat() {
    final chat = ChatModel(
      id: _generateId(),
      systemPrompt: globalSystemPrompt.value,
    );
    chats.insert(0, chat);
    unawaited(_storage.saveChat(chat));
    activeChatId.value = chat.id;
    systemPrompt.value = chat.systemPrompt;
  }

  /// Switch to an existing chat without mutating [globalSystemPrompt].
  void switchChat(String id) {
    activeChatId.value = id;
    final chat = activeChat;
    if (chat != null) {
      systemPrompt.value = chat.systemPrompt;
    }
  }

  /// Delete a single chat (stops generation first if that chat is generating
  /// so the `finally` block cannot resurrect it in Hive).
  Future<void> deleteChat(String id) async {
    if (_generatingChatId == id) {
      await stopGeneration();
    }
    chats.removeWhere((c) => c.id == id);
    await _storage.deleteChat(id);
    if (activeChatId.value == id) {
      activeChatId.value = chats.isNotEmpty ? chats.first.id : null;
      final next = activeChat;
      systemPrompt.value =
          next != null ? next.systemPrompt : globalSystemPrompt.value;
    }
  }

  /// Permanently delete ALL chats from both memory and Hive persistence.
  Future<void> deleteAllChats() async {
    await stopGeneration();
    chats.clear();
    activeChatId.value = null;
    streamedResponse.value = '';
    systemPrompt.value = globalSystemPrompt.value;
    await _storage.deleteAllChats();
  }

  /// Send a user message and stream AI response through the unified
  /// chat-template completion API so `temperature` and GGUF templates apply.
  Future<void> sendMessage(String text, {String? modelFilename}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    if (isGenerating.value || _activeRunId != null) return;

    final chat = activeChat;
    if (chat == null) return;

    final userMsg = MessageModel(role: MessageRole.user, content: trimmed);
    chat.messages.add(userMsg);
    chat.autoTitle();
    chat.updatedAt = DateTime.now();

    if (chat.modelId.isEmpty && modelFilename != null) {
      chat.modelId = modelFilename;
    }

    await _storage.saveChat(chat);
    chats.refresh();

    // Build LlamaChatMessage list for template-aware inference.
    // Existing chats strictly retain their own prompt (even if explicitly empty).
    final effectiveSystemPrompt = chat.systemPrompt;
    final historyMaps = chat.messages
        .where((m) => !m.isSystem)
        .map((m) => m.toLlamaMessage())
        .toList();
    final llamaMessages = LlmService.toChatMessages(
      historyMaps,
      systemPrompt: effectiveSystemPrompt,
    );

    final runId = ++_runSeq;
    _activeRunId = runId;
    _generatingChatId = chat.id;
    _stopRequested = false;

    isGenerating.value = true;
    streamedResponse.value = '';

    final aiMsg = MessageModel(role: MessageRole.assistant, content: '');
    chat.messages.add(aiMsg);
    chats.refresh();

    final isLowBit = _llm.lastInspection.value?.isLowBitQuant ?? false;
    final params = GenerationParams(
      temp: temperature.value,
      penalty: isLowBit ? 1.15 : 1.1,
    );

    final refreshWatch = Stopwatch()..start();
    final checkpointWatch = Stopwatch()..start();

    try {
      final stream = _llm.generateChatCompletionChunks(
        messages: llamaMessages,
        params: params,
      );

      await for (final chunk in stream) {
        if (_stopRequested || _activeRunId != runId) break;
        if (chunk.text.isEmpty) continue;

        streamedResponse.value += chunk.text;
        aiMsg.content = streamedResponse.value;

        // Throttle full chat list rebuilds to ~25 fps to avoid jank/battery burn.
        if (refreshWatch.elapsedMilliseconds >= 40) {
          refreshWatch.reset();
          chats.refresh();
        }
        // Periodic crash-resilience checkpoint every 3 seconds.
        if (checkpointWatch.elapsedMilliseconds >= 3000) {
          checkpointWatch.reset();
          if (chats.any((c) => c.id == chat.id)) {
            unawaited(_storage.saveChat(chat));
          }
        }
      }
    } catch (e) {
      if (aiMsg.content.isEmpty) {
        aiMsg.content = '⚠ Generation failed. Please check the model and try again.';
      }
    } finally {
      refreshWatch.stop();
      checkpointWatch.stop();
      aiMsg.content = aiMsg.content.replaceAll(_stopCleanupRegex, '').trim();

      if (_activeRunId == runId) {
        _activeRunId = null;
        _generatingChatId = null;
        _stopRequested = false;
        isGenerating.value = false;
        streamedResponse.value = '';
      }

      // Only persist if the chat still exists (never resurrect a deleted chat).
      if (chats.any((c) => c.id == chat.id)) {
        chat.updatedAt = DateTime.now();
        await _storage.saveChat(chat);
      }
      chats.refresh();
    }
  }

  /// Stop current generation and await engine teardown.
  Future<void> stopGeneration() async {
    _stopRequested = true;
    await _llm.stopGeneration();
  }

  /// Update the system prompt for the active chat only.
  void updateSystemPrompt(String prompt) {
    systemPrompt.value = prompt;
    final chat = activeChat;
    if (chat != null) {
      chat.systemPrompt = prompt;
      unawaited(_storage.saveChat(chat));
    }
  }

  /// Set and persist the global system prompt (does not clobber unrelated chats).
  void setGlobalSystemPrompt(String prompt) {
    globalSystemPrompt.value = prompt;
    _storage.globalSystemPrompt = prompt;
  }

  /// Clear global system prompt.
  void clearGlobalSystemPrompt() {
    globalSystemPrompt.value = '';
    _storage.globalSystemPrompt = '';
  }

  void updateTemperature(double temp) {
    temperature.value = temp;
    _storage.defaultTemperature = temp;
  }

  @override
  void onClose() {
    unawaited(stopGeneration());
    super.onClose();
  }
}
