import 'package:flutter/foundation.dart';

import '../model/device_models.dart';

@immutable
class VeSyncFieldOverride<T> {
  const VeSyncFieldOverride({
    required this.expected,
    required this.baseline,
    required this.setAtMs,
    required this.expiresAtMs,
  });

  final T expected;
  final T baseline;
  final int setAtMs;
  final int expiresAtMs;
}

@immutable
class VeSyncTimerOverride {
  const VeSyncTimerOverride({
    required this.expectRunning,
    required this.setAtMs,
    required this.expiresAtMs,
  });

  final bool expectRunning;
  final int setAtMs;
  final int expiresAtMs;
}

@immutable
class VeSyncReconcilerState {
  const VeSyncReconcilerState({
    this.lastCloud,
    this.enabled,
    this.mode,
    this.fanLevel,
    this.display,
    this.childLock,
    this.autoPreference,
    this.filterLife,
    this.timer,
  });

  final AirPurifierState? lastCloud;
  final VeSyncFieldOverride<bool>? enabled;
  final VeSyncFieldOverride<String>? mode;
  final VeSyncFieldOverride<int>? fanLevel;
  final VeSyncFieldOverride<bool>? display;
  final VeSyncFieldOverride<bool>? childLock;
  final VeSyncFieldOverride<String>? autoPreference;
  final VeSyncFieldOverride<int>? filterLife;
  final VeSyncTimerOverride? timer;

  static const _unset = Object();

  VeSyncReconcilerState copyWith({
    Object? lastCloud = _unset,
    Object? enabled = _unset,
    Object? mode = _unset,
    Object? fanLevel = _unset,
    Object? display = _unset,
    Object? childLock = _unset,
    Object? autoPreference = _unset,
    Object? filterLife = _unset,
    Object? timer = _unset,
  }) =>
      VeSyncReconcilerState(
        lastCloud: identical(lastCloud, _unset)
            ? this.lastCloud
            : lastCloud as AirPurifierState?,
        enabled: identical(enabled, _unset)
            ? this.enabled
            : enabled as VeSyncFieldOverride<bool>?,
        mode: identical(mode, _unset)
            ? this.mode
            : mode as VeSyncFieldOverride<String>?,
        fanLevel: identical(fanLevel, _unset)
            ? this.fanLevel
            : fanLevel as VeSyncFieldOverride<int>?,
        display: identical(display, _unset)
            ? this.display
            : display as VeSyncFieldOverride<bool>?,
        childLock: identical(childLock, _unset)
            ? this.childLock
            : childLock as VeSyncFieldOverride<bool>?,
        autoPreference: identical(autoPreference, _unset)
            ? this.autoPreference
            : autoPreference as VeSyncFieldOverride<String>?,
        filterLife: identical(filterLife, _unset)
            ? this.filterLife
            : filterLife as VeSyncFieldOverride<int>?,
        timer: identical(timer, _unset)
            ? this.timer
            : timer as VeSyncTimerOverride?,
      );
}

/// Reconciles optimistic purifier commands with eventually-consistent VeSync
/// cloud status polls so stale snapshots do not snap back recent user actions.
class VeSyncStateReconciler {
  VeSyncStateReconciler._();

  static const int overrideTtlMs = 240000;
  static const int strictHoldMs = 20000;

  static VeSyncFieldOverride<T> _override<T>(
    VeSyncReconcilerState state,
    AirPurifierState prev,
    T value,
    int nowMs,
    T Function(AirPurifierState) getter,
  ) =>
      VeSyncFieldOverride<T>(
        expected: value,
        baseline: state.lastCloud != null ? getter(state.lastCloud!) : getter(prev),
        setAtMs: nowMs,
        expiresAtMs: nowMs + overrideTtlMs,
      );

  static VeSyncReconcilerState recordPower(
    VeSyncReconcilerState state,
    bool enabled,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        enabled: _override(state, prev, enabled, nowMs, (s) => s.enabled),
      );

  static VeSyncReconcilerState recordMode(
    VeSyncReconcilerState state,
    String mode,
    int fanLevel,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        enabled: _override(state, prev, true, nowMs, (s) => s.enabled),
        mode: _override(state, prev, mode, nowMs, (s) => s.mode),
        fanLevel: mode == 'manual'
            ? _override(state, prev, fanLevel, nowMs, (s) => s.fanLevel)
            : state.fanLevel,
      );

