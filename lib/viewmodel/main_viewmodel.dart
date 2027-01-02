import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/device_repository.dart';
import '../model/device_models.dart';
import '../platform/volt_platform.dart';
import '../protocol/hybrid_device_controller.dart';
import '../protocol/phone_sync_client.dart';
import '../protocol/phone_sync_server.dart';
import '../protocol/smart_life_importer.dart';
import '../protocol/tuya_cloud_importer.dart';
import '../protocol/tuya_local_client.dart';
import '../protocol/tuya_transport.dart';
import '../update/app_update_manager.dart';
import '../util/diagnostic_log.dart';
import 'device_import_helpers.dart' as import_helpers;
import 'lan_ip_resolver.dart';
import 'phone_sync_controller.dart';

class MainViewModel extends ChangeNotifier {
  MainViewModel(this.platform, {bool autoCheckUpdate = true})
      : _repository = DeviceRepository(platform.store),
        _updateManager = AppUpdateManager(platform: platform) {
    _phoneSync = PhoneSyncController(
      acquireMulticastLock: platform.acquireMulticastLock,
    );
    _lanResolver = LanIpResolver(
      acquireMulticastLock: platform.acquireMulticastLock,
      allDevices: () => _devices,
      findDevice: (id) => _deviceMap[id],
      onDeviceResolved: addOrUpdateDevice,
    );
    _loadInitialState(autoCheckUpdate: autoCheckUpdate);
  }

  static const DeviceRuntimeState emptyRuntimeState = DeviceRuntimeState();
  static const int _preWarmResumeMs = 5000;
  static const int _preWarmDetailMs = 8000;
  static const int _backgroundDisconnectGraceMs = 1500;
  static const int _updateStartupDelayMs = 2000;
  static const int maxChannelNameLength = 24;
  static const String _defaultImportRoom = 'Maison';
  static const Set<String> _numericShutterCodes = {'1', '2', '3'};

  final VoltPlatform platform;
  final DeviceRepository _repository;
  final AppUpdateManager _updateManager;
  late final PhoneSyncController _phoneSync;
  late final LanIpResolver _lanResolver;

  List<DeviceConfig> _devices = const [];
  Map<String, DeviceConfig> _deviceMap = const {};
  String? _selectedRoom;
  bool _localOnlyMode = true;
  bool _allOffLocked = true;
  SmartLifeTokenInfo? _smartLifeToken;
  bool _isForeground = true;
  bool _disposed = false;

  final Map<String, DeviceController> _controllers = {};
  final Map<String, VoidCallback> _controllerListeners = {};
  final Map<String, ValueNotifier<DeviceRuntimeState>> _deviceStateNotifiers =
      {};
  final ValueNotifier<Map<String, DeviceRuntimeState>> runtimeStates =
      ValueNotifier(const {});
  final ValueNotifier<PhoneSyncClientState> phoneSyncClientState =
      ValueNotifier(const PhoneSyncIdle());
  final ValueNotifier<String?> lockNotice = ValueNotifier(null);

  Timer? _backgroundDisconnectTimer;
  Timer? _updateStartupTimer;
  Timer? _lockNoticeTimer;
  int _phoneSyncClientGen = 0;

  List<DeviceConfig> get devices => _devices;
  String? get selectedRoom => _selectedRoom;
  bool get localOnlyMode => _localOnlyMode;
  bool get allOffLocked => _allOffLocked;
  SmartLifeTokenInfo? get smartLifeToken => _smartLifeToken;
  bool get hasCloudToken => _smartLifeToken != null;
  String get appVersion => platform.appVersion;

  ValueListenable<UpdateState> get updateState => _updateManager.state;
  ValueListenable<List<DiscoveredTuyaDevice>> get discoveredDevices =>
      _lanResolver.discoveredDevices;
  ValueListenable<bool> get isScanning => _lanResolver.isScanning;
  ValueListenable<PhoneSyncSession?> get syncSession => _phoneSync.session;
  ValueListenable<String?> get syncError => _phoneSync.error;

  DeviceConfig? findDevice(String id) => _deviceMap[id];

  ValueListenable<DeviceRuntimeState> deviceStateNotifier(String deviceId) {
    return _deviceStateNotifiers.putIfAbsent(
      deviceId,
      () => ValueNotifier(
        runtimeStates.value[deviceId] ?? emptyRuntimeState,
      ),
    );
  }

