import '../model/device_models.dart';

class DeviceStateReducer {
  DeviceStateReducer._();

  static const double _powerScale = 10.0;
  static const int _maxWattHistory = 24;
  static const int _minShutterPos = 0;
  static const int _maxShutterPos = 100;
  static const int _primaryCountdownKey = 1;

  static DeviceRuntimeState initialState(DeviceConfig config) =>
      DeviceRuntimeState(
        connectionState: ConnectionState.connecting,
        channelStates: {for (final ch in config.channels) ch.dpId: false},
      );

  static DeviceRuntimeState applyLocalDps(
    DeviceRuntimeState current,
    DeviceConfig config,
    Map<int, Object?> dps,
    int? rttMs,
  ) {
    var dpsChanged = false;
    for (final entry in dps.entries) {
      if (current.dps[entry.key] != entry.value) {
        dpsChanged = true;
        break;
      }
    }
    final mergedDps = dpsChanged ? {...current.dps, ...dps} : current.dps;
    final updatedChannels = _updateChannels(
      current.channelStates,
      config,
      (ch) => dps[ch.dpId],
    );
    final updatedPower = _updatePowerMetrics(
      current.power,
      powerRaw: _asInt(dps[config.powerDp]),
      voltageRaw: _asInt(dps[config.voltageDp]),
      currentRaw: _asInt(dps[config.currentDp]),
    );
    final updatedCountdowns = _updateCountdown(
      current.countdownSeconds,
      _asInt(dps[config.countdownDp]),
    );
    final rawPos = _asInt(dps[config.shutterCurrentPosDp]) ??
        _asInt(dps[config.shutterPositionDp]) ??
        current.shutterPosition;
    final shutterPos = rawPos.clamp(_minShutterPos, _maxShutterPos);
    final shutterDir = config.resolveShutterDirection(
      _asString(dps[config.shutterControlDp]),
      current.shutterMoving,
    );
    final nextLatency = rttMs ?? current.latencyMs;

    if (!dpsChanged &&
        identical(updatedChannels, current.channelStates) &&
        identical(updatedPower, current.power) &&
        identical(updatedCountdowns, current.countdownSeconds) &&
        shutterPos == current.shutterPosition &&
        shutterDir == current.shutterMoving &&
        nextLatency == current.latencyMs) {
      return current;
    }

    return current.copyWith(
      latencyMs: nextLatency,
      dps: mergedDps,
      channelStates: updatedChannels,
      countdownSeconds: updatedCountdowns,
      power: updatedPower,
      shutterPosition: shutterPos,
      shutterMoving: shutterDir,
    );
  }

  static DeviceRuntimeState applyOptimisticDps(
    DeviceRuntimeState current,
    DeviceConfig config,
    Map<int, Object?> dps,
  ) {
    var dpsChanged = false;
    for (final entry in dps.entries) {
      if (current.dps[entry.key] != entry.value) {
        dpsChanged = true;
        break;
      }
    }
    final updatedChannels = _updateChannels(
      current.channelStates,
      config,
      (ch) => dps[ch.dpId],
    );
    final rawPos =
        _asInt(dps[config.shutterPositionDp]) ?? current.shutterPosition;
    final shutterPos = rawPos.clamp(_minShutterPos, _maxShutterPos);
    final shutterDir = config.resolveShutterDirection(
      _asString(dps[config.shutterControlDp]),
      current.shutterMoving,
    );
    if (!dpsChanged &&
        identical(updatedChannels, current.channelStates) &&
        shutterPos == current.shutterPosition &&
        shutterDir == current.shutterMoving) {
      return current;
    }
    return current.copyWith(
      dps: dpsChanged ? {...current.dps, ...dps} : current.dps,
      channelStates: updatedChannels,
      shutterPosition: shutterPos,
      shutterMoving: shutterDir,
    );
  }

