import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'device_state_reducer.dart';
import 'smart_life_importer.dart';
import 'tuya_local_client.dart';
import 'tuya_transport.dart';

class HybridDeviceController implements DeviceController {
  HybridDeviceController({
    required this.config,
    required SmartLifeTokenInfo? Function() tokenProvider,
    required void Function(SmartLifeTokenInfo) onTokenUpdated,
    this.onWrongIpOrKey,
    bool Function()? localOnlyProvider,
    bool Function()? isForegroundProvider,
  })  : _tokenProvider = tokenProvider,
        _onTokenUpdated = onTokenUpdated,
        _localOnlyProvider = localOnlyProvider ?? (() => false),
        _isForegroundProvider = isForegroundProvider ?? (() => true),
        _state = ValueNotifier(DeviceStateReducer.initialState(config)) {
    if (isPrivateLanIp(config.ip) &&
        config.localKey.length >= TuyaTransport.localKeyLen) {
      _localClient = TuyaLocalClient(
        config: config,
        onWrongIpOrKey: onWrongIpOrKey,
        isForegroundProvider: _isForegroundProvider,
      );
    }
  }

  static const int _cloudInitialDelayMs = 1800;
  static const int _cloudPollIntervalMs = 6000;

  static bool isPrivateLanIp(String ip) => TuyaTransport.isPrivateLanIp(ip);

  final DeviceConfig config;
  final SmartLifeTokenInfo? Function() _tokenProvider;
  final void Function(SmartLifeTokenInfo) _onTokenUpdated;
  final void Function()? onWrongIpOrKey;
  final bool Function() _localOnlyProvider;
  final bool Function() _isForegroundProvider;

  final ValueNotifier<DeviceRuntimeState> _state;
  TuyaLocalClient? _localClient;
  VoidCallback? _localListener;
  bool _cloudLoopRunning = false;
  int _cloudLoopGeneration = 0;
  bool _cloudWakeupPending = false;
  bool _disposed = false;
  bool _stateDisposed = false;
  Completer<void>? _cloudWakeup;

  @override
  ValueListenable<DeviceRuntimeState> get state => _state;

  @override
  Future<void> connect() async {
    if (_stateDisposed) return;
    _disposed = false;
    final client = _localClient;
    if (client != null) {
      _ensureLocalObserver(client);
      await client.connect();
      if (_disposed) return;
    }

    if (client == null && _localOnlyProvider()) {
      _state.value = _state.value.copyWith(
        connectionState: ConnectionState.offline,
        errorMessage: 'IP locale introuvable (mode 100 % local)',
      );
    }

    if (!_localOnlyProvider()) {
      _ensureCloudPoller();
    }
  }

  @override
  Future<void> disconnect() async {
    _disposed = true;
    _cloudLoopRunning = false;
    _cloudLoopGeneration++;
    _triggerCloudWakeup();
    final client = _localClient;
    if (client != null) {
      if (_localListener != null) {
        client.state.removeListener(_localListener!);
        _localListener = null;
      }
      await client.disconnect();
    }
  }

  @override
  void dispose() {
    if (_stateDisposed) return;
    _stateDisposed = true;
    _disposed = true;
    _cloudLoopRunning = false;
    _cloudLoopGeneration++;
    _triggerCloudWakeup();
    final client = _localClient;
    if (client != null) {
      if (_localListener != null) {
        client.state.removeListener(_localListener!);
        _localListener = null;
      }
      client.dispose();
    }
    _state.dispose();
  }

  void _setState(DeviceRuntimeState next) {
    if (!_stateDisposed) {
      _state.value = next;
    }
  }

  @override
  Future<void> setDps(Map<int, Object?> dps) async {
    if (dps.isEmpty || _stateDisposed) return;
    _setState(
      DeviceStateReducer.applyOptimisticDps(
        _state.value,
        config,
        dps,
      ),
    );

    if (_canUseLocalClient()) {
      await _localClient!.setDps(dps);
      return;
    }
    if (_localOnlyProvider()) {
      _state.value = _state.value.copyWith(
        errorMessage: 'Hors ligne en LAN (mode 100 % local)',
      );
      return;
    }

    final token = _tokenProvider();
    if (token == null) return;
    final commands = mapDpsToCloudCommands(dps);
    if (commands.isEmpty) return;

    final sw = Stopwatch()..start();
    try {
      final activeToken = await SmartLifeImporter.refreshTokenIfNeeded(
        token,
        _onTokenUpdated,
      );
      if (_disposed) return;
      await SmartLifeImporter.sendDeviceCommands(
        activeToken,
        config.deviceId,
        commands,
      );
      sw.stop();
      if (_disposed) return;
      _state.value = _state.value.copyWith(
        connectionState: ConnectionState.cloud,
        latencyMs: sw.elapsedMilliseconds.clamp(1, 9999),
        errorMessage: null,
      );
    } catch (err) {
      if (_disposed) return;
      _state.value = _state.value.copyWith(errorMessage: '$err');
    }
  }

  @override
  Future<void> refresh() async {
    if (_canUseLocalClient()) {
      await _localClient!.refresh();
    } else if (!_localOnlyProvider()) {
      await _fetchCloudStatus();
    }
  }