  void _loadInitialState({required bool autoCheckUpdate}) {
    _localOnlyMode = _repository.loadLocalOnlyMode();
    _allOffLocked = _repository.loadAllOffLocked();
    _smartLifeToken = _repository.loadSmartLifeToken();
    final loaded = _repository.loadDevices();
    _setDevices(loaded);
    for (final cfg in loaded) {
      _attachController(cfg, warmOnConnect: _isForeground);
    }
    if (!_localOnlyMode && _smartLifeToken != null && _isForeground) {
      unawaited(TuyaTransport.preWarmHost(_smartLifeToken!.endpoint));
    }
    if (loaded.any((d) => !HybridDeviceController.isPrivateLanIp(d.ip))) {
      unawaited(
        _lanResolver.resolveMissingIps().catchError(
          (Object err, StackTrace st) =>
              DiagnosticLog.recordError('WARN', 'lan_resolve', err, st),
        ),
      );
    }
    if (!_localOnlyMode && _smartLifeToken != null) {
      unawaited(
        _syncDeviceStrategies().catchError(
          (Object err, StackTrace st) =>
              DiagnosticLog.recordError('WARN', 'strategy_sync', err, st),
        ),
      );
    }
    if (autoCheckUpdate) {
      _updateStartupTimer = Timer(
        const Duration(milliseconds: _updateStartupDelayMs),
        () {
          _updateStartupTimer = null;
          if (!_disposed) {
            unawaited(
              _updateManager.checkForUpdate(force: false).catchError(
                (Object err, StackTrace st) =>
                    DiagnosticLog.recordError('WARN', 'update_check', err, st),
              ),
            );
          }
        },
      );
    }
  }

  void setForeground(bool foreground) {
    _isForeground = foreground;
    platform.setLowLatencyWifiWanted(foreground);
    if (foreground) {
      _backgroundDisconnectTimer?.cancel();
      _backgroundDisconnectTimer = null;
      for (final ctrl in _controllers.values) {
        unawaited(ctrl.connect());
        ctrl.onForegroundResumed();
      }
    } else {
      for (final ctrl in _controllers.values) {
        ctrl.releaseWarmSocket();
      }
      _backgroundDisconnectTimer?.cancel();
      _backgroundDisconnectTimer = Timer(
        const Duration(milliseconds: _backgroundDisconnectGraceMs),
        () {
          if (!_isForeground && !_phoneSync.isActive && !_disposed) {
            for (final ctrl in _controllers.values) {
              unawaited(ctrl.disconnect());
            }
          }
        },
      );
    }
  }

  void onAppResumed() {
    for (final ctrl in _controllers.values) {
      ctrl.preWarm(_preWarmResumeMs);
    }
    if (!_localOnlyMode && _smartLifeToken != null) {
      unawaited(TuyaTransport.preWarmHost(_smartLifeToken!.endpoint));
    }
  }

  void onAppPaused() {
    for (final ctrl in _controllers.values) {
      ctrl.releaseWarmSocket();
    }
  }

  void preWarmDevice(String deviceId) {
    _controllers[deviceId]?.preWarm(_preWarmDetailMs);
  }

  void selectRoom(String? room) {
    if (_selectedRoom == room) return;
    _selectedRoom = room;
    notifyListeners();
  }

  void _showLockNotice(String message) {
    if (_disposed) return;
    lockNotice.value = message;
    _lockNoticeTimer?.cancel();
    _lockNoticeTimer = Timer(const Duration(milliseconds: 3200), () {
      if (!_disposed) lockNotice.value = null;
    });
  }

  bool isDeviceLocked(String deviceId) => _deviceMap[deviceId]?.locked ?? false;

  bool isChannelLocked(String deviceId, int dpId) {
    final cfg = _deviceMap[deviceId];
    if (cfg == null) return false;
    if (cfg.locked) return true;
    for (final ch in cfg.channels) {
      if (ch.dpId == dpId) return ch.locked;
    }
    return false;
  }

  void setAllOffLocked(bool locked) {
    if (_allOffLocked == locked) return;
    _allOffLocked = locked;
    _repository.saveAllOffLocked(locked);
    notifyListeners();
  }

