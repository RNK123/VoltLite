import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'tuya_local_client.dart';
import 'vesync_client.dart';
import 'vesync_state_reconciler.dart';

/// Cloud controller for VeSync / Levoit air purifiers.
/// Always communicates with VeSync cloud independently of Tuya local-only mode.
class VeSyncPurifierController implements DeviceController {
  VeSyncPurifierController({
    required this.config,
    required VeSyncTokenInfo? Function() tokenProvider,
    VeSyncClient? client,
    bool Function()? isForegroundProvider,
    this.pollInterval = const Duration(seconds: 15),
  })  : _tokenProvider = tokenProvider,
        _client = client ?? VeSyncClient(),
        _ownsClient = client == null,
        _isForegroundProvider = isForegroundProvider ?? (() => true),
        _state = ValueNotifier(
          const DeviceRuntimeState(
            connectionState: ConnectionState.connecting,
            channelStates: {1: false},
            purifier: AirPurifierState(),
          ),
        );

  final DeviceConfig config;
  final VeSyncTokenInfo? Function() _tokenProvider;
  final VeSyncClient _client;
  final bool _ownsClient;
  final bool Function() _isForegroundProvider;
  final Duration pollInterval;

  final ValueNotifier<DeviceRuntimeState> _state;
  VeSyncReconcilerState _reconciler = const VeSyncReconcilerState();
  int _cmdSeq = 0;
  bool _connected = false;
  bool _disposed = false;
  bool _pollInFlight = false;
  Timer? _pollTimer;
  Timer? _tickTimer;

  @override
  ValueListenable<DeviceRuntimeState> get state => _state;

  @override
  Future<void> connect() async {
    if (_disposed) return;
    _connected = true;
    _pollTimer ??= Timer.periodic(pollInterval, (_) {
      if (_connected && !_disposed && _isForegroundProvider()) {
        unawaited(_fetchStatusNow());
      }
    });
    if (_isForegroundProvider()) {
      unawaited(_fetchStatusNow());
    }
    _syncTimerTick();
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _tickTimer?.cancel();
    _tickTimer = null;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _connected = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _tickTimer?.cancel();
    _tickTimer = null;
    if (_ownsClient) _client.close();
    _state.dispose();
  }

  @override
  void onForegroundResumed() {
    if (_disposed || !_connected || !_isForegroundProvider()) return;
    unawaited(_fetchStatusNow());
  }

  @override
  void preWarm([int durationMs = DeviceController.defaultPreWarmMs]) {}

  @override
  void releaseWarmSocket() {}

  @override
  Future<void> refresh() => _fetchStatusNow();

  @override
  Future<void> setDps(Map<int, Object?> dps) async {
    final raw = dps[1] ?? dps[config.primaryDpId];
    if (raw is bool) {
      await setPurifierPower(raw);
    }
  }

  Future<void> setPurifierPower(bool enabled) => _runOptimistic(
        transform: (p) => p.copyWith(enabled: enabled),
        record: (s, prev, now) =>
            VeSyncStateReconciler.recordPower(s, enabled, prev, now),
        call: (token) => _client.setPower(token, config, enabled),
      );

  Future<void> setPurifierMode(String mode) {
    final lower = mode.trim().toLowerCase();
    final normalized = switch (lower) {
      'manual' => 'manual',
      'sleep' => 'sleep',
      _ => 'auto',
    };
    final currentLevel = _state.value.purifier.fanLevel.clamp(1, 4);
    return _runOptimistic(
      transform: (p) => normalized == 'manual'
          ? p.copyWith(enabled: true, mode: 'manual', fanLevel: currentLevel)
          : p.copyWith(enabled: true, mode: normalized),
      record: (s, prev, now) => VeSyncStateReconciler.recordMode(
        s,
        normalized,
        currentLevel,
        prev,
        now,
      ),
      call: (token) => _client.setMode(
        token,
        config,
        normalized,
        currentLevel: currentLevel,
      ),
    );
  }

  Future<void> setPurifierFanLevel(int level) {
    final clamped = level.clamp(1, 4);
    return _runOptimistic(
      transform: (p) =>
          p.copyWith(enabled: true, mode: 'manual', fanLevel: clamped),
      record: (s, prev, now) =>
          VeSyncStateReconciler.recordFanLevel(s, clamped, prev, now),
      call: (token) => _client.setFanLevel(token, config, clamped),
    );
  }

