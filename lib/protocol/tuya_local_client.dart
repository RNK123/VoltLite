import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'device_state_reducer.dart';
import 'tuya_json_codec.dart';
import 'tuya_packet.dart';
import 'tuya_transport.dart';

abstract class DeviceController {
  static const int defaultPreWarmMs = 5000;
  static const int maxPreWarmMs = 12000;

  ValueListenable<DeviceRuntimeState> get state;

  Future<void> connect();
  Future<void> disconnect();
  Future<void> setDps(Map<int, Object?> dps);
  Future<void> refresh();
  void onForegroundResumed() {}
  void preWarm([int durationMs = defaultPreWarmMs]) {}
  void releaseWarmSocket() {}
  void dispose() {}
}

class _WrongDeviceException implements Exception {
  _WrongDeviceException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _ActiveSession {
  _ActiveSession(this.socket, this.reader, this.keys);
  final Socket socket;
  final SocketFrameReader reader;
  final TuyaKeyMaterial keys;
  Future<void> _writeTail = Future<void>.value();

  Future<void> runSerializedWrite(Future<void> Function() action) {
    final next = _writeTail.catchError((_) {}).then((_) => action());
    _writeTail = next;
    return next;
  }
}

class TuyaLocalClient implements DeviceController {
  TuyaLocalClient({
    required this.config,
    this.onWrongIpOrKey,
    bool Function()? isForegroundProvider,
    this.port = TuyaTransport.tuyaTcpPort,
  })  : _isForegroundProvider = isForegroundProvider ?? (() => true),
        _baseKeys = TuyaKeyMaterial.fromLocalKey(config.localKey),
        _state = ValueNotifier(DeviceStateReducer.initialState(config));

  static const int _connectTimeoutMs = 900;
  static const int _readTimeoutMs = 1100;
  static const int _warmReadTimeoutMs = 500;
  static const int _unackedReadTimeoutMs = 150;
  static const int _unackedRetryWindowMs = 500;
  static const int _postCommandWarmMs = 8000;
  static const int _postQueryWarmMs = 6000;
  static const int _foregroundPollMs = 8000;
  static const int _coldWakeIdleThresholdMs = 2000;
  static const int _coldWakeCooldownMs = 1500;
  static const int _maxBurstRetries = 3;
  static const int _failureOfflineThreshold = 3;

  final DeviceConfig config;
  final void Function()? onWrongIpOrKey;
  final bool Function() _isForegroundProvider;
  final int port;
  final TuyaKeyMaterial _baseKeys;
  final ValueNotifier<DeviceRuntimeState> _state;
  final Random _rng = Random();

  @override
  ValueListenable<DeviceRuntimeState> get state => _state;

  bool _running = false;
  bool _loopActive = false;
  bool _hasVerifiedOnce = false;
  bool _refreshRequested = false;
  bool _warmReleaseAborted = false;
  bool _inWarmIdle = false;
  bool _wakeupPending = false;
  bool _disposed = false;
  int _consecutiveFailures = 0;
  int _seqCounter = 1;
  int _warmUntilMs = 0;
  int _lastRadioActivityMs = 0;
  int _lastWakeBurstMs = 0;
  int _lastControlSeq = -1;
  int _lastControlSentMs = 0;

  final Map<int, Object?> _pendingDps = {};
  Map<int, Object?>? _unackedDps;
  final Map<int, int> _pendingSeqSentMs = {};
  _ActiveSession? _activeSession;
  Completer<void>? _wakeup;

  @override
  Future<void> connect() async {
    _running = true;
    _consecutiveFailures = 0;
    _refreshRequested = true;
    _triggerWakeup();
    _ensureLoop();
  }

  @override
  Future<void> disconnect() async {
    _running = false;
    _warmUntilMs = 0;
    _pendingDps.clear();
    _unackedDps = null;
    _closeActiveSession();
    _triggerWakeup();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _running = false;
    _warmUntilMs = 0;
    _pendingDps.clear();
    _unackedDps = null;
    _closeActiveSession();
    _triggerWakeup();
    _state.dispose();
  }