  @override
  void onForegroundResumed() {
    _localClient?.onForegroundResumed();
    if (!_localOnlyProvider()) _triggerCloudWakeup();
  }

  @override
  void preWarm([int durationMs = DeviceController.defaultPreWarmMs]) {
    _localClient?.preWarm(durationMs);
  }

  @override
  void releaseWarmSocket() {
    _localClient?.releaseWarmSocket();
  }

  bool _canUseLocalClient() {
    final client = _localClient;
    if (client == null) return false;
    return client.state.value.connectionState == ConnectionState.connected ||
        _localOnlyProvider() ||
        _tokenProvider() == null;
  }

  void _ensureLocalObserver(TuyaLocalClient client) {
    if (_localListener != null) return;
    _localListener = () {
      if (_stateDisposed) return;
      final lanState = client.state.value;
      if (lanState.connectionState == ConnectionState.connected ||
          _state.value.connectionState != ConnectionState.cloud) {
        _setState(lanState);
      }
    };
    client.state.addListener(_localListener!);
  }

  void _ensureCloudPoller() {
    if (_cloudLoopRunning || _stateDisposed) return;
    _cloudLoopRunning = true;
    final gen = ++_cloudLoopGeneration;
    unawaited(_runCloudLoop(gen));
  }

  Future<void> _runCloudLoop(int generation) async {
    try {
      if (_localClient != null) {
        await Future<void>.delayed(
          const Duration(milliseconds: _cloudInitialDelayMs),
        );
      }
      while (!_disposed &&
          _cloudLoopRunning &&
          _cloudLoopGeneration == generation) {
        if (_isForegroundProvider() &&
            !_localOnlyProvider() &&
            _localClient?.state.value.connectionState !=
                ConnectionState.connected) {
          await _fetchCloudStatus();
        }
        if (_disposed ||
            !_cloudLoopRunning ||
            _cloudLoopGeneration != generation) {
          break;
        }
        if (_cloudWakeupPending) {
          _cloudWakeupPending = false;
          continue;
        }
        _cloudWakeup ??= Completer<void>();
        if (_isForegroundProvider()) {
          try {
            await _cloudWakeup!.future
                .timeout(const Duration(milliseconds: _cloudPollIntervalMs));
          } on TimeoutException {
            // Next poll tick.
          }
        } else {
          await _cloudWakeup!.future;
        }
        _cloudWakeup = null;
      }
    } finally {
      if (_cloudLoopGeneration == generation) {
        _cloudLoopRunning = false;
      }
    }
  }

  void _triggerCloudWakeup() {
    final w = _cloudWakeup;
    if (w != null && !w.isCompleted) {
      _cloudWakeupPending = false;
      w.complete();
    } else {
      _cloudWakeupPending = true;
    }
  }

  Future<void> _fetchCloudStatus() async {
    final token = _tokenProvider();
    if (token == null) {
      if (_localClient == null) {
        _state.value = _state.value.copyWith(
          connectionState: ConnectionState.offline,
          errorMessage: 'IP locale introuvable',
        );
      }
      return;
    }

    final sw = Stopwatch()..start();
    try {
      final activeToken = await SmartLifeImporter.refreshTokenIfNeeded(
        token,
        _onTokenUpdated,
      );
      if (_disposed) return;
      final statusMap = await SmartLifeImporter.fetchDeviceStatus(
        activeToken,
        config.deviceId,
      );
      sw.stop();
      if (_disposed) return;
      final rtt = sw.elapsedMilliseconds.clamp(1, 9999);
      _state.value = DeviceStateReducer.applyCloudStatus(
        _state.value,
        config,
        statusMap,
        rtt,
      );
    } catch (err) {
      if (_disposed) return;
      if (_localClient?.state.value.connectionState !=
          ConnectionState.connected) {
        _state.value = _state.value.copyWith(
          connectionState: ConnectionState.offline,
          errorMessage: '$err',
        );
      }
    }
  }

  List<MapEntry<String, Object?>> mapDpsToCloudCommands(
    Map<int, Object?> dps,
  ) {
    final list = <MapEntry<String, Object?>>[];
    dps.forEach((dpId, value) {
      if (config.type == DeviceType.rollerShutter) {
        if (dpId == config.shutterControlDp) {
          final raw = value?.toString() ?? '';
          final cloudVal = raw == config.shutterOpenValue
              ? 'open'
              : raw == config.shutterCloseValue
                  ? 'close'
                  : raw == config.shutterStopValue
                      ? 'stop'
                      : raw;
          list.add(MapEntry('control', cloudVal));
        } else if (dpId == config.shutterPositionDp) {
          list.add(MapEntry('percent_control', value));
        }
      } else if (dpId == config.countdownDp) {
        list.add(MapEntry('countdown_1', value));
      } else {
        final match = config.channels.where((c) => c.dpId == dpId);
        final code =
            match.isNotEmpty ? match.first.commandCode : 'switch_$dpId';
        list.add(MapEntry(code, value));
      }
    });
    return list;
  }
}
