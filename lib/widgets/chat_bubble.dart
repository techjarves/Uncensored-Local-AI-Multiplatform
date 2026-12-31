import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:get/get.dart';

import '../controllers/chat_controller.dart';
import '../controllers/theme_controller.dart';
import '../models/message_model.dart';
import '../services/llm_service.dart';
import '../theme/app_colors.dart';
import 'typing_indicator.dart';

class ChatBubble extends StatelessWidget {
  final MessageModel message;

  /// If true, this is the last AI message and we show speed info.
  final bool showSpeed;

  /// If true, this assistant message is actively streaming tokens.
  final bool isStreaming;

  const ChatBubble({
    super.key,
    required this.message,
    this.showSpeed = false,
    this.isStreaming = false,
  });

  @override
  Widget build(BuildContext context) {
    // Hide completely empty non-streaming assistant bubbles.
    if (message.isAssistant && message.content.isEmpty && !isStreaming) {
      return const SizedBox.shrink();
    }

    final isUser = message.isUser;
    final isSmall = MediaQuery.of(context).size.width < 600;
    final hPad = isSmall ? 16.0 : 24.0;

    return Container(
      width: double.infinity,
      color: isUser ? Colors.transparent : context.bgMsgAi,
      padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Avatar
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: isUser ? context.textM : ThemeController.accentButtonFill,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              isUser ? Icons.person_rounded : Icons.bolt_rounded,
              size: 16,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 14),

          // Content
          Expanded(
            child: isUser
                ? _buildUserContent(context)
                : isStreaming
                    ? _buildStreamingAssistantContent(context)
                    : _buildAssistantContent(
                        context,
                        message.content,
                        isCurrentlyStreaming: false,
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserContent(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: SelectableText(
            message.content,
            style: TextStyle(
              fontSize: 15,
              color: context.text,
              height: 1.6,
            ),
          ),
        ),
        if (message.content.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: _copyButton(context, message.content),
          ),
      ],
    );
  }

  Widget _buildStreamingAssistantContent(BuildContext context) {
    if (!Get.isRegistered<ChatController>()) {
      return _buildAssistantContent(
        context,
        message.content,
        isCurrentlyStreaming: true,
      );
    }
    final chatCtrl = Get.find<ChatController>();
    return Obx(() {
      final live = chatCtrl.streamingText.value;
      final content = live.isNotEmpty ? live : message.content;
      if (content.isEmpty) {
        return const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TypingIndicator(),
          ),
        );
      }
      return _buildAssistantContent(
        context,
        content,
        isCurrentlyStreaming: true,
      );
    });
  }

  Widget _buildAssistantContent(
    BuildContext context,
    String content, {
    required bool isCurrentlyStreaming,
  }) {
    final muted = ThemeController.mutedText(context);
    final codeBlockBg =
        context.isDark ? const Color(0xFF1E1E2E) : const Color(0xFFF1F5F9);
    final codeInk =
        context.isDark ? const Color(0xFFE6EDF3) : const Color(0xFF0F172A);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: MarkdownBody(
            data: content,
            selectable: true,
            onTapLink: (text, href, title) {
              if (href == null || href.isEmpty) return;
              Clipboard.setData(ClipboardData(text: href));
              if (Get.context != null) {
                Get.snackbar(
                  'Link Copied (Offline Mode)',
                  'OwnMind stays offline. URL copied to clipboard.',
                  snackPosition: SnackPosition.BOTTOM,
                  duration: const Duration(seconds: 2),
                );
              }
            },
            // Block remote image fetches to uphold strict offline privacy guarantees.
            sizedImageBuilder: (config) => Text(
              config.alt ?? config.uri.toString(),
              style: TextStyle(
                fontSize: 13,
                color: context.textM,
                fontStyle: FontStyle.italic,
              ),
            ),
            styleSheet: MarkdownStyleSheet(
              p: TextStyle(fontSize: 15, color: context.text, height: 1.7),
              h1: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: context.text,
              ),
              h2: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: context.text,
              ),
              h3: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: context.text,
              ),
              code: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                color: codeInk,
                backgroundColor: context.isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.black.withValues(alpha: 0.06),
              ),
              codeblockDecoration: BoxDecoration(
                color: codeBlockBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: context.isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : context.border,
                ),
              ),
              codeblockPadding: const EdgeInsets.all(14),
              blockquoteDecoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.08),
                border: const Border(
                  left: BorderSide(color: AppColors.accent, width: 3),
                ),
              ),
              blockquotePadding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              listBullet: TextStyle(color: context.text),
              tableHead: TextStyle(
                fontWeight: FontWeight.w600,
                color: context.text,
                fontSize: 14,
              ),
              tableBody: TextStyle(color: context.text, fontSize: 14),
              tableBorder: TableBorder.all(color: context.border),
              tableCellsPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              horizontalRuleDecoration: BoxDecoration(
                border: Border(top: BorderSide(color: context.border)),
              ),
            ),
          ),
        ),

        // Action row: Copy + Per-message speed
        if (content.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                _copyButton(context, content),
                if (isCurrentlyStreaming || showSpeed) ...[
                  const SizedBox(width: 8),
                  _buildSpeedBadge(context, muted, isCurrentlyStreaming),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _copyButton(BuildContext context, String text) {
    return Semantics(
      button: true,
      label: 'Copy message',
      child: InkWell(
        onTap: () {
          Clipboard.setData(ClipboardData(text: text));
          if (Get.context != null) {
            Get.snackbar(
              'Copied',
              'Message copied to clipboard.',
              snackPosition: SnackPosition.BOTTOM,
              duration: const Duration(seconds: 1),
            );
          }
        },
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.copy_rounded, size: 15, color: context.textM),
                const SizedBox(width: 6),
                Text(
                  'Copy',
                  style: TextStyle(fontSize: 12, color: context.textM),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpeedBadge(
    BuildContext context,
    Color muted,
    bool isCurrentlyStreaming,
  ) {
    if (isCurrentlyStreaming && Get.isRegistered<LlmService>()) {
      final llm = Get.find<LlmService>();
      return Obx(() {
        final speed = llm.tokensPerSecond.value;
        if (speed <= 0) return const SizedBox.shrink();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.speed_rounded, size: 14, color: muted),
            const SizedBox(width: 4),
            Text(
              '${speed.toStringAsFixed(1)} t/s',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ],
        );
      });
    }

    if (!Get.isRegistered<ChatController>()) {
      return const SizedBox.shrink();
    }
    final chatCtrl = Get.find<ChatController>();
    return Obx(() {
      final speed = chatCtrl.speedForMessage(message);
      if (speed == null || speed <= 0) return const SizedBox.shrink();
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.speed_rounded, size: 14, color: muted),
          const SizedBox(width: 4),
          Text(
            '${speed.toStringAsFixed(1)} t/s',
            style: TextStyle(fontSize: 12, color: muted),
          ),
        ],
      );
    });
  }
}