  void _setState(DeviceRuntimeState next) {
    if (!_disposed) {
      _state.value = next;
    }
  }

  @override
  Future<void> setDps(Map<int, Object?> dps) async {
    if (dps.isEmpty || _disposed) return;
    _setState(
      DeviceStateReducer.applyOptimisticDps(
        _state.value,
        config,
        dps,
      ),
    );
    final now = _nowMs();
    _extendWarm(now + _postCommandWarmMs);

    final session = _activeSession;
    if (session != null && _running) {
      try {
        await _sendControlOnSession(session, dps);
        return;
      } catch (_) {
        for (final entry in dps.entries) {
          _pendingDps.putIfAbsent(entry.key, () => entry.value);
        }
        _triggerWakeup();
        if (_running) _ensureLoop();
        return;
      }
    }
    _pendingDps.addAll(dps);
    _triggerWakeup();
    if (_running) _ensureLoop();
  }

  @override
  Future<void> refresh() async {
    _refreshRequested = true;
    _triggerWakeup();
    if (_running) _ensureLoop();
  }

  @override
  void onForegroundResumed() {
    _refreshRequested = true;
    _triggerWakeup();
    if (_running) _ensureLoop();
  }

  @override
  void preWarm([int durationMs = DeviceController.defaultPreWarmMs]) {
    final clamped = durationMs.clamp(0, DeviceController.maxPreWarmMs);
    if (clamped <= 0 || !_isForegroundProvider()) return;
    final now = _nowMs();
    _extendWarm(now + clamped);
    if (_activeSession != null) return;

    if (now - _lastRadioActivityMs >= _coldWakeIdleThresholdMs &&
        now - _lastWakeBurstMs >= _coldWakeCooldownMs) {
      _lastWakeBurstMs = now;
      unawaited(
        TuyaTransport.sendOneShotUdpWakeBurst(
          config.ip,
          port,
          shouldContinue: () =>
              _running &&
              _isForegroundProvider() &&
              _warmUntilMs > _nowMs() &&
              _activeSession == null,
        ),
      );
    }
    _triggerWakeup();
    if (_running) _ensureLoop();
  }

  @override
  void releaseWarmSocket() {
    _warmUntilMs = 0;
    if (_inWarmIdle && _pendingDps.isEmpty && _unackedDps == null) {
      _warmReleaseAborted = true;
      _closeActiveSession();
    }
  }

  void _ensureLoop() {
    if (_loopActive || !_running) return;
    _loopActive = true;
    unawaited(_runConnectionLoop());
  }

  Future<void> _runConnectionLoop() async {
    try {
      while (_running) {
        final hasWork = _isForegroundProvider() ||
            _pendingDps.isNotEmpty ||
            _refreshRequested;
        if (hasWork) {
          final succeeded = await _executeBurstWithRetries();
          if (succeeded && (_pendingDps.isNotEmpty || _refreshRequested)) {
            continue;
          }
        }
        if (!_running) break;
        await _awaitNextWakeup();
      }
    } finally {
      _closeActiveSession();
      _loopActive = false;
    }
  }

  Future<void> _awaitNextWakeup() async {
    if (_wakeupPending) {
      _wakeupPending = false;
      return;
    }
    _wakeup ??= Completer<void>();
    if (_isForegroundProvider()) {
      try {
        await _wakeup!.future
            .timeout(const Duration(milliseconds: _foregroundPollMs));
      } on TimeoutException {
        // Periodic foreground poll wakeup.
      }
    } else {
      await _wakeup!.future;
    }
    _wakeup = null;
  }

  void _triggerWakeup() {
    final w = _wakeup;
    if (w != null && !w.isCompleted) {
      _wakeupPending = false;
      w.complete();
    } else {
      _wakeupPending = true;
    }
  }

