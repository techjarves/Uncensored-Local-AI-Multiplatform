import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../services/attachment_reader.dart';
import '../services/knowledge_service.dart';
import '../theme/app_colors.dart';

/// Lets the user choose which documents the AI can look things up in.
class KnowledgeScreen extends StatefulWidget {
  const KnowledgeScreen({super.key});

  @override
  State<KnowledgeScreen> createState() => _KnowledgeScreenState();
}

class _KnowledgeScreenState extends State<KnowledgeScreen> {
  final _knowledge = Get.find<KnowledgeService>();
  bool _isAdding = false;

  Future<void> _addFiles() async {
    setState(() => _isAdding = true);
    final errors = <String>[];
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      for (final file in result?.files ?? const <PlatformFile>[]) {
        try {
          await _knowledge.add(file.path!, name: file.name);
        } on AttachmentException catch (e) {
          errors.add('${file.name}: ${e.message}');
        } catch (_) {
          errors.add('${file.name}: The file could not be added.');
        } finally {
          await deletePickerCopy(file.path);
        }
      }
    } catch (e) {
      errors.add(e.toString());
    }
    if (!mounted) return;
    setState(() => _isAdding = false);
    if (errors.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(errors.join('\n'))));
    }
  }

  Future<void> _remove(KnowledgeDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove from the library?'),
        content: Text(document.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _knowledge.remove(document);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.bg,
      appBar: AppBar(
        backgroundColor: context.bg,
        foregroundColor: context.text,
        title: const Text('Knowledge Library', style: TextStyle(fontSize: 17)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isAdding ? null : _addFiles,
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(_isAdding ? 'Adding…' : 'Add files'),
      ),
      body: Obx(
        () => ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 96),
          children: [
            SwitchListTile(
              title: Text(
                'Use in chats',
                style: TextStyle(color: context.text, fontSize: 14),
              ),
              subtitle: Text(
                'Looks up each question in these documents and gives the best '
                'passages to the model. The chat shows what was used.',
                style: TextStyle(color: context.textD, fontSize: 12),
              ),
              value: _knowledge.isEnabled.value,
              onChanged: _knowledge.setEnabled,
              activeThumbColor: AppColors.accent,
              contentPadding: EdgeInsets.zero,
            ),
            const SizedBox(height: 12),
            if (_knowledge.documents.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(
                  'Add books, manuals or notes on any subject, as text, '
                  'Markdown or PDF files. They stay on this device.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.textM, fontSize: 14),
                ),
              ),
            for (final document in _knowledge.documents)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.menu_book_rounded, color: context.textM),
                title: Text(
                  document.name,
                  style: TextStyle(color: context.text, fontSize: 14),
                ),
                subtitle: Text(
                  _size(document.bytes),
                  style: TextStyle(color: context.textD, fontSize: 12),
                ),
                trailing: IconButton(
                  icon: Icon(Icons.delete_outline, color: context.textM),
                  tooltip: 'Remove',
                  onPressed: () => _remove(document),
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _size(int bytes) => bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
