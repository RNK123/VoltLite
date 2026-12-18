import 'dart:io';

class DiagnosticLog {
  DiagnosticLog._();

  static const String _logFilename = 'diagnostics.log';
  static const int _defaultMaxBytes = 128 * 1024;

  static File? _logFile;
  static int _maxBytes = _defaultMaxBytes;

  static void install(Directory logDir, {int maxSizeBytes = _defaultMaxBytes}) {
    installToFile(
      File('${logDir.path}${Platform.pathSeparator}$_logFilename'),
      maxSizeBytes: maxSizeBytes,
    );
  }

  static void installToFile(File file, {int maxSizeBytes = _defaultMaxBytes}) {
    _logFile = file;
    _maxBytes = maxSizeBytes > 256 ? maxSizeBytes : _defaultMaxBytes;
  }

  static void record(String level, String tag, String message) {
    final target = _logFile;
    if (target == null) return;
    _write(target, _maxBytes, level, tag, message);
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

  static List<String> readRecent({int maxLines = 50, File? fileOverride}) {
    final target = fileOverride ?? _logFile;
    if (target == null || !target.existsSync()) return const [];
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

  static void _write(
    File target,
    int limitBytes,
    String level,
    String tag,
    String message,
  ) {
    try {
      target.parent.createSync(recursive: true);
      if (target.existsSync() && target.lengthSync() >= limitBytes) {
        final backup = File('${target.path}.1');
        if (backup.existsSync()) backup.deleteSync();
        target.renameSync(backup.path);
      }
      final now = DateTime.now().toUtc();
      final ts = '${now.toIso8601String().split('.').first}Z';
      final clean = message.replaceAll('\r', ' ').replaceAll('\n', ' ');
      target.writeAsStringSync(
        '[$ts] $level [$tag] $clean\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {}
  }
}