  Future<bool> _executeBurstWithRetries() async {
    Object? lastError;
    for (var attempt = 0; attempt < _maxBurstRetries; attempt++) {
      if (!_running) return false;
      _warmReleaseAborted = false;
      try {
        await _runSingleBurst();
        _consecutiveFailures = 0;
        return true;
      } on _WrongDeviceException catch (e) {
        lastError = e;
        onWrongIpOrKey?.call();
        break;
      } catch (e) {
        if (_warmReleaseAborted && _pendingDps.isEmpty && !_refreshRequested) {
          return true;
        }
        lastError = e;
        if (attempt + 1 < _maxBurstRetries && _running) {
          final jitter = attempt == 0
              ? 20 + _rng.nextInt(41)
              : 60 + _rng.nextInt(61);
          await Future<void>.delayed(Duration(milliseconds: jitter));
        }
      }
    }
    _recordBurstFailure(lastError);
    return false;
  }

  Future<void> _runSingleBurst() async {
    final socket = await TuyaTransport.openTuyaSocket(
      config.ip,
      port,
      const Duration(milliseconds: _connectTimeoutMs),
    );
    final reader = SocketFrameReader(socket);
    _lastRadioActivityMs = _nowMs();

    try {
      final sessionKeys = config.protocolVersion == TuyaProtocolVersion.v34
          ? await TuyaTransport.negotiateV34SessionKey(
              socket: socket,
              reader: reader,
              baseKeys: _baseKeys,
              nextSeq: _nextSeq,
              timeout: const Duration(milliseconds: _readTimeoutMs),
            )
          : _baseKeys;

      final session = _ActiveSession(socket, reader, sessionKeys);
      final initialDps = _drainPending();
      final purePreWarm = initialDps.isEmpty &&
          !_refreshRequested &&
          _hasVerifiedOnce &&
          _warmUntilMs > _nowMs();

      if (initialDps.isNotEmpty) {
        _activeSession = session;
        await _sendControlOnSession(session, initialDps);
        _markConnected();
        _extendWarm(_nowMs() + _postCommandWarmMs);
      } else if (purePreWarm) {
        _activeSession = session;
        _markConnected();
      } else {
        _refreshRequested = false;
        await _sendQueryOnSession(session);
        var gotValid = false;
        for (var chunk = 0; chunk < 4; chunk++) {
          final frame = await reader.readNextFrame(
            const Duration(milliseconds: _readTimeoutMs),
          );
          if (frame == null) break;
          _lastRadioActivityMs = _nowMs();
          if (_handleIncomingFrame(frame, sessionKeys, expectJson: true)) {
            gotValid = true;
            break;
          }
        }
        if (!gotValid) {
          throw const SocketException('Réponse Tuya invalide');
        }
        _hasVerifiedOnce = true;
        _activeSession = session;
        _markConnected();
        if (_isForegroundProvider()) {
          _extendWarm(_nowMs() + _postQueryWarmMs);
        }
      }

      // Warm reuse loop.
      while (_running) {
        final queued = _drainPending();
        if (queued.isNotEmpty) {
          await _sendControlOnSession(session, queued);
          _extendWarm(_nowMs() + _postCommandWarmMs);
          continue;
        }
        if (!_isForegroundProvider()) break;
        final remainingMs = _warmUntilMs - _nowMs();
        if (remainingMs <= 0 && _unackedDps == null) break;

        final readWaitMs = _unackedDps != null
            ? _unackedReadTimeoutMs
            : min(remainingMs.clamp(50, _warmReadTimeoutMs), _warmReadTimeoutMs);

        _inWarmIdle = true;
        try {
          final frame = await reader.readNextFrame(
            Duration(milliseconds: readWaitMs),
          );
          _inWarmIdle = false;
          if (frame == null) {
            _rethrowIfUnackedReset();
            break;
          }
          _lastRadioActivityMs = _nowMs();
          _handleIncomingFrame(frame, sessionKeys);
        } on TimeoutException {
          _inWarmIdle = false;
          if (_unackedDps != null &&
              _nowMs() - _lastControlSentMs >= _unackedRetryWindowMs) {
            _unackedDps = null;
          }
        } on _WrongDeviceException {
          _inWarmIdle = false;
          rethrow;
        } catch (_) {
          _inWarmIdle = false;
          _rethrowIfUnackedReset();
          break;
        }
      }
    } finally {
      _inWarmIdle = false;
      if (identical(_activeSession?.socket, socket)) {
        _activeSession = null;
      }
      await reader.dispose();
      socket.destroy();
    }
  }