  void setDeviceLocked(String deviceId, bool locked) {
    final idx = _devices.indexWhere((d) => d.id == deviceId);
    if (idx < 0 || _devices[idx].locked == locked) return;
    final updated = List<DeviceConfig>.of(_devices);
    updated[idx] = _devices[idx].copyWith(locked: locked);
    _setDevices(updated);
    _repository.saveDevices(updated);
  }

  void setChannelLocked(String deviceId, int dpId, bool locked) {
    final idx = _devices.indexWhere((d) => d.id == deviceId);
    if (idx < 0) return;
    final cfg = _devices[idx];
    final chIdx = cfg.channels.indexWhere((c) => c.dpId == dpId);
    if (chIdx < 0 || cfg.channels[chIdx].locked == locked) return;
    final updatedChannels = List<ChannelConfig>.of(cfg.channels);
    updatedChannels[chIdx] = updatedChannels[chIdx].copyWith(locked: locked);
    final updatedList = List<DeviceConfig>.of(_devices);
    updatedList[idx] = cfg.copyWith(channels: updatedChannels);
    _setDevices(updatedList);
    _repository.saveDevices(updatedList);
  }

  void toggleChannel(String deviceId, int dpId) {
    final cur = runtimeStates.value[deviceId] ?? emptyRuntimeState;
    final currentlyOn = cur.channelStates[dpId] ?? false;
    if (currentlyOn && isChannelLocked(deviceId, dpId)) {
      final cfg = _deviceMap[deviceId];
      var label = cfg?.name ?? deviceId;
      if (cfg != null && !cfg.locked) {
        for (final ch in cfg.channels) {
          if (ch.dpId == dpId) {
            label = ch.name;
            break;
          }
        }
      }
      _showLockNotice('$label est verrouillé — déverrouillez pour éteindre');
      return;
    }
    final nextOn = !currentlyOn;
    _updateDeviceRuntimeState(
      deviceId,
      (s) => s.copyWith(channelStates: {...s.channelStates, dpId: nextOn}),
    );
    _launchSetDps(deviceId, {dpId: nextOn});
  }

  void toggleAllChannels(String deviceId, bool turnOn) {
    final config = _deviceMap[deviceId];
    if (config == null) return;
    if (!turnOn && config.locked) {
      _showLockNotice(
        '${config.name} est verrouillé — déverrouillez pour éteindre',
      );
      return;
    }
    final dps = <int, Object?>{};
    var skippedLocked = 0;
    for (final ch in config.channels) {
      if (!turnOn && ch.locked) {
        skippedLocked++;
        continue;
      }
      dps[ch.dpId] = turnOn;
    }
    if (dps.isEmpty) {
      if (!turnOn && skippedLocked > 0) {
        _showLockNotice(
          'Toutes les prises de ${config.name} sont verrouillées',
        );
      }
      return;
    }
    _updateDeviceRuntimeState(deviceId, (s) {
      final updated = Map<int, bool>.of(s.channelStates);
      for (final dpId in dps.keys) {
        updated[dpId] = turnOn;
      }
      return s.copyWith(channelStates: updated);
    });
    _launchSetDps(deviceId, dps);
    if (!turnOn && skippedLocked > 0) {
      _showLockNotice(
        '$skippedLocked prise(s) verrouillée(s) protégée(s) sur ${config.name}',
      );
    }
  }

  void turnAllOff() {
    if (_allOffLocked) {
      _showLockNotice(
        '« Tout couper » est verrouillé — déverrouillez le cadenas d\'abord',
      );
      return;
    }
    var skippedLocked = 0;
    for (final dev in _devices) {
      final st = runtimeStates.value[dev.id] ?? emptyRuntimeState;
      if (dev.locked) {
        if (st.isAnyOn) skippedLocked++;
        continue;
      }
      if (dev.channels.isEmpty) continue;
      final dps = <int, Object?>{};
      for (final ch in dev.channels) {
        final on = st.channelStates[ch.dpId] ?? false;
        if (!on) continue;
        if (ch.locked) {
          skippedLocked++;
          continue;
        }
        dps[ch.dpId] = false;
      }
      if (dps.isNotEmpty) {
        _updateDeviceRuntimeState(dev.id, (s) {
          final updated = Map<int, bool>.of(s.channelStates);
          for (final dpId in dps.keys) {
            updated[dpId] = false;
          }
          return s.copyWith(channelStates: updated);
        });
        _launchSetDps(dev.id, dps);
      }
    }
    setAllOffLocked(true);
    if (skippedLocked > 0) {
      _showLockNotice(
        '$skippedLocked appareil(s)/prise(s) verrouillé(s) protégé(s)',
      );
    }
  }

