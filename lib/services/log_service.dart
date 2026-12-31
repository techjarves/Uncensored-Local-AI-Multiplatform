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

  static final RegExp _fileUriRegex =
      RegExp(r'file://[^\s,;:)"\]]+', caseSensitive: false);
  static final RegExp _absUnixPathRegex = RegExp(
      r'/(?:data|storage|sdcard|mnt|media|Users|home|var|tmp|opt|root)/[^\s,;:)"\]]+');
  static final RegExp _absWinPathRegex =
      RegExp(r'[A-Za-z]:\\[^\s,;:)"\]]+');
  static final RegExp _authBearerRegex = RegExp(
      r'(Authorization\s*:\s*Bearer\s+)[^\s,;:)"\]]+',
      caseSensitive: false);
  static final RegExp _bearerTokenRegex =
      RegExp(r'\b(Bearer\s+)[A-Za-z0-9._\-~+/]+=*', caseSensitive: false);
  static final RegExp _omTokenRegex = RegExp(r'\bom_[0-9a-fA-F]{8,}\b');
  static final RegExp _urlQueryRegex = RegExp(
      r'(https?://[^\s?,;:)"\]]+)\?[^\s,;:)"\]]+',
      caseSensitive: false);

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
    final entry = LogEntry(
      timestamp: DateTime.now(),
      level: level,
      message: message,
      source: source,
    );
    if (logs.length >= maxLogs) {
      // Single assignAll avoids emitting two RxList notifications per line.
      final trimmed = logs.sublist(logs.length - maxLogs + 1)..add(entry);
      logs.assignAll(trimmed);
    } else {
      logs.add(entry);
    }
  }

  static String _basenamePreserving(String raw, String separator) {
    final idx = raw.lastIndexOf(separator);
    final base = idx >= 0 && idx + 1 < raw.length ? raw.substring(idx + 1) : '';
    return base.isNotEmpty ? '<path>$separator$base' : '<path>';
  }

  /// Redacts absolute local filesystem paths, file:// URIs, Bearer/om_ tokens,
  /// and URL query strings while preserving filenames.
  static String redactPaths(String input) {
    return input
        .replaceAllMapped(_authBearerRegex, (m) => '${m.group(1)}<redacted>')
        .replaceAllMapped(_bearerTokenRegex, (m) => '${m.group(1)}<redacted>')
        .replaceAll(_omTokenRegex, 'om_<redacted>')
        .replaceAllMapped(_urlQueryRegex, (m) => '${m.group(1)}?<redacted>')
        .replaceAllMapped(_fileUriRegex, (m) {
          final raw = m.group(0) ?? '';
          return 'file://${_basenamePreserving(raw, '/')}';
        })
        .replaceAllMapped(
          _absUnixPathRegex,
          (m) => _basenamePreserving(m.group(0) ?? '', '/'),
        )
        .replaceAllMapped(
          _absWinPathRegex,
          (m) => _basenamePreserving(m.group(0) ?? '', '\\'),
        );
  }

  /// Convenience helper for redacting sensitive paths and tokens in UI display.
  static String redactForDisplay(String message) => redactPaths(message);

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