  Future<void> setPurifierDisplay(bool display) => _runOptimistic(
        transform: (p) => p.copyWith(display: display),
        record: (s, prev, now) =>
            VeSyncStateReconciler.recordDisplay(s, display, prev, now),
        call: (token) => _client.setDisplay(token, config, display),
      );

  Future<void> setPurifierChildLock(bool locked) => _runOptimistic(
        transform: (p) => p.copyWith(childLock: locked),
        record: (s, prev, now) =>
            VeSyncStateReconciler.recordChildLock(s, locked, prev, now),
        call: (token) => _client.setChildLock(token, config, locked),
      );

  Future<void> setPurifierAutoPreference(String type, int roomSize) {
    final lower = type.trim().toLowerCase();
    final normalized = switch (lower) {
      'efficient' => 'efficient',
      'quiet' => 'quiet',
      _ => 'default',
    };
    final safeRoomSize = roomSize < 0 ? 0 : roomSize;
    return _runOptimistic(
      transform: (p) => p.copyWith(
        autoPreferenceType: normalized,
        autoRoomSize: safeRoomSize,
      ),
      record: (s, prev, now) =>
          VeSyncStateReconciler.recordAutoPreference(s, normalized, prev, now),
      call: (token) =>
          _client.setAutoPreference(token, config, normalized, safeRoomSize),
    );
  }

  Future<void> setPurifierTimer(int seconds) async {
    if (_disposed) return;
    if (seconds <= 0) {
      await clearPurifierTimer();
      return;
    }
    final previous = _state.value.purifier;
    final optimistic = previous.copyWith(
      timerRemainingSec: seconds,
      timerTotalSec: seconds,
      timerId: '',
    );
    final prevReconciler = _reconciler;
    final seq = ++_cmdSeq;
    _reconciler = VeSyncStateReconciler.recordTimerSet(
      _reconciler,
      DateTime.now().millisecondsSinceEpoch,
    );
    _updatePurifier((_) => optimistic);

    final token = _tokenProvider();
    if (token == null || !token.isValid) {
      _rollback(seq, prevReconciler, previous);
      _setError('Compte VeSync non connecté');
      return;
    }
    try {
      final returnedId = await _client.setTimer(token, config, seconds);
      if (_disposed) return;
      final cur = _state.value;
      final p = cur.purifier;
      final updatedP = (p.timerRemainingSec > 0 &&
              returnedId != null &&
              returnedId.isNotEmpty)
          ? p.copyWith(timerId: returnedId)
          : p;
      _state.value = cur.copyWith(
        purifier: updatedP,
        channelStates: {1: updatedP.enabled},
        connectionState: ConnectionState.cloud,
        errorMessage: null,
      );
    } catch (err) {
      if (_disposed) return;
      _rollback(seq, prevReconciler, previous);
      _setError('$err');
    }
  }

  Future<void> clearPurifierTimer() async {
    if (_disposed) return;
    final previous = _state.value.purifier;
    final oldId = previous.timerId;
    if (previous.timerRemainingSec <= 0 && oldId.isEmpty) return;

    final optimistic = previous.copyWith(
      timerRemainingSec: 0,
      timerTotalSec: 0,
      timerId: '',
    );
    final prevReconciler = _reconciler;
    final seq = ++_cmdSeq;
    _reconciler = VeSyncStateReconciler.recordTimerClear(
      _reconciler,
      DateTime.now().millisecondsSinceEpoch,
    );
    _updatePurifier((_) => optimistic);

    final token = _tokenProvider();
    if (token == null || !token.isValid) {
      _rollback(seq, prevReconciler, previous);
      _setError('Compte VeSync non connecté');
      return;
    }
    try {
      await _client.clearTimer(token, config, timerId: oldId);
      if (_disposed) return;
      final cur = _state.value;
      final p = cur.purifier.copyWith(timerId: '');
      _state.value = cur.copyWith(
        purifier: p,
        channelStates: {1: p.enabled},
        connectionState: ConnectionState.cloud,
        errorMessage: null,
      );
    } catch (err) {
      if (_disposed) return;
      _rollback(seq, prevReconciler, previous);
      _setError('$err');
    }
  }

  Future<void> resetPurifierFilter() => _runOptimistic(
        transform: (p) => p.copyWith(filterLife: 100),
        record: (s, prev, now) =>
            VeSyncStateReconciler.recordFilterReset(s, prev, now),
        call: (token) => _client.resetFilter(token, config),
      );

