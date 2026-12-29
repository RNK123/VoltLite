import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../update/app_update_manager.dart';

part 'android_volt_platform.dart';

enum CompanionApp {
  smartLife('Smart Life', 'com.tuya.smartlife'),
  tuyaSmart('Tuya Smart', 'com.tuya.smart');

  const CompanionApp(this.displayName, this.packageName);
  final String displayName;
  final String packageName;
}

abstract class KeyValueStore {
  String? getString(String key);
  void putString(String key, String value);
  void remove(String key);
  bool getBoolean(String key, bool defaultValue);
  void putBoolean(String key, bool value);
}

class MemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> _map = {};

  @override
  String? getString(String key) => _map[key];

  @override
  void putString(String key, String value) => _map[key] = value;

  @override
  void remove(String key) => _map.remove(key);

  @override
  bool getBoolean(String key, bool defaultValue) {
    final raw = _map[key]?.toLowerCase();
    if (raw == 'true') return true;
    if (raw == 'false') return false;
    return defaultValue;
  }

  @override
  void putBoolean(String key, bool value) => _map[key] = value.toString();
}

abstract class VoltPlatform {
  static const int defaultQrSizePx = 768;

  bool get isDesktop;
  String? get androidAbi => null;
  String get appVersion;
  Directory get logDir;
  Directory get updateCacheDir;
  KeyValueStore get store;

  Future<void> initialize() async {}

  void setLowLatencyWifiWanted(bool wanted) {}
  void markWifiLockReleased() {}
  void applyWifiLockState() {}

  Future<void Function()> acquireMulticastLock() async => () {};

  Future<void> copyToClipboard(String label, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
  }

  Future<CompanionApp> detectPreferredCompanionApp() async =>
      CompanionApp.smartLife;

  Future<bool> openCompanionApp(CompanionApp app) async => false;

  Future<bool> saveQrAndOpenCompanionApp(String content, CompanionApp app);

  Future<String> installDownloadedUpdate(File file, String releaseTag);

  Future<bool> openUrl(String url);

  Future<String?> resolveGitHubToken() async => null;

  static Future<Uint8List?> renderQrPngBytes(
    String content, {
    int sizePx = defaultQrSizePx,
  }) async {
    ui.PictureRecorder? recorder;
    ui.Picture? picture;
    ui.Image? image;
    try {
      recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src);
      final margin = (sizePx * 0.1).roundToDouble();
      final painter = QrPainter(
        data: content,
        version: QrVersions.auto,
        errorCorrectionLevel: QrErrorCorrectLevel.Q,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: ui.Color(0xFF000000),
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: ui.Color(0xFF000000),
        ),
        gapless: true,
      );
      canvas.save();
      canvas.translate(margin, margin);
      final qrSize = sizePx - margin * 2;
      painter.paint(canvas, Size(qrSize, qrSize));
      canvas.restore();
      picture = recorder.endRecording();
      image = await picture.toImage(sizePx, sizePx);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      return byteData?.buffer.asUint8List();
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      picture?.dispose();
    }
  }

  static VoltPlatform createDefault() {
    if (Platform.isAndroid) return AndroidVoltPlatform();
    return LinuxVoltPlatform();
  }
}

class FileKeyValueStore implements KeyValueStore {
  FileKeyValueStore(this.file);

  static int _tmpCounter = 0;

  final File file;
  Map<String, String>? _entries;

  Map<String, String> _load() {
    if (_entries != null) return _entries!;
    final loaded = <String, String>{};
    if (file.existsSync()) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v != null) loaded[k] = v.toString();
          });
        }
      } catch (_) {}
    }
    _entries = loaded;
    return loaded;
  }

  void _save(Map<String, String> map) {
    try {
      file.parent.createSync(recursive: true);
      final encoded = jsonEncode(map);
      final tmp = File('${file.path}.$pid.${_tmpCounter++}.tmp');
      tmp.writeAsStringSync(encoded, flush: true);
      try {
        tmp.renameSync(file.path);
      } catch (_) {
        file.writeAsStringSync(encoded, flush: true);
        if (tmp.existsSync()) tmp.deleteSync();
      }
    } catch (_) {}
  }

  @override
  String? getString(String key) => _load()[key];

  @override
  void putString(String key, String value) {
    final map = _load();
    if (map[key] == value) return;
    map[key] = value;
    _save(map);
  }

  @override
  void remove(String key) {
    final map = _load();
    if (map.remove(key) != null) _save(map);
  }

  @override
  bool getBoolean(String key, bool defaultValue) {
    final raw = _load()[key]?.toLowerCase();
    if (raw == 'true') return true;
    if (raw == 'false') return false;
    return defaultValue;
  }

  @override
  void putBoolean(String key, bool value) => putString(key, value.toString());
}