  static DeviceRuntimeState applyCloudStatus(
    DeviceRuntimeState current,
    DeviceConfig config,
    Map<String, Object?> statusMap,
    int rttMs,
  ) {
    final updatedChannels = _updateChannels(current.channelStates, config, (ch) {
      return statusMap[ch.commandCode] ??
          statusMap['switch_${ch.dpId}'] ??
          (ch.dpId == 1 ? (statusMap['switch'] ?? statusMap['switch_led']) : null);
    });
    final updatedPower = _updatePowerMetrics(
      current.power,
      powerRaw: _asInt(statusMap['cur_power']),
      voltageRaw: _asInt(statusMap['cur_voltage']),
      currentRaw: _asInt(statusMap['cur_current']),
    );
    final updatedCountdowns = _updateCountdown(
      current.countdownSeconds,
      _asInt(statusMap['countdown_1']),
    );
    final rawPos = _asInt(statusMap['percent_state']) ??
        _asInt(statusMap['percent_control']) ??
        current.shutterPosition;
    final shutterPos = rawPos.clamp(_minShutterPos, _maxShutterPos);
    final ctrlRaw = _asString(statusMap['control'])?.toLowerCase();
    final shutterDir = switch (ctrlRaw) {
      'open' => ShutterDirection.opening,
      'close' => ShutterDirection.closing,
      'stop' => ShutterDirection.idle,
      _ => current.shutterMoving,
    };

    if (current.connectionState == ConnectionState.cloud &&
        current.latencyMs == rttMs &&
        current.errorMessage == null &&
        identical(updatedChannels, current.channelStates) &&
        identical(updatedCountdowns, current.countdownSeconds) &&
        identical(updatedPower, current.power) &&
        shutterPos == current.shutterPosition &&
        shutterDir == current.shutterMoving) {
      return current;
    }

    return current.copyWith(
      connectionState: ConnectionState.cloud,
      latencyMs: rttMs,
      errorMessage: null,
      channelStates: updatedChannels,
      countdownSeconds: updatedCountdowns,
      power: updatedPower,
      shutterPosition: shutterPos,
      shutterMoving: shutterDir,
    );
  }

  static Map<int, bool> _updateChannels(
    Map<int, bool> current,
    DeviceConfig config,
    Object? Function(ChannelConfig ch) lookup,
  ) {
    Map<int, bool>? copy;
    for (final ch in config.channels) {
      final raw = lookup(ch);
      final boolVal = _asBool(raw);
      if (boolVal == null) continue;
      if (current[ch.dpId] != boolVal) {
        copy ??= Map<int, bool>.of(current);
        copy[ch.dpId] = boolVal;
      }
    }
    return copy ?? current;
  }

  static PowerMetrics _updatePowerMetrics(
    PowerMetrics current, {
    int? powerRaw,
    int? voltageRaw,
    int? currentRaw,
  }) {
    if (powerRaw == null && voltageRaw == null && currentRaw == null) {
      return current;
    }
    final watts = powerRaw != null ? powerRaw / _powerScale : current.watts;
    final voltage =
        voltageRaw != null ? voltageRaw / _powerScale : current.voltage;
    final currentMa = currentRaw ?? current.currentMa;
    if (watts == 0.0 &&
        current.watts == 0.0 &&
        voltage == current.voltage &&
        currentMa == current.currentMa &&
        current.historyWatts.isNotEmpty &&
        current.historyWatts.last == 0.0) {
      return current;
    }
    final history = powerRaw != null
        ? _appendWattHistory(current.historyWatts, watts)
        : current.historyWatts;
    return PowerMetrics(
      watts: watts,
      voltage: voltage,
      currentMa: currentMa,
      historyWatts: history,
    );
  }

  static List<double> _appendWattHistory(List<double> prev, double nextWatt) {
    final startIdx = (prev.length - (_maxWattHistory - 1)).clamp(0, prev.length);
    return [...prev.sublist(startIdx), nextWatt];
  }

  static Map<int, int> _updateCountdown(
    Map<int, int> current,
    int? rawSeconds,
  ) {
    if (rawSeconds == null || current[_primaryCountdownKey] == rawSeconds) {
      return current;
    }
    return {...current, _primaryCountdownKey: rawSeconds};
  }

  static bool? _asBool(Object? v) {
    if (v is bool) return v;
    if (v is String) {
      if (v.toLowerCase() == 'true') return true;
      if (v.toLowerCase() == 'false') return false;
    }
    return null;
  }

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }

  static String? _asString(Object? v) => v?.toString();
}