  Future<void> _runOptimistic({
    required AirPurifierState Function(AirPurifierState) transform,
    required VeSyncReconcilerState Function(
      VeSyncReconcilerState,
      AirPurifierState,
      int,
    ) record,
    required Future<void> Function(VeSyncTokenInfo) call,
  }) async {
    if (_disposed) return;
    final previous = _state.value.purifier;
    final optimistic = transform(previous);
    final prevReconciler = _reconciler;
    final seq = ++_cmdSeq;
    _reconciler = record(
      _reconciler,
      previous,
      DateTime.now().millisecondsSinceEpoch,
    );
    _updatePurifier((_) => optimistic);

    final token = _tokenProvider();
    if (token == null || !token.isValid) {
      _rollback(seq, prevReconciler, previous);
      _setError('Compte VeSync non connecté');
      return;
    }
    final sw = Stopwatch()..start();
    try {
      await call(token);
      sw.stop();
      if (_disposed) return;
      _state.value = _state.value.copyWith(
        connectionState: ConnectionState.cloud,
        latencyMs: sw.elapsedMilliseconds.clamp(1, 9999),
        errorMessage: null,
      );
    } catch (err) {
      if (_disposed) return;
      _rollback(seq, prevReconciler, previous);
      _setError('$err');
    }
  }

  void _rollback(
    int seq,
    VeSyncReconcilerState previousReconciler,
    AirPurifierState previous,
  ) {
    if (_cmdSeq != seq || _disposed) return;
    _reconciler = previousReconciler;
    _state.value = _state.value.copyWith(
      purifier: previous,
      channelStates: {1: previous.enabled},
    );
    _syncTimerTick();
  }

  void _updatePurifier(AirPurifierState Function(AirPurifierState) transform) {
    if (_disposed) return;
    final cur = _state.value;
    final updated = transform(cur.purifier);
    _state.value = cur.copyWith(
      purifier: updated,
      channelStates: {1: updated.enabled},
    );
    _syncTimerTick();
  }

  void _setError(String message) {
    if (_disposed) return;
    _state.value = _state.value.copyWith(errorMessage: message);
  }

  void _syncTimerTick() {
    if (_disposed) return;
    final hasTimer = _state.value.purifier.timerRemainingSec > 0;
    if (hasTimer) {
      _tickTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_tickTimerCountdown()) {
          _tickTimer?.cancel();
          _tickTimer = null;
        }
      });
    } else {
      _tickTimer?.cancel();
      _tickTimer = null;
    }
  }

  bool _tickTimerCountdown() {
    if (_disposed) return false;
    final cur = _state.value;
    final p = cur.purifier;
    if (p.timerRemainingSec <= 0) return false;
    final remaining = p.timerRemainingSec - 1;
    final updated = p.copyWith(
      timerRemainingSec: remaining,
      timerTotalSec: remaining <= 0 ? 0 : p.timerTotalSec,
      timerId: remaining <= 0 ? '' : p.timerId,
    );
    _state.value = cur.copyWith(
      purifier: updated,
      channelStates: {1: updated.enabled},
    );
    return remaining > 0;
  }

  Future<void> _fetchStatusNow() async {
    if (_disposed || _pollInFlight) return;
    final token = _tokenProvider();
    if (token == null || !token.isValid) {
      _state.value = _state.value.copyWith(
        connectionState: ConnectionState.offline,
        errorMessage: 'Compte VeSync non connecté',
      );
      return;
    }
    _pollInFlight = true;
    try {
      final snapshot = await _client.fetchPurifierStatus(token, config);
      if (_disposed) return;
      final (nextReconciler, merged) = VeSyncStateReconciler.reconcileCloud(
        _reconciler,
        _state.value.purifier,
        snapshot.state,
        DateTime.now().millisecondsSinceEpoch,
      );
      _reconciler = nextReconciler;
      _state.value = _state.value.copyWith(
        connectionState: ConnectionState.cloud,
        latencyMs: snapshot.latencyMs,
        errorMessage: null,
        channelStates: {1: merged.enabled},
        purifier: merged,
      );
      _syncTimerTick();
    } catch (err) {
      if (_disposed) return;
      _state.value = _state.value.copyWith(
        connectionState: ConnectionState.offline,
        errorMessage: '$err',
      );
    } finally {
      _pollInFlight = false;
    }
  }
}