  void renameChannel(String deviceId, int dpId, String newName) {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final clipped = trimmed.length > maxChannelNameLength
        ? trimmed.substring(0, maxChannelNameLength)
        : trimmed;
    final idx = _devices.indexWhere((d) => d.id == deviceId);
    if (idx < 0) return;
    final cfg = _devices[idx];
    final chIdx = cfg.channels.indexWhere((c) => c.dpId == dpId);
    if (chIdx < 0 || cfg.channels[chIdx].name == clipped) return;
    final updatedChannels = List<ChannelConfig>.of(cfg.channels);
    updatedChannels[chIdx] = updatedChannels[chIdx].copyWith(name: clipped);
    final updatedList = List<DeviceConfig>.of(_devices);
    updatedList[idx] = cfg.copyWith(channels: updatedChannels);
    _setDevices(updatedList);
    _repository.saveDevices(updatedList);
  }

  void setCountdown(String deviceId, int seconds) {
    final config = _deviceMap[deviceId];
    if (config == null) return;
    if (seconds > 0 && config.locked) {
      _showLockNotice('${config.name} est verrouillé');
      return;
    }
    _launchSetDps(deviceId, {config.countdownDp: seconds});
  }

  void controlShutter(String deviceId, String action) {
    final config = _deviceMap[deviceId];
    if (config == null) return;
    if (config.locked) {
      _showLockNotice(
        '${config.name} est verrouillé — déverrouillez pour actionner',
      );
      return;
    }
    final mapped = switch (action) {
      'open' => (config.shutterUseOnOff && config.shutterOpenValue == 'open')
          ? 'on'
          : config.shutterOpenValue,
      'close' => (config.shutterUseOnOff && config.shutterCloseValue == 'close')
          ? 'off'
          : config.shutterCloseValue,
      'stop' => config.shutterStopValue,
      _ => action,
    };
    final targetDir =
        config.resolveShutterDirection(mapped, ShutterDirection.idle);
    _updateDeviceRuntimeState(
      deviceId,
      (s) => s.shutterMoving == targetDir
          ? s
          : s.copyWith(shutterMoving: targetDir),
    );
    _launchSetDps(deviceId, {config.shutterControlDp: mapped});
  }

  void setShutterPosition(String deviceId, int percent) {
    final config = _deviceMap[deviceId];
    if (config == null) return;
    if (config.locked) {
      _showLockNotice(
        '${config.name} est verrouillé — déverrouillez pour actionner',
      );
      return;
    }
    final clamped = percent.clamp(0, 100);
    _updateDeviceRuntimeState(
      deviceId,
      (s) => s.shutterPosition == clamped
          ? s
          : s.copyWith(shutterPosition: clamped),
    );
    _launchSetDps(deviceId, {config.shutterPositionDp: clamped});
  }

  void refreshDevice(String deviceId) {
    unawaited(_controllers[deviceId]?.refresh());
    final cfg = _deviceMap[deviceId];
    if (cfg != null && !HybridDeviceController.isPrivateLanIp(cfg.ip)) {
      unawaited(_lanResolver.resolveMissingIps());
    }
  }

  void addOrUpdateDevice(DeviceConfig config) {
    if (_disposed) return;
    final existingIdx = _devices.indexWhere((d) => d.id == config.id);
    final existing = existingIdx >= 0 ? _devices[existingIdx] : null;
    if (existing == config) return;
    final updated = List<DeviceConfig>.of(_devices);
    if (existingIdx >= 0) {
      updated[existingIdx] = config;
    } else {
      updated.add(config);
    }
    final shouldReconnect =
        import_helpers.needsControllerReconnect(existing, config);
    _setDevices(updated);
    _repository.saveDevices(updated);
    if (shouldReconnect) _reattachController(config);
  }

  void saveSmartLifeToken(SmartLifeTokenInfo tokenInfo) {
    if (_disposed) return;
    _smartLifeToken = tokenInfo;
    _repository.saveSmartLifeToken(tokenInfo);
    notifyListeners();
  }

