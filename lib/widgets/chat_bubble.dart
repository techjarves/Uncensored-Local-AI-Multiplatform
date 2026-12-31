import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:get/get.dart';

import '../controllers/chat_controller.dart';
import '../controllers/model_controller.dart';
import '../controllers/theme_controller.dart';
import '../models/message_model.dart';
import '../services/llm_service.dart';
import '../theme/app_colors.dart';
import 'ownmind_face.dart';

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

  OwnMindIndicatorMode _currentIndicatorMode() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().indicatorMode.value;
    }
    return OwnMindIndicatorMode.face;
  }

  OwnMindFacePack _currentFacePack() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().facePack.value;
    }
    return OwnMindFacePack.capsule;
  }

  OwnMindThinkingStyle _currentThinkingStyle() {
    if (Get.isRegistered<ThemeController>()) {
      return Get.find<ThemeController>().thinkingStyle.value;
    }
    return OwnMindThinkingStyle.matrixSweep;
  }

  String _activeModelLabel() {
    if (Get.isRegistered<LlmService>()) {
      final llm = Get.find<LlmService>();
      final fname = llm.loadedModelFilename;
      if (fname.isNotEmpty) {
        if (Get.isRegistered<ModelController>()) {
          final info = Get.find<ModelController>().getModelInfo(fname);
          if (info != null && info.name.isNotEmpty) return info.name;
        }
        return fname.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');
      }
    }
    return 'OwnMind';
  }

  @override
  Widget build(BuildContext context) {
    // Hide completely empty non-streaming assistant bubbles.
    if (message.isAssistant && message.content.isEmpty && !isStreaming) {
      return const SizedBox.shrink();
    }

    final isUser = message.isUser;
    final isSmall = MediaQuery.of(context).size.width < 600;
    final hPad = isSmall ? 16.0 : 24.0;

    if (isUser) {
      return Padding(
        padding: EdgeInsets.fromLTRB(hPad, 10, hPad, 6),
        child: _buildUserBubble(context),
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 14),
      child: isStreaming
          ? _buildStreamingAssistantContent(context)
          : _buildAssistantContent(
              context,
              message.content,
              isCurrentlyStreaming: false,
            ),
    );
  }

  Widget _buildUserBubble(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.80,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              decoration: BoxDecoration(
                color: context.bgMsgUser,
                borderRadius: BorderRadius.circular(18),
              ),
              child: SelectableText(
                message.content,
                style: TextStyle(
                  fontSize: 15,
                  color: context.text,
                  height: 1.5,
                  letterSpacing: -0.1,
                ),
              ),
            ),
            if (message.content.isNotEmpty)
              _copyButton(context, message.content, compact: true),
          ],
        ),
      ),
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
        final hasTheme = Get.isRegistered<ThemeController>();
        if (hasTheme) {
          final themeCtrl = Get.find<ThemeController>();
          return Obx(
            () => Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: OwnMindThinkingIndicator(
                label: 'Thinking…',
                mode: themeCtrl.indicatorMode.value,
                style: themeCtrl.thinkingStyle.value,
                facePack: themeCtrl.facePack.value,
                mood: OwnMindFaceMood.thinking,
                size: 26,
                color: context.text,
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: OwnMindThinkingIndicator(
            label: 'Thinking…',
            mode: _currentIndicatorMode(),
            style: _currentThinkingStyle(),
            facePack: _currentFacePack(),
            mood: OwnMindFaceMood.thinking,
            size: 26,
            color: context.text,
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

  Widget _buildAssistantHeader(
    BuildContext context, {
    required bool isCurrentlyStreaming,
  }) {
    final modelName = _activeModelLabel();
    final hasTheme = Get.isRegistered<ThemeController>();

    Widget buildIcon(
      OwnMindIndicatorMode mode,
      OwnMindFacePack pack,
      OwnMindThinkingStyle style,
    ) {
      return OwnMindStatusIcon(
        mode: mode,
        style: style,
        size: 18,
        mood: isCurrentlyStreaming
            ? OwnMindFaceMood.streaming
            : OwnMindFaceMood.idle,
        facePack: pack,
        color: context.text,
        backgroundColor: context.bgCard,
        borderColor: context.text.withValues(alpha: 0.72),
        animate: isCurrentlyStreaming,
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          if (hasTheme)
            Obx(() {
              final tc = Get.find<ThemeController>();
              return buildIcon(
                tc.indicatorMode.value,
                tc.facePack.value,
                tc.thinkingStyle.value,
              );
            })
          else
            buildIcon(
              _currentIndicatorMode(),
              _currentFacePack(),
              _currentThinkingStyle(),
            ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              modelName,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: context.textM,
                letterSpacing: -0.1,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssistantContent(
    BuildContext context,
    String content, {
    required bool isCurrentlyStreaming,
  }) {
    final muted = ThemeController.mutedText(context);
    final codeBlockBg =
        context.isDark ? const Color(0xFF1A1D21) : const Color(0xFFF1F0EC);
    final codeInk =
        context.isDark ? const Color(0xFFF2F1EE) : const Color(0xFF141413);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildAssistantHeader(
          context,
          isCurrentlyStreaming: isCurrentlyStreaming,
        ),
        MarkdownBody(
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
            p: TextStyle(
              fontSize: 15.2,
              color: context.text,
              height: 1.65,
              letterSpacing: -0.1,
            ),
            h1: AppColors.serifStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              color: context.text,
              letterSpacing: -0.3,
              height: 1.35,
            ),
            h2: AppColors.serifStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: context.text,
              letterSpacing: -0.25,
              height: 1.35,
            ),
            h3: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: context.text,
              height: 1.4,
            ),
            strong: TextStyle(
              fontWeight: FontWeight.w600,
              color: context.text,
            ),
            code: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              color: codeInk,
              backgroundColor: context.isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFECEAE4),
            ),
            codeblockDecoration: BoxDecoration(
              color: codeBlockBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.border),
            ),
            codeblockPadding: const EdgeInsets.all(14),
            blockquoteDecoration: BoxDecoration(
              color: context.bgMsgUser,
              border: Border(
                left: BorderSide(color: context.textM, width: 2.5),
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

        // Subtle action row: Copy + Per-message speed
        if (content.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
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

  Widget _copyButton(
    BuildContext context,
    String text, {
    bool compact = false,
  }) {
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
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 10,
              vertical: 10,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.copy_rounded, size: 14, color: context.textD),
                if (!compact) ...[
                  const SizedBox(width: 6),
                  Text(
                    'Copy',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textD,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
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
            Icon(Icons.speed_rounded, size: 13.5, color: muted),
            const SizedBox(width: 4),
            Text(
              '${speed.toStringAsFixed(1)} t/s',
              style: TextStyle(
                fontSize: 11.5,
                color: muted,
                fontFamily: 'monospace',
              ),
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
          Icon(Icons.speed_rounded, size: 13.5, color: muted),
          const SizedBox(width: 4),
          Text(
            '${speed.toStringAsFixed(1)} t/s',
            style: TextStyle(
              fontSize: 11.5,
              color: muted,
              fontFamily: 'monospace',
            ),
          ),
        ],
      );
    });
  }
}
