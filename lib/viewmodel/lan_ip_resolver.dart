import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import '../protocol/hybrid_device_controller.dart';
import '../protocol/tuya_lan_discovery.dart';
import '../util/diagnostic_log.dart';

class LanIpResolver {
  LanIpResolver({
    required this.acquireMulticastLock,
    required this.allDevices,
    required this.findDevice,
    required this.onDeviceResolved,
  });

  static const int _udpDiscoveryTimeoutMs = 2500;
  static const int _healCooldownMs = 15000;
  static const int _healBackoffMidMs = 60000;
  static const int _healBackoffMaxMs = 600000;
  static const int _minLocalKeyLen = 16;

  final Future<void Function()> Function() acquireMulticastLock;
  final List<DeviceConfig> Function() allDevices;
  final DeviceConfig? Function(String id) findDevice;
  final void Function(DeviceConfig updated) onDeviceResolved;

  final ValueNotifier<List<DiscoveredTuyaDevice>> discoveredDevices =
      ValueNotifier(const []);
  final ValueNotifier<bool> isScanning = ValueNotifier(false);

  final Map<String, int> _lastHealAttemptMs = {};
  final Map<String, int> _healAttemptCount = {};
  Future<List<String>>? _inFlightPort6668Scan;
  StreamSubscription<DiscoveredTuyaDevice>? _scanSub;
  bool _disposed = false;

  void startScan() {
    if (_disposed || _scanSub != null) return;
    discoveredDevices.value = const [];
    isScanning.value = true;
    _scanSub = TuyaLanDiscovery.discover(
      acquireMulticastLock: acquireMulticastLock,
    ).listen((found) {
      if (_disposed) return;
      final list = discoveredDevices.value
          .where((d) => d.gwId != found.gwId)
          .toList()
        ..add(found);
      discoveredDevices.value = list;
    }, onError: (Object err, StackTrace stack) {
      DiagnosticLog.recordError('WARN', 'lan_discovery', err, stack);
    });
  }

  void stopScan() {
    unawaited(_scanSub?.cancel());
    _scanSub = null;
    if (!_disposed) isScanning.value = false;
  }

