import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import '../protocol/hybrid_device_controller.dart';
import '../protocol/tuya_lan_discovery.dart';

class LanIpResolver {
  LanIpResolver({
    required this.acquireMulticastLock,
    required this.allDevices,
    required this.findDevice,
    required this.onDeviceResolved,
  });

  static const int _udpDiscoveryTimeoutMs = 2500;
  static const int _healCooldownMs = 15000;
  static const int _minLocalKeyLen = 16;

  final Future<void Function()> Function() acquireMulticastLock;
  final List<DeviceConfig> Function() allDevices;
  final DeviceConfig? Function(String id) findDevice;
  final void Function(DeviceConfig updated) onDeviceResolved;

  final ValueNotifier<List<DiscoveredTuyaDevice>> discoveredDevices =
      ValueNotifier(const []);
  final ValueNotifier<bool> isScanning = ValueNotifier(false);

  final Map<String, int> _lastHealAttemptMs = {};
  Future<List<String>>? _inFlightPort6668Scan;
  StreamSubscription<DiscoveredTuyaDevice>? _scanSub;

  void startScan() {
    if (_scanSub != null) return;
    discoveredDevices.value = const [];
    isScanning.value = true;
    _scanSub = TuyaLanDiscovery.discover(
      acquireMulticastLock: acquireMulticastLock,
    ).listen((found) {
      final list = discoveredDevices.value
          .where((d) => d.gwId != found.gwId)
          .toList()
        ..add(found);
      discoveredDevices.value = list;
    }, onError: (_) {});
  }

  void stopScan() {
    unawaited(_scanSub?.cancel());
    _scanSub = null;
    isScanning.value = false;
  }

  Future<void> resolveMissingIps() async {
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
    ).listen((found) {
      final configId = missingIdByGwId.remove(found.gwId);
      if (configId != null && remainingIds.remove(configId)) {
        final current = findDevice(configId);
        if (current != null) {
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
    });

    await Future.any([
      completer.future,
      Future<void>.delayed(const Duration(milliseconds: _udpDiscoveryTimeoutMs)),
    ]);
    await sub.cancel();

    // 2. Fallback: cryptographic TCP 6668 verification across LAN Tuya hosts
    if (remainingIds.isNotEmpty) {
      final openHosts = await _sharedLanPort6668Scan();
      for (final configId in remainingIds.toList()) {
        final current = findDevice(configId);
        if (current == null) continue;
        final match = await _findMatchingHost(current, openHosts);
        if (match != null) {
          onDeviceResolved(
            current.copyWith(ip: match.$1, protocolVersion: match.$2),
          );
        }
      }
    }
  }

  Future<void> healAll() async {
    _lastHealAttemptMs.clear();
    final devices = allDevices()
        .where((d) => d.localKey.length >= _minLocalKeyLen)
        .toList();
    if (devices.isEmpty) return;
    final openHosts = await _sharedLanPort6668Scan();
    if (openHosts.isEmpty) return;
    await Future.wait(
      devices.map((dev) async {
        final current = findDevice(dev.id);
        if (current == null) return;
        final match = await _findMatchingHost(current, openHosts);
        if (match != null &&
            (match.$1 != current.ip || match.$2 != current.protocolVersion)) {
          onDeviceResolved(
            current.copyWith(ip: match.$1, protocolVersion: match.$2),
          );
        }
      }),
    );
  }

  Future<void> healDevice(String deviceId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final prev = _lastHealAttemptMs[deviceId] ?? 0;
    if (now - prev < _healCooldownMs) return;
    _lastHealAttemptMs[deviceId] = now;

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