class LinuxVoltPlatform extends VoltPlatform {
  LinuxVoltPlatform({
    this.versionOverride,
    this.onRestartRequested,
    String? executablePathOverride,
    String? homeDirOverride,
    Directory? updateCacheDirOverride,
    bool skipRestartOnUpdate = false,
  })  : _executablePathOverride = executablePathOverride,
        _homeDirOverride = homeDirOverride,
        _skipRestartOnUpdate = skipRestartOnUpdate {
    final home = homeDirOverride ?? Platform.environment['HOME'] ?? '.';
    final xdgConfig = Platform.environment['XDG_CONFIG_HOME'];
    final xdgData = Platform.environment['XDG_DATA_HOME'];
    final xdgCache = Platform.environment['XDG_CACHE_HOME'];

    final configBase =
        (xdgConfig != null && xdgConfig.isNotEmpty) ? xdgConfig : '$home/.config';
    final dataBase =
        (xdgData != null && xdgData.isNotEmpty) ? xdgData : '$home/.local/share';
    final cacheBase =
        (xdgCache != null && xdgCache.isNotEmpty) ? xdgCache : '$home/.cache';

    configDir = Directory('$configBase/VoltLite');
    _logDir = Directory('$dataBase/VoltLite');
    _updateCacheDir =
        updateCacheDirOverride ?? Directory('$cacheBase/VoltLite/updates');
    prefsFile = File('${configDir.path}/prefs.json');
    _store = FileKeyValueStore(prefsFile);
  }

  static const String _compiledVersion = String.fromEnvironment(
    'VOLTLITE_VERSION',
    defaultValue: '2.0.0',
  );
  static const List<String> _tokenEnvKeys = [
    'VOLTLITE_GITHUB_TOKEN',
    'GITHUB_TOKEN',
    'GH_TOKEN',
  ];
  static const Set<String> _systemInstallRoots = {
    '/usr/lib/voltlite',
    '/usr/local/lib/voltlite',
    '/opt/voltlite',
  };

  final String? versionOverride;
  final void Function()? onRestartRequested;
  final String? _executablePathOverride;
  final String? _homeDirOverride;
  final bool _skipRestartOnUpdate;

  late final Directory configDir;
  late final Directory _logDir;
  late final Directory _updateCacheDir;
  late final File prefsFile;
  late final KeyValueStore _store;

  bool _ghTokenResolved = false;
  String? _cachedGhToken;

  String get _resolvedExecutablePath =>
      _executablePathOverride ?? Platform.resolvedExecutable;

  String? get _homeDir => _homeDirOverride ?? Platform.environment['HOME'];

  @override
  bool get isDesktop => true;

  @override
  String get appVersion {
    final ov = versionOverride?.trim();
    if (ov != null && ov.isNotEmpty) return ov;
    final envVer = Platform.environment['VOLTLITE_VERSION']?.trim();
    if (envVer != null && envVer.isNotEmpty) return envVer;
    return _compiledVersion;
  }

  @override
  Directory get logDir => _logDir;

  @override
  Directory get updateCacheDir {
    _updateCacheDir.createSync(recursive: true);
    return _updateCacheDir;
  }

  @override
  KeyValueStore get store => _store;