  void _rethrowIfUnackedReset() {
    final unacked = _unackedDps;
    if (unacked != null &&
        _running &&
        !_warmReleaseAborted &&
        _nowMs() - _lastControlSentMs < _unackedRetryWindowMs) {
      _unackedDps = null;
      for (final e in unacked.entries) {
        _pendingDps.putIfAbsent(e.key, () => e.value);
      }
      throw const SocketException('Socket réinitialisée avant ACK');
    }
  }

  Future<void> _sendQueryOnSession(_ActiveSession session) {
    return session.runSerializedWrite(() async {
      final seq = _nextSeq();
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final Uint8List frame;
      switch (config.protocolVersion) {
        case TuyaProtocolVersion.v31:
          frame = TuyaPacket.encodeV31(
            seq,
            TuyaPacket.cmdDpQuery,
            utf8.encode(TuyaJsonCodec.buildV31QueryJson(config.deviceId)),
            session.keys.keyBytes,
          );
        case TuyaProtocolVersion.v33:
          frame = TuyaPacket.encodeV33(
            seq,
            TuyaPacket.cmdDpQuery,
            utf8.encode(TuyaJsonCodec.buildQueryJson(config.deviceId, nowSec)),
            session.keys.keyBytes,
          );
        case TuyaProtocolVersion.v34:
          frame = TuyaPacket.encodeV34(
            seq,
            TuyaPacket.cmdDpQueryNew,
            utf8.encode(TuyaJsonCodec.buildQueryJson(config.deviceId, nowSec)),
            session.keys.keyBytes,
          );
      }
      _trackSeq(seq);
      session.socket.add(frame);
      await session.socket.flush();
      _lastRadioActivityMs = _nowMs();
    });
  }

  Future<void> _sendControlOnSession(
    _ActiveSession session,
    Map<int, Object?> dps,
  ) {
    return session.runSerializedWrite(() async {
      if (!_running || !identical(_activeSession, session)) {
        throw const SocketException('Session Tuya fermée');
      }
      final seq = _nextSeq();
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final isV34 = config.protocolVersion == TuyaProtocolVersion.v34;
      final payload = utf8.encode(
        TuyaJsonCodec.buildControlJsonIntKeys(
          config.deviceId,
          dps,
          nowSec,
          isV34: isV34,
        ),
      );
      final Uint8List frame;
      switch (config.protocolVersion) {
        case TuyaProtocolVersion.v31:
          frame = TuyaPacket.encodeV31(
            seq,
            TuyaPacket.cmdControl,
            payload,
            session.keys.keyBytes,
          );
        case TuyaProtocolVersion.v33:
          frame = TuyaPacket.encodeV33(
            seq,
            TuyaPacket.cmdControl,
            payload,
            session.keys.keyBytes,
          );
        case TuyaProtocolVersion.v34:
          frame = TuyaPacket.encodeV34(
            seq,
            TuyaPacket.cmdControlNew,
            payload,
            session.keys.keyBytes,
          );
      }
      final prevUnacked = _unackedDps;
      final prevControlSeq = _lastControlSeq;
      final prevControlSentMs = _lastControlSentMs;
      _lastControlSeq = seq;
      _lastControlSentMs = _nowMs();
      _unackedDps = {...?_unackedDps, ...dps};
      _trackSeq(seq);
      try {
        session.socket.add(frame);
        await session.socket.flush();
        _lastRadioActivityMs = _nowMs();
      } catch (e) {
        _unackedDps = prevUnacked;
        _lastControlSeq = prevControlSeq;
        _lastControlSentMs = prevControlSentMs;
        _pendingSeqSentMs.remove(seq);
        for (final entry in dps.entries) {
          _pendingDps.putIfAbsent(entry.key, () => entry.value);
        }
        rethrow;
      }
    });
  }