  Future<void> importDevicesFromSmartLife(
    SmartLifeTokenInfo tokenInfo,
    List<SmartLifeImportedDevice> imported,
  ) async {
    _smartLifeToken = tokenInfo;
    _repository.saveSmartLifeToken(tokenInfo);

    final batch = import_helpers.mergeSmartLifeBatch(_devices, imported);
    _setDevices(batch.devices);
    _repository.saveDevices(batch.devices);
    for (final cfg in batch.changed) {
      _reattachController(cfg);
    }
    unawaited(
      _lanResolver.resolveMissingIps().catchError(
        (Object err, StackTrace st) =>
            DiagnosticLog.recordError('WARN', 'lan_resolve', err, st),
      ),
    );
    if (!_localOnlyMode) {
      unawaited(
        _syncDeviceStrategies().catchError(
          (Object err, StackTrace st) =>
              DiagnosticLog.recordError('WARN', 'strategy_sync', err, st),
        ),
      );
    }
  }

  void importDeviceFromTuyaCloud(ImportedTuyaDeviceInfo info) {
    final existing = _deviceMap[info.deviceId] ??
        _devices.where((d) => d.deviceId == info.deviceId).firstOrNull;
    final merged = mergeImportedDevice(
      existing: existing,
      id: info.deviceId,
      name: info.name,
      defaultRoom: _defaultImportRoom,
      category: info.category,
      rawChannels: info.channels,
      localKey: info.localKey,
      lanIp: '',
    );
    addOrUpdateDevice(merged);
    unawaited(_lanResolver.resolveMissingIps());
  }

  Future<void> importPairedSmartLifeDevice({
    required SmartLifeTokenInfo tokenInfo,
    required SmartLifeImportedDevice imported,
    required String customName,
    required String customRoom,
    required DeviceType customType,
    required List<ChannelConfig> customChannels,
    String lanIpOverride = '',
    TuyaProtocolVersion? protocolVersionOverride,
  }) async {
    final finalName =
        customName.trim().isNotEmpty ? customName.trim() : imported.name;
    final finalRoom = customRoom.trim().isNotEmpty
        ? customRoom.trim()
        : (imported.roomName.trim().isNotEmpty
            ? imported.roomName
            : _defaultImportRoom);
    final finalChannels = customType == DeviceType.rollerShutter
        ? const <ChannelConfig>[]
        : (customChannels.isNotEmpty ? customChannels : imported.channels);

    _smartLifeToken = tokenInfo;
    _repository.saveSmartLifeToken(tokenInfo);

    final mutable = List<DeviceConfig>.of(_devices);
    final existingIdx = mutable
        .indexWhere((d) => d.id == imported.id || d.deviceId == imported.id);
    final existing = existingIdx >= 0 ? mutable[existingIdx] : null;
    final merged = mergeImportedDevice(
      existing: existing,
      id: imported.id,
      name: finalName,
      defaultRoom: finalRoom,
      category: imported.category,
      rawChannels: finalChannels,
      localKey: imported.localKey,
      lanIp: lanIpOverride.trim().isNotEmpty
          ? lanIpOverride.trim()
          : imported.lanIp,
    ).copyWith(
      room: finalRoom,
      type: customType,
      channels: finalChannels,
      protocolVersion: protocolVersionOverride,
    );
    if (existingIdx >= 0) {
      mutable[existingIdx] = merged;
    } else {
      mutable.add(merged);
    }
    _setDevices(mutable);
    _repository.saveDevices(mutable);
    _reattachController(merged);
    unawaited(_lanResolver.resolveMissingIps());
    if (!_localOnlyMode) unawaited(_syncDeviceStrategies());
  }

  void addPairedLocalDevice({
    required DiscoveredTuyaDevice discovered,
    required String customName,
    required String customRoom,
    required DeviceType type,
    required List<ChannelConfig> channels,
  }) {
    final gwId = discovered.gwId;
    final existing = _deviceMap[gwId] ??
        (gwId.isNotEmpty
            ? _devices.where((d) => d.deviceId == gwId).firstOrNull
            : null);
    final id = existing?.id ??
        (gwId.isNotEmpty
            ? gwId
            : 'local-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}');
    final protocolVersion = discovered.version.isNotEmpty
        ? TuyaProtocolVersion.fromCode(discovered.version)
        : (existing?.protocolVersion ?? TuyaProtocolVersion.v33);
    final base = existing ??
        DeviceConfig(
          id: id,
          name: customName.trim().isNotEmpty
              ? customName.trim()
              : 'Appareil Tuya',
          room: customRoom.trim().isNotEmpty
              ? customRoom.trim()
              : _defaultImportRoom,
          type: type,
          deviceId: gwId,
        );
    final updated = base.copyWith(
      name: customName.trim().isNotEmpty ? customName.trim() : base.name,
      room: customRoom.trim().isNotEmpty ? customRoom.trim() : base.room,
      type: type,
      ip: discovered.ip.isNotEmpty ? discovered.ip : base.ip,
      deviceId: gwId.isNotEmpty ? gwId : base.deviceId,
      protocolVersion: protocolVersion,
      channels: type == DeviceType.rollerShutter ? const [] : channels,
    );
    addOrUpdateDevice(updated);
  }