  @override
  Future<bool> saveQrAndOpenCompanionApp(
    String content,
    CompanionApp app,
  ) async {
    try {
      final png = await VoltPlatform.renderQrPngBytes(content);
      if (png == null) return false;
      final home = Platform.environment['HOME'] ?? '.';
      final outDir = Directory('$home/Pictures/VoltLite')
        ..createSync(recursive: true);
      final outFile = File(
        '${outDir.path}/voltlite_qr_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await outFile.writeAsBytes(png, flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> initialize() async {
    try {
      final exeFile = File(_resolvedExecutablePath);
      final backupDir = Directory('${exeFile.parent.path}.old');
      if (backupDir.existsSync() &&
          _isAllowedInstallRoot(exeFile.parent) &&
          _isWritableDir(exeFile.parent.parent)) {
        backupDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  @override
  Future<String> installDownloadedUpdate(File file, String releaseTag) async {
    if (!file.existsSync()) {
      throw StateError('Archive de mise à jour introuvable.');
    }
    final safeTag = releaseTag.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final stageDir = Directory('${updateCacheDir.path}/stage-$safeTag');
    if (stageDir.existsSync()) stageDir.deleteSync(recursive: true);
    stageDir.createSync(recursive: true);

    final bundleRoot = await AppUpdateManager.extractLinuxBundleFromTarGz(
      file,
      stageDir,
    );
    if (bundleRoot == null) {
      throw StateError(
        'Impossible de trouver le binaire natif voltlite dans l\'archive téléchargée.',
      );
    }

    // Restore executable bit lost by Dart tar extraction before copying or
    // passing the staged bundle to elevated/manual installers.
    await _ensureBundleExecutable(bundleRoot);

    final exeFile = File(_resolvedExecutablePath);
    final installDir = exeFile.parent;
    final allowedRoot = _isAllowedInstallRoot(installDir);
    final canSwapInPlace = allowedRoot &&
        _isWritableDir(installDir) &&
        _isWritableDir(installDir.parent);

    if (canSwapInPlace) {
      final backupDir = Directory('${installDir.path}.old');
      if (backupDir.existsSync()) backupDir.deleteSync(recursive: true);

      // Copy new bundle beside installDir for atomic swap (same filesystem).
      final nextDir = Directory('${installDir.path}.new');
      if (nextDir.existsSync()) nextDir.deleteSync(recursive: true);
      try {
        await _copyDirectory(bundleRoot, nextDir);
        await _ensureBundleExecutable(nextDir);

        installDir.renameSync(backupDir.path);
        try {
          nextDir.renameSync(installDir.path);
        } catch (_) {
          if (!installDir.existsSync() && backupDir.existsSync()) {
            backupDir.renameSync(installDir.path);
          }
          rethrow;
        }
      } catch (_) {
        if (nextDir.existsSync()) {
          try {
            nextDir.deleteSync(recursive: true);
          } catch (_) {}
        }
        rethrow;
      }

      // Defer backupDir deletion until next startup confirms launch succeeded.
      _cleanupUpdateArtifacts(stageDir, file);
      await _relaunchInstalledApp(installDir);
      return 'Mise à jour $releaseTag installée. VoltLite redémarre…';
    }

    final targetPath = _resolveFallbackTargetDir(installDir);
    if (_systemInstallRoots.contains(targetPath) && !_skipRestartOnUpdate) {
      final elevated = await _tryElevatedSystemInstall(
        bundleRoot: bundleRoot,
        targetPath: targetPath,
      );
      if (elevated) {
        _cleanupUpdateArtifacts(stageDir, file);
        await _relaunchInstalledApp(Directory(targetPath));
        return 'Mise à jour $releaseTag installée. VoltLite redémarre…';
      }
    }

    final quotedSrc = _shellQuote(bundleRoot.path);
    final quotedDst = _shellQuote(targetPath);
    final isSystemTarget = _systemInstallRoots.contains(targetPath);
    final cmd = isSystemTarget
        ? 'sudo rm -rf $quotedDst && sudo cp -a $quotedSrc $quotedDst && '
            'sudo chown -R root:root $quotedDst && '
            'sudo chmod 755 ${_shellQuote('$targetPath/voltlite')}'
        : 'rm -rf $quotedDst && cp -a $quotedSrc $quotedDst && '
            'chmod 755 ${_shellQuote('$targetPath/voltlite')}';
    await copyToClipboard('Commande de mise à jour VoltLite', cmd);
    return 'Archive extraite dans ${bundleRoot.path}.\n'
        'Le dossier cible ($targetPath) nécessite les droits administrateur. '
        'La commande a été copiée dans le presse-papiers :\n'
        '$cmd\n'
        'Puis redémarrez VoltLite.';
  }

  Future<void> _ensureBundleExecutable(Directory bundleDir) async {
    final binFile = File('${bundleDir.path}/voltlite');
    if (binFile.existsSync()) {
      final res = await Process.run('chmod', ['755', binFile.path]);
      if (res.exitCode != 0) {
        throw StateError(
          'Impossible de rendre le binaire voltlite exécutable (chmod ${res.exitCode}).',
        );
      }
    }
  }

  void _cleanupUpdateArtifacts(Directory stageDir, File archiveFile) {
    try {
      if (stageDir.existsSync()) stageDir.deleteSync(recursive: true);
    } catch (_) {}
    try {
      if (archiveFile.existsSync()) archiveFile.deleteSync();
    } catch (_) {}
  }

  Future<void> _relaunchInstalledApp(Directory installDir) async {
    if (_skipRestartOnUpdate) {
      onRestartRequested?.call();
      return;
    }
    final launcherBin = _resolveLauncherExecutable(installDir);
    await Process.start(
      launcherBin,
      const [],
      mode: ProcessStartMode.detached,
    );
    onRestartRequested?.call();
    Future<void>.delayed(const Duration(milliseconds: 250), () => exit(0));
  }

  Future<bool> _tryElevatedSystemInstall({
    required Directory bundleRoot,
    required String targetPath,
  }) async {
    try {
      final check = await Process.run('which', ['pkexec']);
      if (check.exitCode != 0) return false;
      // Use positional arguments ($1, $2) so paths are never interpolated into
      // shell code; perform atomic swap with rollback on failure.
      const script = r'''
set -eu
src="$1"
dst="$2"
tmp="${dst}.new"
bak="${dst}.old"
rm -rf "$tmp" "$bak"
cp -a "$src" "$tmp"
chown -R root:root "$tmp"
chmod 755 "$tmp/voltlite"
if [ -e "$dst" ]; then
  mv "$dst" "$bak"
fi
if mv "$tmp" "$dst"; then
  rm -rf "$bak"
else
  if [ ! -e "$dst" ] && [ -e "$bak" ]; then
    mv "$bak" "$dst" || true
  fi
  rm -rf "$tmp" || true
  exit 1
fi
''';
      final res = await Process.run(
        'pkexec',
        ['/bin/sh', '-c', script, '--', bundleRoot.path, targetPath],
      );
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  String _resolveFallbackTargetDir(Directory installDir) {
    final normalized = _normalizePath(installDir.path);
    if (_isAllowedInstallRoot(installDir)) return normalized;
    return '/usr/lib/voltlite';
  }

  bool _isAllowedInstallRoot(Directory dir) {
    final p = _normalizePath(dir.path);
    if (p.contains('/build/') ||
        p.contains('/.dart_tool/') ||
        p.contains('/flutter_tester')) {
      return false;
    }
    if (_systemInstallRoots.contains(p)) return true;
    final home = _homeDir;
    if (home != null && home.isNotEmpty) {
      final normHome = _normalizePath(home);
      for (final suffix in const [
        '/.local/lib/voltlite',
        '/.local/share/voltlite',
      ]) {
        final userRoot = '$normHome$suffix';
        if (p == userRoot || p.startsWith('$userRoot/')) return true;
      }
      // Also support portable tarball extractions inside $HOME (must look like
      // a genuine packaged Flutter Linux VoltLite bundle).
      if (p.startsWith('$normHome/') &&
          (p.endsWith('/voltlite') || p.endsWith('/usr/lib/voltlite')) &&
          _looksLikePackagedBundle(dir)) {
        return true;
      }
    }
    return false;
  }

  bool _looksLikePackagedBundle(Directory dir) {
    return File('${dir.path}/voltlite').existsSync() &&
        Directory('${dir.path}/data/flutter_assets').existsSync() &&
        File('${dir.path}/lib/libflutter_linux_gtk.so').existsSync();
  }

  String _resolveLauncherExecutable(Directory installDir) {
    final home = _homeDir;
    if (home != null && home.isNotEmpty) {
      final normHome = _normalizePath(home);
      final normInstall = _normalizePath(installDir.path);
      if (normInstall == '$normHome/.local/lib/voltlite') {
        final userBin = File('$normHome/.local/bin/voltlite');
        if (userBin.existsSync()) return userBin.path;
      }
    }
    return '${installDir.path}/voltlite';
  }

  static String _normalizePath(String raw) {
    var p = raw.replaceAll('\\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  bool _isWritableDir(Directory dir) {
    try {
      final probe = File(
        '${dir.path}/.voltlite_write_probe_${DateTime.now().microsecondsSinceEpoch}',
      );
      probe.writeAsStringSync('ok');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _copyDirectory(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final entity in src.list(recursive: false, followLinks: false)) {
      final name = entity.uri.pathSegments
          .where((s) => s.isNotEmpty)
          .last;
      final targetPath = '${dst.path}/$name';
      if (entity is Directory) {
        await _copyDirectory(entity, Directory(targetPath));
      } else if (entity is Link) {
        await Link(targetPath).create(await entity.target());
      } else if (entity is File) {
        await entity.copy(targetPath);
      }
    }
  }

  @override
  Future<bool> openUrl(String url) async {
    try {
      await Process.start(
        'xdg-open',
        [url],
        mode: ProcessStartMode.detached,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> resolveGitHubToken() async {
    for (final envName in _tokenEnvKeys) {
      final v = Platform.environment[envName]?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    if (_ghTokenResolved) return _cachedGhToken;
    try {
      final res = await Process.run('gh', ['auth', 'token'])
          .timeout(const Duration(milliseconds: 1500));
      if (res.exitCode == 0) {
        final token = (res.stdout as String).trim();
        if (token.isNotEmpty) _cachedGhToken = token;
      }
    } catch (_) {}
    _ghTokenResolved = true;
    return _cachedGhToken;
  }

  static String _shellQuote(String path) =>
      "'${path.replaceAll("'", "'\\''")}'";
}