  bool _handleIncomingFrame(
    Uint8List frame,
    TuyaKeyMaterial keys, {
    bool expectJson = false,
  }) {
    final decoded = TuyaPacket.decode(
      frame,
      keys.keyBytes,
      config.protocolVersion,
    );
    if (decoded.decryptionFailed) {
      return false;
    }

    final sentMs = _pendingSeqSentMs.remove(decoded.seqNo);
    final rttMs =
        sentMs != null ? (_nowMs() - sentMs).clamp(1, 999) : null;

    final jsonText = decoded.jsonText;
    final parsed =
        jsonText != null ? TuyaJsonCodec.parseResponse(jsonText) : null;

    if (parsed != null &&
        parsed.devId != null &&
        parsed.devId!.isNotEmpty &&
        config.deviceId.isNotEmpty &&
        parsed.devId != config.deviceId) {
      throw _WrongDeviceException(
        'Appareil inattendu à ${config.ip} (reçu ${parsed.devId})',
      );
    }

    if (decoded.returnCode == 0) {
      if (decoded.seqNo == _lastControlSeq ||
          decoded.cmd == TuyaPacket.cmdControl ||
          decoded.cmd == TuyaPacket.cmdControlNew) {
        _unackedDps = null;
      } else if (decoded.cmd == TuyaPacket.cmdStatus &&
          parsed != null &&
          _unackedDps != null) {
        final remaining = Map<int, Object?>.of(_unackedDps!);
        for (final key in parsed.dps.keys) {
          remaining.remove(key);
        }
        _unackedDps = remaining.isEmpty ? null : remaining;
      }
    }

    if (parsed == null) {
      if (expectJson) return false;
      return decoded.returnCode == 0 && decoded.rawPayload.isEmpty;
    }

    if (parsed.dps.isNotEmpty || rttMs != null) {
      _setState(
        DeviceStateReducer.applyLocalDps(
          _state.value,
          config,
          parsed.dps,
          rttMs,
        ),
      );
    }
    return true;
  }

  void _markConnected() {
    if (_disposed) return;
    final cur = _state.value;
    if (cur.connectionState != ConnectionState.connected ||
        cur.errorMessage != null) {
      _setState(
        cur.copyWith(
          connectionState: ConnectionState.connected,
          errorMessage: null,
        ),
      );
    }
  }

  void _recordBurstFailure(Object? err) {
    _unackedDps = null;
    _consecutiveFailures++;
    if (err is _WrongDeviceException ||
        _consecutiveFailures >= _failureOfflineThreshold) {
      _pendingDps.clear();
      if (_consecutiveFailures == _failureOfflineThreshold) {
        onWrongIpOrKey?.call();
      }
      if (!_disposed) {
        _setState(
          _state.value.copyWith(
            connectionState: ConnectionState.offline,
            errorMessage: err?.toString() ?? 'Hors ligne',
          ),
        );
      }
    }
  }

  Map<int, Object?> _drainPending() {
    if (_pendingDps.isEmpty) return const {};
    final snap = Map<int, Object?>.of(_pendingDps);
    _pendingDps.clear();
    return snap;
  }

  void _trackSeq(int seq) {
    if (_pendingSeqSentMs.length >= 32) _pendingSeqSentMs.clear();
    _pendingSeqSentMs[seq] = _nowMs();
  }

  void _extendWarm(int deadlineMs) {
    if (deadlineMs > _warmUntilMs) _warmUntilMs = deadlineMs;
  }

  void _closeActiveSession() {
    final s = _activeSession;
    _activeSession = null;
    if (s != null) {
      unawaited(s.reader.dispose());
      s.socket.destroy();
    }
  }

  int _nextSeq() => _seqCounter++;
  int _nowMs() => DateTime.now().millisecondsSinceEpoch;
}
