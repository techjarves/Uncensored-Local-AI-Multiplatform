import 'package:get/get.dart';

class LogEntry {
  final DateTime timestamp;
  final String level; // INFO, WARN, ERROR
  final String message;
  final String? source;

  LogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
    this.source,
  });

  String get formatted {
    final t = '${timestamp.hour.toString().padLeft(2, '0')}:'
        '${timestamp.minute.toString().padLeft(2, '0')}:'
        '${timestamp.second.toString().padLeft(2, '0')}';
    final src = source != null ? ' ($source)' : '';
    return '[$t] [$level]$src $message';
  }
}

class LogService extends GetxService {
  static const int maxLogs = 1000;
  final logs = <LogEntry>[].obs;

  static final RegExp _absUnixPathRegex =
      RegExp(r'/(?:data|storage|Users|home|var|tmp)/[^\s,;:)"\]]+');
  static final RegExp _absWinPathRegex =
      RegExp(r'[A-Za-z]:\\[^\s,;:)"\]]+');

  LogService init() {
    info('App started', source: 'System');
    return this;
  }

  void info(String message, {String? source}) =>
      _add('INFO', message, source);

  void warn(String message, {String? source}) =>
      _add('WARN', message, source);

  void error(String message, {String? source}) =>
      _add('ERROR', message, source);

  void _add(String level, String message, String? source) {
    logs.add(LogEntry(
      timestamp: DateTime.now(),
      level: level,
      message: message,
      source: source,
    ));
    while (logs.length > maxLogs) {
      logs.removeAt(0);
    }
  }

  /// Redacts absolute local filesystem paths while preserving the filename.
  static String redactPaths(String input) {
    return input
        .replaceAllMapped(_absUnixPathRegex, (m) {
          final raw = m.group(0) ?? '';
          final idx = raw.lastIndexOf('/');
          final base = idx >= 0 && idx + 1 < raw.length ? raw.substring(idx + 1) : '';
          return base.isNotEmpty ? '<path>/$base' : '<path>';
        })
        .replaceAllMapped(_absWinPathRegex, (m) {
          final raw = m.group(0) ?? '';
          final idx = raw.lastIndexOf('\\');
          final base = idx >= 0 && idx + 1 < raw.length ? raw.substring(idx + 1) : '';
          return base.isNotEmpty ? '<path>\\$base' : '<path>';
        });
  }

  /// Export all logs as a single string for sharing (paths redacted by default).
  String exportAll({bool redactSensitivePaths = true}) {
    final buf = StringBuffer();
    buf.writeln('=== OwnMind Logs ===');
    buf.writeln('Exported: ${DateTime.now().toIso8601String()}');
    buf.writeln('Total entries: ${logs.length}');
    buf.writeln('');
    for (final entry in logs) {
      final line = entry.formatted;
      buf.writeln(redactSensitivePaths ? redactPaths(line) : line);
    }
    return buf.toString();
  }

  void clear() => logs.clear();
}
