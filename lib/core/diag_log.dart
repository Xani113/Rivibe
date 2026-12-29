import 'package:flutter/foundation.dart';

enum DiagLevel { info, warn, error }

@immutable
class DiagLogEntry {
  const DiagLogEntry({
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
  });

  final DateTime timestamp;
  final DiagLevel level;
  final String tag;
  final String message;

  String formatLine() {
    final ts = timestamp.toIso8601String().substring(11, 19);
    final lvl = level.name.toUpperCase();
    return '[$ts][$lvl][$tag] $message';
  }
}

/// Lightweight in-memory ring-buffer diagnostic log for on-device debugging
/// without requiring USB/Logcat or third-party telemetry SDKs.
class DiagLog {
  DiagLog._();

  static final DiagLog instance = DiagLog._();

  static const int maxEntries = 150;
  final List<DiagLogEntry> _entries = [];

  List<DiagLogEntry> get entries => List.unmodifiable(_entries);
  int get length => _entries.length;

  void log(DiagLevel level, String tag, String message) {
    final cleanMsg = message.trim();
    if (cleanMsg.isEmpty) return;
    if (_entries.length >= maxEntries) {
      _entries.removeAt(0);
    }
    _entries.add(
      DiagLogEntry(
        timestamp: DateTime.now(),
        level: level,
        tag: tag,
        message: cleanMsg.length > 260 ? '${cleanMsg.substring(0, 260)}...' : cleanMsg,
      ),
    );
  }

  void info(String tag, String message) => log(DiagLevel.info, tag, message);
  void warn(String tag, String message) => log(DiagLevel.warn, tag, message);
  void error(String tag, String message) => log(DiagLevel.error, tag, message);

  String formatReport() {
    if (_entries.isEmpty) return 'RiVibe diagnostic log is empty.';
    return _entries.map((e) => e.formatLine()).join('\n');
  }

  void clear() => _entries.clear();
}
