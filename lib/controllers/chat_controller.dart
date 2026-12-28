import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';

import '../models/attachment_model.dart';
import '../models/chat_model.dart';
import '../models/message_model.dart';
import '../services/attachment_fitter.dart';
import '../services/attachment_reader.dart';
import '../services/llm_service.dart';
import '../services/chat_storage_service.dart';
import '../services/knowledge_service.dart';

class ChatController extends GetxController {
  final LlmService _llm = Get.find<LlmService>();
  final ChatStorageService _storage = Get.find<ChatStorageService>();
  final KnowledgeService _knowledge = Get.find<KnowledgeService>();

  final chats = <ChatModel>[].obs;
  final activeChatId = RxnString();
  final isGenerating = false.obs;
  final streamedResponse = ''.obs;
  final temperature = 0.7.obs;
  final systemPrompt = ''.obs;

  /// Files that will be sent with the next message.
  final pendingAttachments = <AttachmentModel>[].obs;
  final isReadingAttachments = false.obs;

  StreamSubscription<String>? _genSub;

  @override
  void onInit() {
    super.onInit();
    _loadChats();
    temperature.value = _storage.defaultTemperature;
    systemPrompt.value = _storage.globalSystemPrompt;
  }

  void _loadChats() {
    chats.value = _storage.getAllChats();
  }

  ChatModel? get activeChat {
    if (activeChatId.value == null) return null;
    try {
      return chats.firstWhere((c) => c.id == activeChatId.value);
    } catch (_) {
      return null;
    }
  }

  /// Create a new chat and switch to it.
  void newChat() {
    final chat = ChatModel(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      systemPrompt: systemPrompt.value,
    );
    chats.insert(0, chat);
    _storage.saveChat(chat);
    activeChatId.value = chat.id;
  }

  /// Switch to an existing chat.
  void switchChat(String id) {
    activeChatId.value = id;
    final chat = activeChat;
    if (chat != null) {
      systemPrompt.value = chat.systemPrompt;
    }
  }

  /// Delete a chat.
  void deleteChat(String id) {
    chats.removeWhere((c) => c.id == id);
    _storage.deleteChat(id);
    if (activeChatId.value == id) {
      activeChatId.value = chats.isNotEmpty ? chats.first.id : null;
    }
  }

  /// Let the user pick files to send with the next message.
  Future<void> pickAttachments() async {
    if (isReadingAttachments.value) return;
    isReadingAttachments.value = true;
    final errors = <String>[];
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      for (final file in result?.files ?? const <PlatformFile>[]) {
        try {
          pendingAttachments.add(
            await readAttachment(file.path!, name: file.name),
          );
        } on AttachmentException catch (e) {
          errors.add('${file.name}: ${e.message}');
        } catch (_) {
          errors.add('${file.name}: The file could not be read.');
        } finally {
          await deletePickerCopy(file.path);
        }
      }
    } catch (e) {
      errors.add(e.toString());
    } finally {
      isReadingAttachments.value = false;
    }
    if (errors.isNotEmpty) {
      Get.snackbar(
        'Not Attached',
        errors.join('\n'),
        snackPosition: SnackPosition.TOP,
      );
    }
  }

  void removeAttachment(AttachmentModel attachment) {
    pendingAttachments.remove(attachment);
  }

  /// Send a user message and stream AI response.
  Future<void> sendMessage(String text, {String? modelFilename}) async {
    if (text.trim().isEmpty && pendingAttachments.isEmpty) return;
    final chat = activeChat;
    if (chat == null) return;

    // Add user message
    final userMsg = MessageModel(
      role: MessageRole.user,
      content: text.trim(),
      attachments: pendingAttachments.toList(),
    );
    pendingAttachments.clear();
    chat.messages.add(userMsg);
    chat.autoTitle();
    chat.updatedAt = DateTime.now();

    // Lock model to this chat on first message
    if (chat.modelId.isEmpty && modelFilename != null) {
      chat.modelId = modelFilename;
    }

    _storage.saveChat(chat);
    chats.refresh();

    final earlierMessages = chat.messages
        .where((m) => !m.isSystem && m != userMsg)
        .map(_withoutPassages)
        .toList();
    final chatSystemPrompt = chat.systemPrompt.isNotEmpty
        ? chat.systemPrompt
        : systemPrompt.value;

    // Start generation
    isGenerating.value = true;
    streamedResponse.value = '';

    final aiMsg = MessageModel(role: MessageRole.assistant, content: '');
    chat.messages.add(aiMsg);
    chats.refresh();

    try {
      final contextSize = await _llm.getContextSize();
      userMsg.attachments.addAll(
        await _knowledge.findPassages(userMsg.content, contextSize),
      );
      final messages = [...earlierMessages, userMsg];
      await fitAttachments(
        messages,
        systemPrompt: chatSystemPrompt,
        contextSize: contextSize,
        countTokens: _llm.countTokens,
      );
      chats.refresh();
      if (!isGenerating.value) return; // Stopped while preparing the files

      final stream = _llm.generate(
        messages: messages.map((m) => m.toLlamaMessage()).toList(),
        systemPrompt: chatSystemPrompt,
        temperature: temperature.value,
      );

      await for (final token in stream) {
        streamedResponse.value += token;
        aiMsg.content = streamedResponse.value;
        // Throttle UI refreshes
        chats.refresh();
      }
    } catch (e) {
      if (aiMsg.content.isEmpty) {
        aiMsg.content = '⚠ Error: ${e.toString()}';
      }
    } finally {
      // Clean up any trailing stop tokens or whitespace
      aiMsg.content = aiMsg.content
          .replaceAll(RegExp(
            r'<\|end\|>|<\|eot_id\|>|<\|endoftext\|>|<\|im_end\|>|<\|im_start\|>'
            r'|<end_of_turn>|<start_of_turn>|<\|assistant\|>|<\|user\|>|<\|system\|>'
            r'|<\|pad\|>|</s>|<s>|\[INST\]|\[/INST\]|\[end\]'
          ), '')
          .trim();
      isGenerating.value = false;
      streamedResponse.value = '';
      chat.updatedAt = DateTime.now();
      _storage.saveChat(chat);
      chats.refresh();
    }
  }

  /// Leaves out what was looked up for an earlier question, to save room.
  MessageModel _withoutPassages(MessageModel message) => MessageModel(
    role: message.role,
    content: message.content,
    attachments: [
      for (final attachment in message.attachments)
        if (!attachment.isPassage) attachment,
    ],
  );

  /// Stop current generation.
  void stopGeneration() {
    _llm.stopGeneration();
    isGenerating.value = false;
  }

  /// Update the system prompt for the active chat.
  void updateSystemPrompt(String prompt) {
    systemPrompt.value = prompt;
    final chat = activeChat;
    if (chat != null) {
      chat.systemPrompt = prompt;
      _storage.saveChat(chat);
    }
  }

  /// Set and persist the global system prompt.
  void setGlobalSystemPrompt(String prompt) {
    systemPrompt.value = prompt;
    _storage.globalSystemPrompt = prompt;
  }

  /// Clear global system prompt.
  void clearGlobalSystemPrompt() {
    systemPrompt.value = '';
    _storage.globalSystemPrompt = '';
  }

  void updateTemperature(double temp) {
    temperature.value = temp;
    _storage.defaultTemperature = temp;
  }

  @override
  void onClose() {
    _genSub?.cancel();
    super.onClose();
  }
}
