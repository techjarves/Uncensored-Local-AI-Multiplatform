import 'dart:math';

import '../models/attachment_model.dart';
import '../models/message_model.dart';
import 'attachment_reader.dart';

/// Shortens the attached files in [messages] so that the conversation fits in
/// the context and leaves room for a reply.
///
/// Small files are kept whole, and the larger ones share the room that is left.
/// Does nothing when [contextSize] is 0, which means that it is not known.
Future<void> fitAttachments(
  List<MessageModel> messages, {
  required String systemPrompt,
  required int contextSize,
  required Future<int> Function(String text) countTokens,
}) async {
  final attachments = [for (final m in messages) ...m.attachments];
  if (attachments.isEmpty || contextSize <= 0) return;

  for (final attachment in attachments) {
    attachment.usedLength = 0;
  }
  final conversation = [
    systemPrompt,
    for (final message in messages) message.toLlamaMessage()['content']!,
  ].join('\n');
  // Each message has markers around it, and each file has a start and an end.
  final markers = 16 * (messages.length + 2) + 48 * attachments.length;
  final replyRoom = min(contextSize ~/ 4, 1024);
  var room =
      contextSize - replyRoom - markers - await countTokens(conversation);

  attachments.sort((a, b) => a.text.length.compareTo(b.text.length));
  for (var i = 0; i < attachments.length; i++) {
    final share = room ~/ (attachments.length - i);
    if (share <= 0) return;
    room -= await _fit(attachments[i], share, countTokens);
  }
}

/// Uses as much of [attachment] as [maxTokens] allows, and returns the tokens.
Future<int> _fit(
  AttachmentModel attachment,
  int maxTokens,
  Future<int> Function(String text) countTokens,
) async {
  final text = attachment.text;
  // Tokens are rarely longer than this, so don't count all of a large file.
  var end = safeCut(text, maxTokens * 8);
  while (end > 0) {
    if (end < text.length) {
      final lineEnd = text.lastIndexOf('\n', end - 1);
      if (lineEnd > end * 0.8) end = lineEnd;
    }
    final tokens = await countTokens(text.substring(0, end));
    if (tokens <= maxTokens) {
      attachment.usedLength = end;
      return tokens;
    }
    end = safeCut(text, (end * maxTokens / tokens * 0.98).floor());
  }
  return 0;
}