  void deleteDevice(String deviceId) {
    _detachController(deviceId);
    _lanResolver.pruneDevice(deviceId);
    final updated = _devices.where((d) => d.id != deviceId).toList();
    _setDevices(updated);
    _repository.saveDevices(updated);
    _deviceStateNotifiers.remove(deviceId)?.dispose();
    if (runtimeStates.value.containsKey(deviceId)) {
      final next = Map<String, DeviceRuntimeState>.of(runtimeStates.value)
        ..remove(deviceId);
      runtimeStates.value = next;
    }
  }

  // Updates
  void checkForUpdatesManual() => unawaited(_updateManager.checkForUpdate(force: true));
  void saveUpdateGitHubToken(String token) =>
      unawaited(_updateManager.saveGitHubTokenAndRecheck(token));
  void downloadUpdate(AppReleaseInfo release) =>
      unawaited(_updateManager.downloadUpdate(release));
  void installReadyUpdate() => unawaited(_updateManager.installReadyUpdate());
  void skipUpdateVersion(String version) => _updateManager.skipVersion(version);
  void dismissUpdate() => _updateManager.dismiss();
  Future<bool> openUpdateReleasePage(AppReleaseInfo release) =>
      _updateManager.openReleasePage(release);

  // Privacy / LAN
  void setLocalOnlyMode(bool enabled) {
    if (_localOnlyMode == enabled) return;
    _localOnlyMode = enabled;
    _repository.saveLocalOnlyMode(enabled);
    notifyListeners();
    for (final d in _devices) {
      _reattachController(d);
    }
    if (!enabled) unawaited(_syncDeviceStrategies());
  }

  void clearCloudToken() {
    _smartLifeToken = null;
    _repository.saveSmartLifeToken(null);
    notifyListeners();
    for (final d in _devices) {
      _reattachController(d);
    }
  }

  void rescanAndHealAllLanIps() => unawaited(_lanResolver.healAll());
  void startLanScan() => _lanResolver.startScan();
  void stopLanScan() => _lanResolver.stopScan();

  // Phone sync
  String exportDevicesJson() => _repository.exportDevicesJson(_devices);

  void startPhoneSyncServer() {
    if (_devices.isEmpty) return;
    unawaited(
      _phoneSync.start(
        infoProvider: () => (_devices.length, _devices.map((d) => d.name).toList()),
        jsonProvider: exportDevicesJson,
      ),
    );
  }

  void stopPhoneSyncServer() => unawaited(_phoneSync.stop());

  void discoverPhoneSyncPeers() {
    final gen = ++_phoneSyncClientGen;
    phoneSyncClientState.value = const PhoneSyncSearching();
    unawaited(
      PhoneSyncClient.discoverPhones().then(
        (peers) {
          if (gen != _phoneSyncClientGen || _disposed) return;
          phoneSyncClientState.value =
              peers.isEmpty ? const PhoneSyncNotFound() : PhoneSyncFound(peers);
        },
        onError: (Object err) {
          if (gen != _phoneSyncClientGen || _disposed) return;
          phoneSyncClientState.value = PhoneSyncError('$err');
        },
      ),
    );
  }

  void probePhoneSyncPeer(String addressInput) {
    final gen = ++_phoneSyncClientGen;
    phoneSyncClientState.value = const PhoneSyncSearching();
    unawaited(
      PhoneSyncClient.probePhone(addressInput).then(
        (peer) {
          if (gen != _phoneSyncClientGen || _disposed) return;
          phoneSyncClientState.value = PhoneSyncFound([peer]);
        },
        onError: (Object err) {
          if (gen != _phoneSyncClientGen || _disposed) return;
          phoneSyncClientState.value = PhoneSyncError('$err');
        },
      ),
    );
  }

