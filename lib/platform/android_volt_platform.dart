part of 'volt_platform.dart';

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
      if (png == null || png.isEmpty) return false;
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
