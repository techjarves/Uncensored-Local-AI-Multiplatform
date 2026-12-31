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

  void _copyLogs(LogService logService) {
    if (logService.logs.isEmpty) return;
    final text = logService.exportAll();
    Clipboard.setData(ClipboardData(text: text));
    Get.snackbar(
      'Logs Copied',
      'Paths and tokens redacted before copying.',
      snackPosition: SnackPosition.BOTTOM,
      duration: const Duration(seconds: 2),
    );
  }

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
              left: 12,
              right: 12,
              bottom: 8,
            ),
            decoration: BoxDecoration(
              color: context.bg,
              border: Border(
                bottom: BorderSide(color: context.borderFaint, width: 1),
              ),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Row(
                children: [
                  Tooltip(
                    message: 'Back',
                    child: Material(
                      color: context.bgCard,
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        onTap: () => Get.back(),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: context.border),
                          ),
                          child: Icon(
                            Icons.arrow_back_rounded,
                            size: 19,
                            color: context.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'App Logs',
                    style: AppColors.serifStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w600,
                      color: context.text,
                      letterSpacing: -0.35,
                    ),
                  ),
                  const Spacer(),
                  Obx(() {
                    final empty = logService.logs.isEmpty;
                    return IconButton(
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 20,
                        color: empty ? context.textD : context.textM,
                      ),
                      tooltip: 'Copy redacted logs',
                      onPressed: empty ? null : () => _copyLogs(logService),
                    );
                  }),
                  Obx(() {
                    final empty = logService.logs.isEmpty;
                    return IconButton(
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 20,
                        color: empty ? context.textD : context.textM,
                      ),
                      tooltip: 'Clear logs',
                      onPressed: empty
                          ? null
                          : () => _confirmClear(context, logService),
                    );
                  }),
                ],
              ),
            ),
          ),

          // Filter chips with live counts
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  children: [
                    SizedBox(
                      height: 52,
                      child: Obx(() {
                        final logs = logService.logs;
                        int infoCount = 0;
                        int warnCount = 0;
                        int errorCount = 0;
                        for (final e in logs) {
                          if (e.level == 'INFO') {
                            infoCount++;
                          } else if (e.level == 'WARN') {
                            warnCount++;
                          } else if (e.level == 'ERROR') {
                            errorCount++;
                          }
                        }
                        return ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          children: [
                            _chip(context, 'All (${logs.length})', 'ALL'),
                            _chip(context, 'Info ($infoCount)', 'INFO'),
                            _chip(context, 'Warnings ($warnCount)', 'WARN'),
                            _chip(context, 'Errors ($errorCount)', 'ERROR'),
                          ],
                        );
                      }),
                    ),

                    // Log list (indexed from tail — no full copy+reverse per notification)
                    Expanded(
                      child: Obx(() {
                        final logs = logService.logs;
                        if (logs.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.article_outlined,
                                  size: 44,
                                  color: context.textD,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No logs recorded yet.',
                                  style: TextStyle(
                                    color: context.textM,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        if (_activeFilter == 'ALL') {
                          final len = logs.length;
                          return ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                            itemCount: len,
                            itemBuilder: (context, index) => _LogTile(
                              entry: logs[len - 1 - index],
                            ),
                          );
                        }

                        final filteredIndices = <int>[];
                        for (int i = logs.length - 1; i >= 0; i--) {
                          if (logs[i].level == _activeFilter) {
                            filteredIndices.add(i);
                          }
                        }

                        if (filteredIndices.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.filter_list_off_rounded,
                                  size: 40,
                                  color: context.textD,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No $_activeFilter logs.',
                                  style: TextStyle(
                                    color: context.textM,
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: () =>
                                      setState(() => _activeFilter = 'ALL'),
                                  child: Text(
                                    'Show All Logs',
                                    style: TextStyle(color: context.text),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        return ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          itemCount: filteredIndices.length,
                          itemBuilder: (context, index) => _LogTile(
                            entry: logs[filteredIndices[index]],
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
          ),

          Container(
            padding: EdgeInsets.only(
              left: 16,
              right: 16,
              top: 12,
              bottom: MediaQuery.of(context).padding.bottom + 12,
            ),
            decoration: BoxDecoration(
              color: context.bg,
              border: Border(
                top: BorderSide(color: context.borderFaint, width: 1),
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: SizedBox(
                  width: double.infinity,
                  child: Obx(() {
                    final empty = logService.logs.isEmpty;
                    return ElevatedButton.icon(
                      onPressed: empty ? null : () => _copyLogs(logService),
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text(
                        'Copy Redacted Logs',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: context.primaryFill,
                        foregroundColor: context.onPrimaryFill,
                        elevation: 0,
                        minimumSize: const Size(0, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    );
                  }),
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
        backgroundColor: context.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text('Clear Logs?', style: TextStyle(color: context.text)),
        content: Text(
          'This removes all in-memory diagnostic logs from the current session.',
          style: TextStyle(color: context.textM, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: context.textM)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              logService.clear();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.redButtonFill,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, String value) {
    final selected = _activeFilter == value;
    final Color selectedBg = value == 'ERROR'
        ? AppColors.redButtonFill
        : value == 'WARN'
            ? AppColors.orange
            : value == 'INFO'
                ? AppColors.greenButtonFill
                : context.primaryFill;
    final Color selectedFg = value == 'WARN'
        ? AppColors.onOrange
        : value == 'ALL'
            ? context.onPrimaryFill
            : Colors.white;

    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
      child: FilterChip(
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? selectedFg : context.textM,
          ),
        ),
        selected: selected,
        onSelected: (_) => setState(() => _activeFilter = value),
        selectedColor: selectedBg,
        backgroundColor: context.bgCard,
        side: BorderSide(color: selected ? selectedBg : context.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
    final Color levelBase;
    final Color levelFg;
    final IconData levelIcon;
    switch (entry.level) {
      case 'ERROR':
        levelBase = AppColors.red;
        levelFg = context.redText;
        levelIcon = Icons.error_outline_rounded;
        break;
      case 'WARN':
        levelBase = AppColors.orange;
        levelFg = context.orangeText;
        levelIcon = Icons.warning_amber_rounded;
        break;
      default:
        levelBase = AppColors.green;
        levelFg = context.greenText;
        levelIcon = Icons.info_outline_rounded;
    }

    final time = '${entry.timestamp.hour.toString().padLeft(2, '0')}:'
        '${entry.timestamp.minute.toString().padLeft(2, '0')}:'
        '${entry.timestamp.second.toString().padLeft(2, '0')}';

    // Redact paths, tokens, and query strings in display as well.
    final safeMessage = LogService.redactForDisplay(entry.message);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: context.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: entry.level == 'INFO'
              ? context.border
              : levelBase.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(levelIcon, size: 15, color: levelFg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      time,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: context.textD,
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (entry.source != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: levelBase.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          entry.source!,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: levelFg,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                SelectableText(
                  safeMessage,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: context.text,
                    height: 1.4,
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