  void syncDevicesFromPhone(PhoneSyncPeer peer) {
    final gen = ++_phoneSyncClientGen;
    phoneSyncClientState.value = PhoneSyncSyncing(peer);
    unawaited(() async {
      try {
        final rawJson = await PhoneSyncClient.fetchExportJson(peer.ip, peer.port);
        if (gen != _phoneSyncClientGen || _disposed) return;
        final count = _importDevicesFromJsonInternal(rawJson);
        phoneSyncClientState.value = PhoneSyncSynced(count, peer: peer);
      } catch (err) {
        if (gen != _phoneSyncClientGen || _disposed) return;
        phoneSyncClientState.value = PhoneSyncError('$err');
      }
    }());
  }

  void importDevicesFromJson(String rawJson) {
    final gen = ++_phoneSyncClientGen;
    try {
      final count = _importDevicesFromJsonInternal(rawJson);
      if (gen == _phoneSyncClientGen && !_disposed) {
        phoneSyncClientState.value = PhoneSyncSynced(count);
      }
    } catch (err) {
      if (gen == _phoneSyncClientGen && !_disposed) {
        phoneSyncClientState.value = PhoneSyncError('$err');
      }
    }
  }

  void resetPhoneSyncClient() {
    _phoneSyncClientGen++;
    phoneSyncClientState.value = const PhoneSyncIdle();
  }

  int _importDevicesFromJsonInternal(String rawJson) {
    final imported = PhoneSyncClient.parseExportedDevices(rawJson);
    final batch = import_helpers.mergeExportedDevicesBatch(_devices, imported);
    _setDevices(batch.devices);
    _repository.saveDevices(batch.devices);
    for (final cfg in batch.toReconnect) {
      _reattachController(cfg);
    }
    if (batch.devices
        .any((d) => !HybridDeviceController.isPrivateLanIp(d.ip))) {
      unawaited(
        _lanResolver.resolveMissingIps().catchError(
          (Object err, StackTrace st) =>
              DiagnosticLog.recordError('WARN', 'lan_resolve', err, st),
        ),
      );
    }
    return imported.length;
  }

  void _setDevices(List<DeviceConfig> updated) {
    if (_disposed) return;
    _devices = List<DeviceConfig>.unmodifiable(updated);
    _deviceMap = {for (final d in _devices) d.id: d};
    notifyListeners();
  }

  void _updateDeviceRuntimeState(
    String deviceId,
    DeviceRuntimeState Function(DeviceRuntimeState) transform,
  ) {
    final map = runtimeStates.value;
    final cur = map[deviceId] ?? emptyRuntimeState;
    final next = transform(cur);
    if (next == cur) return;
    runtimeStates.value = {...map, deviceId: next};
    _deviceStateNotifiers[deviceId]?.value = next;
  }

  void _launchSetDps(String deviceId, Map<int, Object?> dps) {
    unawaited(_controllers[deviceId]?.setDps(dps));
  }

  Future<void> _syncDeviceStrategies() async {
    final token = _smartLifeToken;
    if (token == null || _disposed) return;
    final SmartLifeTokenInfo activeToken;
    try {
      activeToken = await SmartLifeImporter.refreshTokenIfNeeded(token, (u) {
        if (_disposed) return;
        _smartLifeToken = u;
        _repository.saveSmartLifeToken(u);
        notifyListeners();
      });
    } catch (e, st) {
      DiagnosticLog.recordError('WARN', 'strategy_sync_token', e, st);
      return;
    }
    if (_disposed) return;
    final toSync = _devices
        .where((d) => d.type == DeviceType.rollerShutter && !d.strategySynced)
        .toList();
    for (final dev in toSync) {
      if (_disposed) return;
      try {
        final st = await SmartLifeImporter.fetchLocalStrategy(
          activeToken,
          dev.deviceId,
        );
        if (_disposed) return;
        final latest = _deviceMap[dev.id];
        if (latest == null) continue;
        addOrUpdateDevice(
          latest.copyWith(
            shutterControlDp: st.shutterControlDp,
            shutterOpenValue: st.shutterOpenValue,
            shutterCloseValue: st.shutterCloseValue,
            shutterStopValue: st.shutterStopValue,
            shutterSupportsPosition: st.shutterSupportsPosition,
            strategySynced: true,
          ),
        );
      } catch (e, st) {
        DiagnosticLog.recordError('WARN', 'strategy_sync_device', e, st);
      }
    }
  }

