import 'package:flutter/material.dart';

import '../models/attachment_model.dart';
import '../theme/app_colors.dart';

/// Shows an attached file, and a note when only a part of it was used.
///
/// Passages from the knowledge library open when they are tapped.
class AttachmentChip extends StatelessWidget {
  final AttachmentModel attachment;
  final VoidCallback? onRemove;

  const AttachmentChip({super.key, required this.attachment, this.onRemove});

  @override
  Widget build(BuildContext context) {
    // Before a file is sent, it is not known how much of it will be used.
    final isShortened = onRemove == null && !attachment.isComplete;

    final chip = Container(
      constraints: const BoxConstraints(maxWidth: 280),
      padding: EdgeInsets.fromLTRB(10, 6, onRemove == null ? 10 : 4, 6),
      decoration: BoxDecoration(
        color: context.bgHover,
        border: Border.all(color: context.border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            attachment.isPassage
                ? Icons.menu_book_rounded
                : Icons.description_outlined,
            size: 16,
            color: context.textM,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attachment.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: context.text),
                ),
                if (isShortened)
                  Text(
                    attachment.usedPercent == 0
                        ? 'Too long for this model, not used'
                        : 'Too long, first ${attachment.usedPercent}% used',
                    style: TextStyle(fontSize: 11, color: context.textM),
                  ),
              ],
            ),
          ),
          if (onRemove != null)
            IconButton(
              icon: Icon(Icons.close_rounded, size: 16, color: context.textM),
              onPressed: onRemove,
              tooltip: 'Remove',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
        ],
      ),
    );
    if (!attachment.isPassage) return chip;
    return InkWell(
      onTap: () => _showPassage(context),
      borderRadius: BorderRadius.circular(8),
      child: chip,
    );
  }

  void _showPassage(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(attachment.name, style: const TextStyle(fontSize: 15)),
        content: SingleChildScrollView(child: SelectableText(attachment.text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
