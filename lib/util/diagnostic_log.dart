import 'dart:async';
import 'dart:io';

class DiagnosticLog {
  DiagnosticLog._();

  static const String _logFilename = 'diagnostics.log';
  static const int _defaultMaxBytes = 128 * 1024;
  static const Duration _flushDebounce = Duration(milliseconds: 200);

  static File? _logFile;
  static int _maxBytes = _defaultMaxBytes;
  static final StringBuffer _pendingBuffer = StringBuffer();
  static Timer? _flushTimer;
  static bool _flushing = false;

  static void install(Directory logDir, {int maxSizeBytes = _defaultMaxBytes}) {
    installToFile(
      File('${logDir.path}${Platform.pathSeparator}$_logFilename'),
      maxSizeBytes: maxSizeBytes,
    );
  }

  static void installToFile(File file, {int maxSizeBytes = _defaultMaxBytes}) {
    flushSync();
    _logFile = file;
    _maxBytes = maxSizeBytes > 256 ? maxSizeBytes : _defaultMaxBytes;
  }

  static void record(String level, String tag, String message) {
    final target = _logFile;
    if (target == null) return;
    final now = DateTime.now().toUtc();
    final ts = '${now.toIso8601String().split('.').first}Z';
    final clean = message.replaceAll('\r', ' ').replaceAll('\n', ' ');
    _pendingBuffer.writeln('[$ts] $level [$tag] $clean');

    final upper = level.toUpperCase();
    if (upper == 'ERROR' || upper == 'FATAL') {
      flushSync();
    } else {
      _scheduleFlush();
    }
  }

  static void recordError(
    String level,
    String tag,
    Object error, [
    StackTrace? stackTrace,
  ]) {
    final stackPreview = stackTrace
            ?.toString()
            .split('\n')
            .take(6)
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .join(' | ') ??
        '';
    final msg = stackPreview.isEmpty ? '$error' : '$error | $stackPreview';
    record(level, tag, msg);
  }

  static void flushSync() {
    _flushTimer?.cancel();
    _flushTimer = null;
    final target = _logFile;
    if (target == null || _pendingBuffer.isEmpty) return;
    final payload = _pendingBuffer.toString();
    _pendingBuffer.clear();
    _writeChunkSync(target, _maxBytes, payload);
  }

  static Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    final target = _logFile;
    if (target == null || _pendingBuffer.isEmpty || _flushing) return;
    _flushing = true;
    try {
      final payload = _pendingBuffer.toString();
      _pendingBuffer.clear();
      await _writeChunkAsync(target, _maxBytes, payload);
    } finally {
      _flushing = false;
      if (_pendingBuffer.isNotEmpty) {
        _scheduleFlush();
      }
    }
  }

  static List<String> readRecent({int maxLines = 50, File? fileOverride}) {
    if (fileOverride == null) flushSync();
    final target = fileOverride ?? _logFile;
    if (target == null) return const [];
    if (identical(target, _logFile) && _pendingBuffer.isNotEmpty) {
      flushSync();
    }
    if (!target.existsSync()) return const [];
    try {
      final lines = target.readAsLinesSync();
      if (maxLines > 0 && lines.length > maxLines) {
        return lines.sublist(lines.length - maxLines);
      }
      return lines;
    } catch (_) {
      return const [];
    }
  }

  static void _scheduleFlush() {
    if (_flushTimer != null) return;
    _flushTimer = Timer(_flushDebounce, () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  static void _writeChunkSync(File target, int limitBytes, String payload) {
    try {
      target.parent.createSync(recursive: true);
      final existingLen = target.existsSync() ? target.lengthSync() : 0;
      if (existingLen >= limitBytes) {
        _rotateSync(target);
      }
      if (existingLen + payload.length > limitBytes && payload.isNotEmpty) {
        final buf = StringBuffer();
        var currentLen = target.existsSync() ? target.lengthSync() : 0;
        for (final line in payload.split('\n')) {
          if (line.isEmpty) continue;
          final entry = '$line\n';
          if (currentLen >= limitBytes) {
            if (buf.isNotEmpty) {
              target.writeAsStringSync(buf.toString(),
                  mode: FileMode.append, flush: true);
              buf.clear();
            }
            _rotateSync(target);
            currentLen = 0;
          }
          buf.write(entry);
          currentLen += entry.length;
        }
        if (buf.isNotEmpty) {
          target.writeAsStringSync(buf.toString(),
              mode: FileMode.append, flush: true);
        }
        return;
      }
      target.writeAsStringSync(payload, mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static void _rotateSync(File target) {
    final backup = File('${target.path}.1');
    if (backup.existsSync()) backup.deleteSync();
    if (target.existsSync()) target.renameSync(backup.path);
  }

  static Future<void> _writeChunkAsync(
    File target,
    int limitBytes,
    String payload,
  ) async {
    try {
      await target.parent.create(recursive: true);
      if (await target.exists() && await target.length() >= limitBytes) {
        final backup = File('${target.path}.1');
        if (await backup.exists()) await backup.delete();
        await target.rename(backup.path);
      }
      await target.writeAsString(payload, mode: FileMode.append);
    } catch (_) {}
  }
}
