import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../services/log_service.dart';
import '../theme/app_colors.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  String _activeFilter = 'ALL';

  @override
  Widget build(BuildContext context) {
    final logService = Get.find<LogService>();

    return Scaffold(
      backgroundColor: context.bg,
      body: Column(
        children: [
          Container(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top,
              left: 4,
              right: 4,
            ),
            decoration: BoxDecoration(
              color: context.bg,
              border: Border(
                bottom: BorderSide(color: context.border, width: 0.5),
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    icon: Icon(Icons.arrow_back_rounded, color: context.text),
                    onPressed: () => Get.back(),
                  ),
                  Text(
                    'App Logs',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: context.text,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: Icon(Icons.copy_rounded, size: 20, color: context.textM),
                    tooltip: 'Copy all logs',
                    onPressed: () {
                      final text = logService.exportAll();
                      Clipboard.setData(ClipboardData(text: text));
                      Get.snackbar(
                        'Copied',
                        'Logs copied (local paths redacted).',
                        snackPosition: SnackPosition.BOTTOM,
                        duration: const Duration(seconds: 2),
                      );
                    },
                  ),
                  IconButton(
                    icon: Icon(Icons.delete_outline_rounded,
                        size: 20, color: context.textM),
                    tooltip: 'Clear logs',
                    onPressed: () => _confirmClear(context, logService),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),

          // Filter chips
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                _chip(context, 'All', 'ALL'),
                _chip(context, 'Info', 'INFO'),
                _chip(context, 'Warnings', 'WARN'),
                _chip(context, 'Errors', 'ERROR'),
              ],
            ),
          ),

          // Log list
          Expanded(
            child: Obx(() {
              final allLogs = logService.logs.toList().reversed.toList();
              final filtered = _activeFilter == 'ALL'
                  ? allLogs
                  : allLogs.where((e) => e.level == _activeFilter).toList();

              if (filtered.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.article_outlined,
                          size: 48, color: context.textM),
                      const SizedBox(height: 16),
                      Text(
                        'No logs yet.',
                        style: TextStyle(color: context.textM, fontSize: 14),
                      ),
                    ],
                  ),
                );
              }

              return ListView.builder(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: filtered.length,
                itemBuilder: (context, index) => _LogTile(entry: filtered[index]),
              );
            }),
          ),

          Container(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 12,
              bottom: MediaQuery.of(context).padding.bottom + 12,
            ),
            decoration: BoxDecoration(
              color: context.bgPanel,
              border: Border(
                top: BorderSide(color: context.border, width: 0.5),
              ),
            ),
            child: SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  final text = logService.exportAll();
                  Clipboard.setData(ClipboardData(text: text));
                  Get.snackbar(
                    'Logs Copied!',
                    'Local paths redacted before copying.',
                    snackPosition: SnackPosition.BOTTOM,
                    duration: const Duration(seconds: 3),
                  );
                },
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Copy Logs to Share'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmClear(BuildContext context, LogService logService) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.bgPanel,
        title: Text('Clear Logs?', style: TextStyle(color: context.text)),
        content: Text(
          'This removes all in-memory diagnostic logs from the current session.',
          style: TextStyle(color: context.textM, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              logService.clear();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, String value) {
    final selected = _activeFilter == value;
    final color = value == 'ERROR'
        ? AppColors.red
        : value == 'WARN'
            ? AppColors.orange
            : value == 'INFO'
                ? AppColors.green
                : AppColors.accent;
    final selectedFg = value == 'WARN' ? const Color(0xFF1A1A1A) : Colors.white;

    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
      child: FilterChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? selectedFg : context.textM,
          ),
        ),
        selected: selected,
        onSelected: (_) => setState(() => _activeFilter = value),
        selectedColor: color,
        backgroundColor: context.bgPanel,
        side: BorderSide(color: selected ? color : context.border),
        showCheckmark: false,
      ),
    );
  }
}

class _LogTile extends StatelessWidget {
  final LogEntry entry;
  const _LogTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final Color levelColor;
    final IconData levelIcon;
    switch (entry.level) {
      case 'ERROR':
        levelColor = AppColors.red;
        levelIcon = Icons.error_outline_rounded;
        break;
      case 'WARN':
        levelColor = AppColors.orange;
        levelIcon = Icons.warning_amber_rounded;
        break;
      default:
        levelColor = AppColors.green;
        levelIcon = Icons.info_outline_rounded;
    }

    final time =
        '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
        '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
        '${entry.timestamp.second.toString().padLeft(2, '0')}';

    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: levelColor.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: levelColor.withValues(alpha: 0.12)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(levelIcon, size: 14, color: levelColor),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      time,
                      style: TextStyle(
                        fontSize: 10,
                        color: context.textM,
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (entry.source != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: levelColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          entry.source!,
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w600,
                            color: levelColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  entry.message,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.text,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