  void pruneDevice(String deviceId) {
    _lastHealAttemptMs.remove(deviceId);
    _healAttemptCount.remove(deviceId);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_scanSub?.cancel());
    _scanSub = null;
    discoveredDevices.dispose();
    isScanning.dispose();
  }

  Future<void> resolveMissingIps() async {
    if (_disposed) return;
    final missing = allDevices()
        .where((d) => !HybridDeviceController.isPrivateLanIp(d.ip))
        .toList();
    if (missing.isEmpty) return;
    final missingIdByGwId = <String, String>{
      for (final d in missing)
        (d.deviceId.isNotEmpty ? d.deviceId : d.id): d.id,
    };
    final remainingIds = missing.map((d) => d.id).toSet();

    // 1. Passive UDP 6666/6667 discovery burst
    final completer = Completer<void>();
    final sub = TuyaLanDiscovery.discover(
      acquireMulticastLock: acquireMulticastLock,
    ).listen(
      (found) {
        final configId = missingIdByGwId.remove(found.gwId);
        if (configId != null && remainingIds.remove(configId)) {
          final current = findDevice(configId);
          if (current != null && !_disposed) {
            onDeviceResolved(
              current.copyWith(
                ip: found.ip,
                protocolVersion: TuyaProtocolVersion.fromCode(found.version),
              ),
            );
          }
          if (remainingIds.isEmpty && !completer.isCompleted) {
            completer.complete();
          }
        }
      },
      onError: (Object err, StackTrace stack) {
        DiagnosticLog.recordError('WARN', 'lan_discovery', err, stack);
        if (!completer.isCompleted) completer.complete();
      },
    );

    await Future.any([
      completer.future,
      Future<void>.delayed(const Duration(milliseconds: _udpDiscoveryTimeoutMs)),
    ]);
    await sub.cancel();

    // 2. Fallback: cryptographic TCP 6668 verification across LAN Tuya hosts
    if (!_disposed && remainingIds.isNotEmpty) {
      final openHosts = await _sharedLanPort6668Scan();
      if (_disposed || openHosts.isEmpty) return;
      final unmatched = <DeviceConfig>[];
      for (final configId in remainingIds) {
        final current = findDevice(configId);
        if (current != null && current.localKey.length >= _minLocalKeyLen) {
          unmatched.add(current);
        }
      }
      await _matchHostsToDevices(openHosts, unmatched);
    }
  }

  Future<void> healAll() async {
    if (_disposed) return;
    _lastHealAttemptMs.clear();
    _healAttemptCount.clear();
    final devices = allDevices()
        .where((d) => d.localKey.length >= _minLocalKeyLen)
        .toList();
    if (devices.isEmpty) return;
    final openHosts = await _sharedLanPort6668Scan();
    if (_disposed || openHosts.isEmpty) return;
    await _matchHostsToDevices(openHosts, devices);
  }

  Future<void> _matchHostsToDevices(
    List<String> openHosts,
    List<DeviceConfig> candidates,
  ) async {
    if (openHosts.isEmpty || candidates.isEmpty) return;
    final remaining = <String, DeviceConfig>{
      for (final d in candidates) d.id: d,
    };
    await Future.wait(
      openHosts.map((candidateIp) async {
        for (final entry in remaining.values.toList()) {
          if (_disposed) return;
          if (!remaining.containsKey(entry.id)) continue;
          final version = await TuyaLanDiscovery.verifyDeviceAtIp(
            ip: candidateIp,
            deviceId: entry.deviceId,
            localKey: entry.localKey,
            preferredVersion: entry.protocolVersion,
          );
          if (version != null && remaining.remove(entry.id) != null) {
            final current = findDevice(entry.id);
            if (!_disposed &&
                current != null &&
                (candidateIp != current.ip ||
                    version != current.protocolVersion)) {
              onDeviceResolved(
                current.copyWith(ip: candidateIp, protocolVersion: version),
              );
            }
            break;
          }
        }
      }),
    );
  }

  Future<void> healDevice(String deviceId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final prev = _lastHealAttemptMs[deviceId] ?? 0;
    final attempts = _healAttemptCount[deviceId] ?? 0;
    final cooldown = attempts == 0
        ? _healCooldownMs
        : (attempts == 1 ? _healBackoffMidMs : _healBackoffMaxMs);
    if (now - prev < cooldown) return;
    _lastHealAttemptMs[deviceId] = now;
    _healAttemptCount[deviceId] = attempts + 1;

    final current = findDevice(deviceId);
    if (current == null || current.localKey.length < _minLocalKeyLen) return;
    final openHosts = await _sharedLanPort6668Scan();
    final match = await _findMatchingHost(current, openHosts);
    if (match != null &&
        (match.$1 != current.ip || match.$2 != current.protocolVersion)) {
      onDeviceResolved(
        current.copyWith(ip: match.$1, protocolVersion: match.$2),
      );
    }
  }

  Future<List<String>> _sharedLanPort6668Scan() {
    final existing = _inFlightPort6668Scan;
    if (existing != null) return existing;
    final future = TuyaLanDiscovery.probeLanPort6668().whenComplete(() {
      _inFlightPort6668Scan = null;
    });
    _inFlightPort6668Scan = future;
    return future;
  }

  Future<(String ip, TuyaProtocolVersion version)?> _findMatchingHost(
    DeviceConfig device,
    List<String> openHosts,
  ) async {
    if (device.localKey.length < _minLocalKeyLen) return null;
    for (final candidateIp in openHosts) {
      final version = await TuyaLanDiscovery.verifyDeviceAtIp(
        ip: candidateIp,
        deviceId: device.deviceId,
        localKey: device.localKey,
        preferredVersion: device.protocolVersion,
      );
      if (version != null) return (candidateIp, version);
    }
    return null;
  }
}