  static VeSyncReconcilerState recordFanLevel(
    VeSyncReconcilerState state,
    int level,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        enabled: _override(state, prev, true, nowMs, (s) => s.enabled),
        mode: _override(state, prev, 'manual', nowMs, (s) => s.mode),
        fanLevel: _override(state, prev, level, nowMs, (s) => s.fanLevel),
      );

  static VeSyncReconcilerState recordDisplay(
    VeSyncReconcilerState state,
    bool on,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        display: _override(state, prev, on, nowMs, (s) => s.display),
      );

  static VeSyncReconcilerState recordChildLock(
    VeSyncReconcilerState state,
    bool locked,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        childLock: _override(state, prev, locked, nowMs, (s) => s.childLock),
      );

  static VeSyncReconcilerState recordAutoPreference(
    VeSyncReconcilerState state,
    String pref,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        autoPreference: _override(
          state,
          prev,
          pref,
          nowMs,
          (s) => s.autoPreferenceType,
        ),
      );

  static VeSyncReconcilerState recordTimerSet(
    VeSyncReconcilerState state,
    int nowMs,
  ) =>
      state.copyWith(
        timer: VeSyncTimerOverride(
          expectRunning: true,
          setAtMs: nowMs,
          expiresAtMs: nowMs + overrideTtlMs,
        ),
      );

  static VeSyncReconcilerState recordTimerClear(
    VeSyncReconcilerState state,
    int nowMs,
  ) =>
      state.copyWith(
        timer: VeSyncTimerOverride(
          expectRunning: false,
          setAtMs: nowMs,
          expiresAtMs: nowMs + overrideTtlMs,
        ),
      );

  static VeSyncReconcilerState recordFilterReset(
    VeSyncReconcilerState state,
    AirPurifierState prev,
    int nowMs,
  ) =>
      state.copyWith(
        filterLife: _override(state, prev, 100, nowMs, (s) => s.filterLife),
      );

  static (VeSyncReconcilerState, AirPurifierState) reconcileCloud(
    VeSyncReconcilerState state,
    AirPurifierState current,
    AirPurifierState cloud,
    int nowMs,
  ) {
    (VeSyncFieldOverride<T>?, T) resolve<T>(
      VeSyncFieldOverride<T>? ov,
      T value,
    ) {
      if (ov == null || nowMs >= ov.expiresAtMs || value == ov.expected) {
        return (null, value);
      }
      if (nowMs < ov.setAtMs + strictHoldMs || value == ov.baseline) {
        return (ov, ov.expected);
      }
      return (null, value);
    }

    final (enabledOv, enabled) = resolve(state.enabled, cloud.enabled);
    final (modeOv, mode) = resolve(state.mode, cloud.mode);
    final (levelOv, level) = resolve(state.fanLevel, cloud.fanLevel);
    final (displayOv, display) = resolve(state.display, cloud.display);
    final (lockOv, lock) = resolve(state.childLock, cloud.childLock);
    final (prefOv, pref) =
        resolve(state.autoPreference, cloud.autoPreferenceType);
    final (filterOv, filter) = resolve(state.filterLife, cloud.filterLife);

    var timerOv = state.timer;
    var remaining = cloud.timerRemainingSec;
    var total = cloud.timerTotalSec;
    var timerId = cloud.timerId;
    if (timerOv != null) {
      if (nowMs >= timerOv.expiresAtMs) {
        timerOv = null;
      } else if (timerOv.expectRunning) {
        if (cloud.timerRemainingSec > 0) {
          timerOv = null;
        } else if (current.timerRemainingSec > 0) {
          remaining = current.timerRemainingSec;
          total = current.timerTotalSec;
          timerId = current.timerId;
        } else {
          timerOv = null;
        }
      } else if (cloud.timerRemainingSec <= 0) {
        timerOv = null;
      } else {
        remaining = 0;
        total = 0;
        timerId = '';
      }
    }

    final merged = cloud.copyWith(
      enabled: enabled,
      mode: mode,
      fanLevel: level,
      display: display,
      childLock: lock,
      autoPreferenceType: pref,
      filterLife: filter,
      timerRemainingSec: remaining,
      timerTotalSec: total,
      timerId: timerId,
    );
    final nextState = state.copyWith(
      lastCloud: cloud,
      enabled: enabledOv,
      mode: modeOv,
      fanLevel: levelOv,
      display: displayOv,
      childLock: lockOv,
      autoPreference: prefOv,
      filterLife: filterOv,
      timer: timerOv,
    );
    return (nextState, merged);
  }
}
