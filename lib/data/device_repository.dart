import 'dart:convert';

import '../model/device_models.dart';
import '../platform/volt_platform.dart';
import '../protocol/smart_life_importer.dart';
import '../util/diagnostic_log.dart';

class DeviceRepository {
  DeviceRepository(this._store);

  static const String _keyDevices = 'devices_json_v1';
  static const String _keyDevicesCorruptBackup = 'devices_json_v1_corrupt_backup';
  static const String _keySmartLifeToken = 'smart_life_token_v1';
  static const String _keyVeSyncToken = 'vesync_token_v1';
  static const String _keyLocalOnlyMode = 'local_only_mode_v1';
  static const String _demoIdPrefix = 'demo-';

  final KeyValueStore _store;

  List<DeviceConfig>? _cachedDevices;
  String? _cachedDevicesJson;
  bool _tokenLoaded = false;
  SmartLifeTokenInfo? _cachedToken;
  bool _veSyncTokenLoaded = false;
  VeSyncTokenInfo? _cachedVeSyncToken;
  bool? _cachedLocalOnly;

  List<DeviceConfig> loadDevices() {
    if (_cachedDevices != null) return _cachedDevices!;
    final raw = _store.getString(_keyDevices);
    if (raw == null || raw.isEmpty) {
      _cachedDevices = const [];
      _cachedDevicesJson = null;
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        DiagnosticLog.record(
          'ERROR',
          'device_repo',
          'devices_json_v1 is not a JSON list; backing up raw payload',
        );
        _store.putString(_keyDevicesCorruptBackup, raw);
        _cachedDevices = const [];
        _cachedDevicesJson = null;
        return const [];
      }
      final list = decoded
          .whereType<Map>()
          .map((m) => DeviceConfig.fromJson(Map<String, dynamic>.from(m)))
          .toList();
      final cleaned =
          list.where((d) => !d.id.startsWith(_demoIdPrefix)).toList();
      if (cleaned.length != list.length) {
        saveDevices(cleaned);
        return cleaned;
      }
      _cachedDevices = cleaned;
      _cachedDevicesJson = raw;
      return cleaned;
    } catch (e, st) {
      DiagnosticLog.recordError(
        'ERROR',
        'device_repo',
        'Corrupted devices_json_v1; backing up raw payload: $e',
        st,
      );
      _store.putString(_keyDevicesCorruptBackup, raw);
      _cachedDevices = const [];
      _cachedDevicesJson = null;
      return const [];
    }
  }

  void saveDevices(List<DeviceConfig> devices) {
    final snapshot = List<DeviceConfig>.unmodifiable(devices);
    final serialized = jsonEncode(snapshot.map((d) => d.toJson()).toList());
    _cachedDevices = snapshot;
    if (_cachedDevicesJson == serialized) return;
    _cachedDevicesJson = serialized;
    _store.putString(_keyDevices, serialized);
  }

  String exportDevicesJson(
    List<DeviceConfig> devices, {
    VeSyncTokenInfo? vesyncToken,
  }) {
    final arr = (_cachedDevices == devices && _cachedDevicesJson != null)
        ? _cachedDevicesJson!
        : jsonEncode(devices.map((d) => d.toJson()).toList());
    if (vesyncToken != null && vesyncToken.isValid) {
      return '{"devices":$arr,"vesyncToken":${jsonEncode(vesyncToken.toJson())}}';
    }
    return '{"devices":$arr}';
  }

  VeSyncTokenInfo? loadVeSyncToken() {
    if (_veSyncTokenLoaded) return _cachedVeSyncToken;
    final raw = _store.getString(_keyVeSyncToken);
    VeSyncTokenInfo? parsed;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final candidate =
              VeSyncTokenInfo.fromJson(Map<String, dynamic>.from(decoded));
          if (candidate.isValid) parsed = candidate;
        }
      } catch (_) {}
    }
    _cachedVeSyncToken = parsed;
    _veSyncTokenLoaded = true;
    return parsed;
  }

  void saveVeSyncToken(VeSyncTokenInfo? token) {
    if (_veSyncTokenLoaded && _cachedVeSyncToken == token) return;
    _cachedVeSyncToken = token;
    _veSyncTokenLoaded = true;
    if (token == null) {
      _store.remove(_keyVeSyncToken);
    } else {
      _store.putString(_keyVeSyncToken, jsonEncode(token.toJson()));
    }
  }

  SmartLifeTokenInfo? loadSmartLifeToken() {
    if (_tokenLoaded) return _cachedToken;
    final raw = _store.getString(_keySmartLifeToken);
    SmartLifeTokenInfo? parsed;
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          parsed =
              SmartLifeTokenInfo.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    _cachedToken = parsed;
    _tokenLoaded = true;
    return parsed;
  }

  void saveSmartLifeToken(SmartLifeTokenInfo? token) {
    if (_tokenLoaded && _cachedToken == token) return;
    _cachedToken = token;
    _tokenLoaded = true;
    if (token == null) {
      _store.remove(_keySmartLifeToken);
    } else {
      _store.putString(_keySmartLifeToken, jsonEncode(token.toJson()));
    }
  }

  bool loadLocalOnlyMode() {
    if (_cachedLocalOnly != null) return _cachedLocalOnly!;
    final value = _store.getBoolean(_keyLocalOnlyMode, true);
    _cachedLocalOnly = value;
    return value;
  }

  void saveLocalOnlyMode(bool enabled) {
    if (_cachedLocalOnly == enabled) return;
    _cachedLocalOnly = enabled;
    _store.putBoolean(_keyLocalOnlyMode, enabled);
  }
}