  void _reattachController(DeviceConfig config) {
    _detachController(config.id);
    _attachController(config, warmOnConnect: _isForeground);
  }

  void _attachController(DeviceConfig config, {bool warmOnConnect = false}) {
    final controller = HybridDeviceController(
      config: config,
      tokenProvider: () => _smartLifeToken,
      onTokenUpdated: (updated) {
        if (_disposed) return;
        _smartLifeToken = updated;
        _repository.saveSmartLifeToken(updated);
        notifyListeners();
      },
      onWrongIpOrKey: () {
        if (!_disposed) unawaited(_lanResolver.healDevice(config.id));
      },
      localOnlyProvider: () => _localOnlyMode,
      isForegroundProvider: () => _isForeground,
    );
    _controllers[config.id] = controller;

    void listener() {
      if (_disposed) return;
      final st = controller.state.value;
      final notifier = _deviceStateNotifiers.putIfAbsent(
        config.id,
        () => ValueNotifier(st),
      );
      if (notifier.value != st) notifier.value = st;
      if (runtimeStates.value[config.id] != st) {
        runtimeStates.value = {...runtimeStates.value, config.id: st};
      }
      if (config.type == DeviceType.rollerShutter && st.dps.isNotEmpty) {
        _maybeAutoDetectNumericShutter(config, st);
      }
    }

    _controllerListeners[config.id] = listener;
    controller.state.addListener(listener);
    listener();

    unawaited(() async {
      await controller.connect();
      if (warmOnConnect &&
          !_disposed &&
          identical(_controllers[config.id], controller)) {
        controller.preWarm(_preWarmResumeMs);
      }
    }());
  }

  void _maybeAutoDetectNumericShutter(
    DeviceConfig initial,
    DeviceRuntimeState st,
  ) {
    final latest = _deviceMap[initial.id] ?? initial;
    if (latest.shutterOpenValue == '1' && latest.strategySynced) return;
    final ctrlVal = st.dps[latest.shutterControlDp]?.toString();
    if (ctrlVal == null || !_numericShutterCodes.contains(ctrlVal)) return;
    addOrUpdateDevice(
      latest.copyWith(
        shutterOpenValue: '1',
        shutterCloseValue: '2',
        shutterStopValue: '3',
        shutterUseOnOff: false,
        shutterSupportsPosition: st.dps.containsKey(latest.shutterPositionDp) ||
            st.dps.containsKey(latest.shutterCurrentPosDp),
        strategySynced: true,
      ),
    );
  }

  void _detachController(String deviceId) {
    final ctrl = _controllers.remove(deviceId);
    final listener = _controllerListeners.remove(deviceId);
    if (ctrl != null) {
      if (listener != null) ctrl.state.removeListener(listener);
      ctrl.releaseWarmSocket();
      ctrl.dispose();
    }
  }

  static bool isGenericChannelName(String name) =>
      import_helpers.isGenericChannelName(name);

  static DeviceConfig mergeImportedDevice({
    required DeviceConfig? existing,
    required String id,
    required String name,
    required String defaultRoom,
    required String category,
    required List<ChannelConfig> rawChannels,
    required String localKey,
    required String lanIp,
  }) =>
      import_helpers.mergeImportedDevice(
        existing: existing,
        id: id,
        name: name,
        defaultRoom: defaultRoom,
        category: category,
        rawChannels: rawChannels,
        localKey: localKey,
        lanIp: lanIp,
      );

  @override
  void dispose() {
    _disposed = true;
    _backgroundDisconnectTimer?.cancel();
    _updateStartupTimer?.cancel();
    _lockNoticeTimer?.cancel();
    _phoneSyncClientGen++;
    _lanResolver.dispose();
    _updateManager.close();
    _phoneSync.dispose();
    for (final id in _controllers.keys.toList()) {
      _detachController(id);
    }
    for (final n in _deviceStateNotifiers.values) {
      n.dispose();
    }
    _deviceStateNotifiers.clear();
    runtimeStates.dispose();
    phoneSyncClientState.dispose();
    lockNotice.dispose();
    platform.markWifiLockReleased();
    super.dispose();
  }
}
