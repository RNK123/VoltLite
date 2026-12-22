import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../update/app_update_manager.dart';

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
    try {
      final painter = QrPainter(
        data: content,
        version: QrVersions.auto,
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
      final data = await painter.toImageData(
        sizePx.toDouble(),
        format: ui.ImageByteFormat.png,
      );
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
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
  }) {
    final home = Platform.environment['HOME'] ?? '.';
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
    _updateCacheDir = Directory('$cacheBase/VoltLite/updates');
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

  final String? versionOverride;
  final void Function()? onRestartRequested;

  late final Directory configDir;
  late final Directory _logDir;
  late final Directory _updateCacheDir;
  late final File prefsFile;
  late final KeyValueStore _store;

  bool _ghTokenResolved = false;
  String? _cachedGhToken;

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
      final exeFile = File(Platform.resolvedExecutable);
      final backupDir = Directory('${exeFile.parent.path}.old');
      if (backupDir.existsSync() && _isAllowedInstallRoot(exeFile.parent)) {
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

    final exeFile = File(Platform.resolvedExecutable);
    final installDir = exeFile.parent;
    final isWritableInstall =
        _isAllowedInstallRoot(installDir) && _isWritableDir(installDir);

    if (isWritableInstall) {
      final backupDir = Directory('${installDir.path}.old');
      if (backupDir.existsSync()) backupDir.deleteSync(recursive: true);

      // Copy new bundle beside installDir for atomic swap (same filesystem).
      final nextDir = Directory('${installDir.path}.new');
      if (nextDir.existsSync()) nextDir.deleteSync(recursive: true);
      await _copyDirectory(bundleRoot, nextDir);

      final binInNext = File('${nextDir.path}/voltlite');
      if (binInNext.existsSync()) {
        await Process.run('chmod', ['+x', binInNext.path]);
      }

      installDir.renameSync(backupDir.path);
      try {
        nextDir.renameSync(installDir.path);
      } catch (e) {
        if (!installDir.existsSync() && backupDir.existsSync()) {
          backupDir.renameSync(installDir.path);
        }
        rethrow;
      }

      // Defer backupDir deletion until next startup confirms launch succeeded.
      try {
        stageDir.deleteSync(recursive: true);
        file.deleteSync();
      } catch (_) {}

      final launcherBin = _resolveLauncherExecutable(installDir);
      await Process.start(
        launcherBin,
        const [],
        mode: ProcessStartMode.detached,
      );
      onRestartRequested?.call();
      Future<void>.delayed(const Duration(milliseconds: 250), () => exit(0));
      return 'Mise à jour $releaseTag installée. VoltLite redémarre…';
    }

    final targetDir = '/usr/lib/voltlite';
    final cmd =
        'sudo rm -rf $targetDir && sudo cp -a ${_shellQuote(bundleRoot.path)} $targetDir';
    await copyToClipboard('Commande de mise à jour VoltLite', cmd);
    return 'Archive extraite dans ${bundleRoot.path}.\n'
        'Le dossier cible nécessite les droits administrateur. La commande a été copiée dans le presse-papiers :\n'
        '$cmd\n'
        'Puis redémarrez VoltLite.';
  }

  bool _isAllowedInstallRoot(Directory dir) {
    final p = dir.path.replaceAll('\\', '/');
    if (p.contains('/build/') ||
        p.contains('/.dart_tool/') ||
        p.contains('/flutter_tester')) {
      return false;
    }
    final home = Platform.environment['HOME'];
    if (p == '/usr/lib/voltlite' || p == '/opt/voltlite') return true;
    if (home != null && home.isNotEmpty) {
      final userRoot = '$home/.local/share/voltlite';
      if (p == userRoot || p.startsWith('$userRoot/')) return true;
    }
    return false;
  }

  String _resolveLauncherExecutable(Directory installDir) {
    final home = Platform.environment['HOME'];
    if (home != null) {
      final userBin = File('$home/.local/bin/voltlite');
      if (userBin.existsSync()) return userBin.path;
    }
    return '${installDir.path}/voltlite';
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

class AndroidVoltPlatform extends VoltPlatform {
  static const _channel = MethodChannel('com.voltlite.app/platform');

  final _AndroidPrefsCache _store = _AndroidPrefsCache(_channel);
  String _version = '2.0.0';
  Directory _logDir = Directory.systemTemp;
  Directory _updateCacheDir = Directory.systemTemp;

  @override
  bool get isDesktop => false;

  @override
  String? get androidAbi => switch (ffi.Abi.current()) {
        ffi.Abi.androidArm64 => 'arm64-v8a',
        ffi.Abi.androidArm => 'armeabi-v7a',
        ffi.Abi.androidX64 => 'x86_64',
        ffi.Abi.androidIA32 => 'x86',
        _ => null,
      };

  @override
  String get appVersion => _version;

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
  Future<void> initialize() async {
    try {
      final ver = await _channel.invokeMethod<String>('getAppVersion');
      if (ver != null && ver.isNotEmpty) _version = ver;
    } catch (_) {}
    try {
      final dirs = await _channel.invokeMapMethod<String, String>('getDirs');
      final filesPath = dirs?['filesDir'];
      final cachePath = dirs?['cacheDir'];
      if (filesPath != null) _logDir = Directory(filesPath);
      if (cachePath != null) _updateCacheDir = Directory('$cachePath/updates');
    } catch (_) {}
    await _store.preload();
  }

  @override
  void setLowLatencyWifiWanted(bool wanted) {
    unawaited(
      _channel
          .invokeMethod<void>('setLowLatencyWifiWanted', {'wanted': wanted})
          .catchError((_) {}),
    );
  }

  @override
  void markWifiLockReleased() {
    unawaited(
      _channel
          .invokeMethod<void>('setLowLatencyWifiWanted', {'wanted': false})
          .catchError((_) {}),
    );
  }

  @override
  Future<void Function()> acquireMulticastLock() async {
    try {
      final id = await _channel.invokeMethod<int>('acquireMulticastLock');
      if (id == null) return () {};
      return () {
        unawaited(
          _channel
              .invokeMethod<void>('releaseMulticastLock', {'id': id})
              .catchError((_) {}),
        );
      };
    } catch (_) {
      return () {};
    }
  }

  @override
  Future<CompanionApp> detectPreferredCompanionApp() async {
    try {
      final pkg =
          await _channel.invokeMethod<String>('detectPreferredCompanionApp');
      if (pkg == CompanionApp.tuyaSmart.packageName) {
        return CompanionApp.tuyaSmart;
      }
    } catch (_) {}
    return CompanionApp.smartLife;
  }

  @override
  Future<bool> openCompanionApp(CompanionApp app) async {
    try {
      return await _channel.invokeMethod<bool>(
            'openCompanionApp',
            {'packageName': app.packageName},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> saveQrAndOpenCompanionApp(
    String content,
    CompanionApp app,
  ) async {
    try {
      final png = await VoltPlatform.renderQrPngBytes(content);
      return await _channel.invokeMethod<bool>(
            'saveQrPngAndOpenCompanionApp',
            {'pngBytes': png, 'packageName': app.packageName},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> installDownloadedUpdate(File file, String releaseTag) async {
    try {
      final msg = await _channel.invokeMethod<String>(
        'installApk',
        {'path': file.path, 'releaseTag': releaseTag},
      );
      return msg ?? 'Installateur Android ouvert pour VoltLite $releaseTag.';
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_REQUIRED') {
        throw InstallPermissionRequiredException(
          e.message ??
              'Autorisez l\'installation d\'applications inconnues pour VoltLite.',
        );
      }
      throw StateError(e.message ?? 'Échec de l\'installation de l\'APK.');
    }
  }

  @override
  Future<bool> openUrl(String url) async {
    try {
      return await _channel.invokeMethod<bool>('openUrl', {'url': url}) ??
          false;
    } catch (_) {
      return false;
    }
  }
}

class _AndroidPrefsCache implements KeyValueStore {
  _AndroidPrefsCache(this._channel);

  final MethodChannel _channel;
  final Map<String, Object> _cache = {};

  Future<void> preload() async {
    try {
      final all = await _channel.invokeMapMethod<String, dynamic>('prefsGetAll');
      if (all != null) {
        _cache.clear();
        all.forEach((k, v) {
          if (v != null) _cache[k] = v;
        });
      }
    } catch (_) {}
  }

  @override
  String? getString(String key) {
    final v = _cache[key];
    return v is String ? v : v?.toString();
  }

  @override
  void putString(String key, String value) {
    _cache[key] = value;
    unawaited(
      _channel
          .invokeMethod<void>('prefsPutString', {'key': key, 'value': value})
          .catchError((_) {}),
    );
  }

  @override
  void remove(String key) {
    _cache.remove(key);
    unawaited(
      _channel
          .invokeMethod<void>('prefsRemove', {'key': key})
          .catchError((_) {}),
    );
  }

  @override
  bool getBoolean(String key, bool defaultValue) {
    final v = _cache[key];
    if (v is bool) return v;
    if (v is String) {
      if (v.toLowerCase() == 'true') return true;
      if (v.toLowerCase() == 'false') return false;
    }
    return defaultValue;
  }

  @override
  void putBoolean(String key, bool value) {
    _cache[key] = value;
    unawaited(
      _channel
          .invokeMethod<void>('prefsPutBool', {'key': key, 'value': value})
          .catchError((_) {}),
    );
  }
}
