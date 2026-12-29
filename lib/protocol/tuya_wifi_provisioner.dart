import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import '../util/diagnostic_log.dart';
import 'smart_life_importer.dart';
import 'tuya_lan_discovery.dart';
import 'tuya_wifi_packets.dart';

enum PairingMode { ap, ez }

enum PairingPhase {
  idle,
  preparingToken,
  waitingForHotspot,
  sendingWifi,
  waitingForActivation,
  success,
  error,
}

enum PairingEvent {
  startToken,
  tokenReadyApWait,
  hotspotDetected,
  tokenReadySend,
  wifiSentOrAcked,
  deviceFound,
  failed,
  reset,
}

@immutable
class PairedDeviceResult {
  const PairedDeviceResult({
    this.smartLifeDevice,
    this.discoveredDevice,
  });

  final SmartLifeImportedDevice? smartLifeDevice;
  final DiscoveredTuyaDevice? discoveredDevice;

  String get deviceId => smartLifeDevice?.id ?? discoveredDevice?.gwId ?? '';

  String get displayName {
    final slName = smartLifeDevice?.name.trim() ?? '';
    if (slName.isNotEmpty) return slName;
    final suffix = deviceId.length >= 4
        ? deviceId.substring(deviceId.length - 4)
        : (deviceId.isNotEmpty ? deviceId : 'Nouveau');
    return 'Appareil Tuya $suffix';
  }

  String get ip {
    final discIp = discoveredDevice?.ip.trim() ?? '';
    if (discIp.isNotEmpty) return discIp;
    return smartLifeDevice?.lanIp ?? '';
  }

  String get localKey => smartLifeDevice?.localKey ?? '';

  String get suggestedRoom {
    final r = smartLifeDevice?.roomName.trim() ?? '';
    return r.isNotEmpty ? r : 'Maison';
  }

  List<ChannelConfig> get channels {
    final ch = smartLifeDevice?.channels;
    if (ch != null && ch.isNotEmpty) return ch;
    return const [
      ChannelConfig(dpId: 1, name: 'Principal', commandCode: 'switch_1'),
    ];
  }

  DeviceType get suggestedType {
    final sl = smartLifeDevice;
    if (sl != null) {
      return SmartLifeImporter.mapCategoryToDeviceType(
        sl.category,
        sl.channels.map((c) => c.dpId).toList(),
      );
    }
    return DeviceType.smartPlug;
  }
}

@immutable
class PairingState {
  const PairingState({
    this.mode = PairingMode.ap,
    this.phase = PairingPhase.idle,
    this.statusMessage = '',
    this.errorMessage,
    this.detectedGatewayIp,
    this.packetsSent = 0,
    this.apAckReceived = false,
    this.result,
  });

  final PairingMode mode;
  final PairingPhase phase;
  final String statusMessage;
  final String? errorMessage;
  final String? detectedGatewayIp;
  final int packetsSent;
  final bool apAckReceived;
  final PairedDeviceResult? result;
}

@immutable
class ApHotspotInfo {
  const ApHotspotInfo({
    required this.gatewayIp,
    required this.localIp,
    required this.subnetBroadcastIp,
  });

  final String gatewayIp;
  final String localIp;
  final String subnetBroadcastIp;
}

class ProvisioningRequest {
  const ProvisioningRequest({
    required this.mode,
    required this.ssid,
    required this.password,
    this.smartLifeToken,
    this.homeId,
    this.manualToken,
    this.existingDeviceIds = const {},
    this.apSendDurationMs = 15000,
    this.ezTimeoutMs = 60000,
    this.activationTimeoutMs = 75000,
    this.apHotspotWaitMs = 90000,
  });

  final int apHotspotWaitMs;

  final PairingMode mode;
  final String ssid;
  final String password;
  final SmartLifeTokenInfo? smartLifeToken;
  final int? homeId;
  final String? manualToken;
  final Set<String> existingDeviceIds;
  final int apSendDurationMs;
  final int ezTimeoutMs;
  final int activationTimeoutMs;
}

class TuyaWifiProvisioner {
  TuyaWifiProvisioner._();

  static const String _tag = 'TuyaWifiProvisioner';
  static const int apUdpPort = 6669;
  static const int apCmdConfig = TuyaWifiPackets.apCmdConfig;
  static const int ezUdpPort = 30011;
  static const int ezMulticastUdpPort = 30012;
  static const String ezBroadcastAddress = '255.255.255.255';

  static const int _apSendIntervalMs = 250;
  static const int _ezInterPacketDelayMs = 4;
  static const int _ezCyclePauseMs = 40;
  static const int _pollIntervalMs = 1500;

  static const String _apPrefix175 = '192.168.175.';
  static const String _apPrefix176 = '192.168.176.';
  static const String _apGateway175 = '192.168.175.1';
  static const String _apGateway176 = '192.168.176.1';

  static const List<String> defaultApTargets = [
    _apGateway175,
    _apGateway176,
    ezBroadcastAddress,
  ];

  static const List<int> ezPreambleLengths = TuyaWifiPackets.ezPreambleLengths;

  static PairingPhase nextPhase(PairingPhase current, PairingEvent event) {
    switch (event) {
      case PairingEvent.reset:
        return PairingPhase.idle;
      case PairingEvent.failed:
        return PairingPhase.error;
      case PairingEvent.deviceFound:
        return PairingPhase.success;
      case PairingEvent.startToken:
        return PairingPhase.preparingToken;
      case PairingEvent.tokenReadyApWait:
        return PairingPhase.waitingForHotspot;
      case PairingEvent.hotspotDetected:
      case PairingEvent.tokenReadySend:
        return PairingPhase.sendingWifi;
      case PairingEvent.wifiSentOrAcked:
        if (current == PairingPhase.sendingWifi ||
            current == PairingPhase.waitingForHotspot ||
            current == PairingPhase.waitingForActivation) {
          return PairingPhase.waitingForActivation;
        }
        return current;
    }
  }

  static String escapeJsonString(String raw) =>
      TuyaWifiPackets.escapeJsonString(raw);

  static String buildApConfigJson(String ssid, String password, String token) =>
      TuyaWifiPackets.buildApConfigJson(ssid, password, token);

  static Uint8List buildApConfigPacket({
    required String ssid,
    required String password,
    required String token,
    int seqNo = 1,
  }) =>
      TuyaWifiPackets.buildApConfigPacket(
        ssid: ssid,
        password: password,
        token: token,
        seqNo: seqNo,
      );

  static bool isApAckPacket(
    Uint8List data, {
    int? length,
    Uint8List? sentPacket,
  }) =>
      TuyaWifiPackets.isApAckPacket(
        data,
        length: length,
        sentPacket: sentPacket,
      );

  static int crc8(Uint8List data) => TuyaWifiPackets.crc8(data);

  static Uint8List buildEzPayloadBytes(
    String ssid,
    String password,
    String token,
  ) =>
      TuyaWifiPackets.buildEzPayloadBytes(ssid, password, token);

  static List<int> buildEzPacketLengths(
    String ssid,
    String password,
    String token,
  ) =>
      TuyaWifiPackets.buildEzPacketLengths(ssid, password, token);

  static ApHotspotInfo? detectDeviceApInfoFromList(List<String> addresses) {
    for (final addr in addresses) {
      if (addr.startsWith(_apPrefix175)) {
        return ApHotspotInfo(
          gatewayIp: _apGateway175,
          localIp: addr,
          subnetBroadcastIp: '192.168.175.255',
        );
      }
      if (addr.startsWith(_apPrefix176)) {
        return ApHotspotInfo(
          gatewayIp: _apGateway176,
          localIp: addr,
          subnetBroadcastIp: '192.168.176.255',
        );
      }
    }
    return null;
  }

  static List<String> buildEzMulticastHeaderAddresses() =>
      TuyaWifiPackets.buildEzMulticastHeaderAddresses();

  static List<String> buildEzMulticastBodyAddresses(
    String ssid,
    String password,
    String token,
  ) =>
      TuyaWifiPackets.buildEzMulticastBodyAddresses(ssid, password, token);

  static String? detectDeviceApGatewayFromList(List<String> addresses) =>
      detectDeviceApInfoFromList(addresses)?.gatewayIp;

  static Future<String?> detectDeviceApGateway() async {
    try {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final addrs = [
        for (final i in ifaces)
          for (final a in i.addresses) a.address,
      ];
      return detectDeviceApGatewayFromList(addrs);
    } catch (_) {
      return null;
    }
  }

  static Future<ApHotspotInfo?> detectDeviceApInfo() async {
    try {
      final ifaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.IPv4,
      );
      final addrs = [
        for (final i in ifaces)
          for (final a in i.addresses) a.address,
      ];
      return detectDeviceApInfoFromList(addrs);
    } catch (_) {
      return null;
    }
  }

  static Future<String?> detectCurrentSsidHint() async {
    if (!Platform.isLinux) return null;
    try {
      final res = await Process.run(
        'nmcli',
        ['-t', '-f', 'active,ssid', 'dev', 'wifi'],
      ).timeout(const Duration(milliseconds: 1500));
      if (res.exitCode == 0) {
        for (final line in const LineSplitter().convert(res.stdout as String)) {
          if (line.startsWith('yes:')) {
            final ssid = line.substring(4).trim();
            if (ssid.isNotEmpty &&
                !ssid.startsWith('SmartLife-') &&
                !ssid.startsWith('SL-')) {
              return ssid;
            }
          }
        }
      }
    } catch (_) {}
    try {
      final res = await Process.run('iwgetid', ['-r'])
          .timeout(const Duration(milliseconds: 1500));
      if (res.exitCode == 0) {
        final ssid = (res.stdout as String).trim();
        if (ssid.isNotEmpty &&
            !ssid.startsWith('SmartLife-') &&
            !ssid.startsWith('SL-')) {
          return ssid;
        }
      }
    } catch (_) {}
    return null;
  }

  static Stream<PairingState> provision(
    ProvisioningRequest request, {
    Future<void Function()> Function()? acquireMulticastLock,
    void Function(SmartLifeTokenInfo updated)? onTokenUpdated,
    Future<void>? skipHotspotWait,
  }) async* {
    final ssid = request.ssid.trim();
    if (ssid.isEmpty) {
      yield PairingState(
        mode: request.mode,
        phase: PairingPhase.error,
        errorMessage: 'Veuillez saisir le nom du réseau Wi-Fi 2,4 GHz (SSID).',
      );
      return;
    }

    var phase = nextPhase(PairingPhase.idle, PairingEvent.startToken);
    yield PairingState(
      mode: request.mode,
      phase: phase,
      statusMessage: 'Préparation du jeton d\'appairage…',
    );

    String compositeToken;
    String rawTokenForPolling;
    int resolvedHomeId;

    var activeSlToken = request.smartLifeToken;

    final manual = request.manualToken?.trim() ?? '';
    if (manual.isNotEmpty) {
      compositeToken = manual;
      rawTokenForPolling = manual;
      resolvedHomeId = request.homeId ?? 0;
    } else {
      if (activeSlToken == null) {
        yield PairingState(
          mode: request.mode,
          phase: nextPhase(phase, PairingEvent.failed),
          errorMessage:
              'Connectez votre compte Smart Life (QR) ou saisissez un jeton manuel.',
        );
        return;
      }
      try {
        activeSlToken = await SmartLifeImporter.refreshTokenIfNeeded(
          activeSlToken,
          (u) => onTokenUpdated?.call(u),
        );
        resolvedHomeId = request.homeId ??
            (await SmartLifeImporter.fetchHomes(activeSlToken)).firstOrNull?.homeId ??
            (throw StateError('Aucun foyer Smart Life trouvé sur ce compte.'));
        final pairingToken = await SmartLifeImporter.createPairingToken(
          activeSlToken,
          resolvedHomeId,
        );
        compositeToken = pairingToken.compositeToken;
        rawTokenForPolling = pairingToken.token;
      } catch (e, st) {
        DiagnosticLog.recordError('WARN', _tag, e, st);
        yield PairingState(
          mode: request.mode,
          phase: nextPhase(phase, PairingEvent.failed),
          errorMessage: '$e',
        );
        return;
      }
    }

    DiscoveredTuyaDevice? discoveredLan;
    final discoverySub = TuyaLanDiscovery.discover(
      acquireMulticastLock: acquireMulticastLock,
    ).listen((found) {
      if (found.gwId.isNotEmpty &&
          !request.existingDeviceIds.contains(found.gwId)) {
        discoveredLan ??= found;
      }
    });

    try {
      phase = nextPhase(phase, PairingEvent.tokenReadySend);
      var packetsSent = 0;
      var apAckReceived = false;
      final detectedGw =
          request.mode == PairingMode.ap ? await detectDeviceApGateway() : null;

      yield PairingState(
        mode: request.mode,
        phase: phase,
        statusMessage: request.mode == PairingMode.ap
            ? 'Envoi de la configuration Wi-Fi vers l\'appareil (UDP 6669)…'
            : 'Diffusion SmartConfig EZ en cours (UDP 30011)…',
        detectedGatewayIp: detectedGw,
      );

      if (request.mode == PairingMode.ap) {
        RawDatagramSocket? sock;
        try {
          try {
            sock = await RawDatagramSocket.bind(
              InternetAddress.anyIPv4,
              apUdpPort,
              reuseAddress: true,
            );
          } catch (_) {
            sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
          }
          sock.broadcastEnabled = true;
          final sockSub = sock.listen(
            (event) {
              if (event != RawSocketEvent.read) return;
              Datagram? dg;
              while ((dg = sock?.receive()) != null) {
                if (isApAckPacket(dg!.data)) {
                  apAckReceived = true;
                }
              }
            },
            onError: (_) {},
          );
          final apPayload = utf8.encode(
            buildApConfigJson(ssid, request.password, compositeToken),
          );
          var currentGw = detectedGw;
          List<InternetAddress> resolveTargets(String? gw) {
            final strs = [
              if (gw != null) gw,
              ...defaultApTargets.where((t) => t != gw),
            ];
            return [
              for (final t in strs)
                if (InternetAddress.tryParse(t) case final addr?) addr,
            ];
          }

          var targetAddrs = resolveTargets(currentGw);
          final endTime = DateTime.now()
              .add(Duration(milliseconds: request.apSendDurationMs));
          var seqNo = 1;
          while (DateTime.now().isBefore(endTime) &&
              !apAckReceived &&
              discoveredLan == null) {
            if (currentGw == null && seqNo % 4 == 0) {
              currentGw = await detectDeviceApGateway();
              if (currentGw != null) {
                targetAddrs = resolveTargets(currentGw);
              }
            }
            final pkt = TuyaWifiPackets.buildApConfigPacketFromPayload(
              apPayload,
              seqNo++,
            );
            for (final addr in targetAddrs) {
              try {
                sock.send(pkt, addr, apUdpPort);
                packetsSent++;
              } catch (_) {}
            }
            yield PairingState(
              mode: PairingMode.ap,
              phase: PairingPhase.sendingWifi,
              statusMessage: apAckReceived
                  ? 'Configuration reçue par l\'appareil ! Reconnectez-vous à votre Wi-Fi…'
                  : 'Envoi de la configuration Wi-Fi ($packetsSent paquets)…',
              detectedGatewayIp: currentGw ?? detectedGw,
              packetsSent: packetsSent,
              apAckReceived: apAckReceived,
            );
            await Future<void>.delayed(
              const Duration(milliseconds: _apSendIntervalMs),
            );
          }
          await sockSub.cancel();
        } finally {
          sock?.close();
        }
      } else {
        // EZ SmartConfig broadcast
        void Function()? releaseLock;
        RawDatagramSocket? sock;
        try {
          if (acquireMulticastLock != null) {
            releaseLock = await acquireMulticastLock();
          }
          sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
          sock.broadcastEnabled = true;
          final bcast = InternetAddress(ezBroadcastAddress);
          final lengths =
              buildEzPacketLengths(ssid, request.password, compositeToken);
          final maxEzLen = lengths.fold<int>(0, (m, v) => v > m ? v : m);
          final ezBuffer = Uint8List(maxEzLen);
          final endTime = DateTime.now()
              .add(Duration(milliseconds: request.ezTimeoutMs));
          var lastPoll = DateTime.now();

          while (DateTime.now().isBefore(endTime)) {
            for (final len in lengths) {
              try {
                sock.send(
                  Uint8List.sublistView(ezBuffer, 0, len),
                  bcast,
                  ezUdpPort,
                );
                packetsSent++;
              } catch (_) {}
              await Future<void>.delayed(
                const Duration(milliseconds: _ezInterPacketDelayMs),
              );
            }
            yield PairingState(
              mode: PairingMode.ez,
              phase: PairingPhase.sendingWifi,
              statusMessage:
                  'Diffusion SmartConfig EZ ($packetsSent trames envoyées)…',
              packetsSent: packetsSent,
            );
            await Future<void>.delayed(
              const Duration(milliseconds: _ezCyclePauseMs),
            );
            if (DateTime.now().difference(lastPoll).inMilliseconds >=
                _pollIntervalMs) {
              lastPoll = DateTime.now();
              if (activeSlToken != null) {
                try {
                  activeSlToken = await SmartLifeImporter.refreshTokenIfNeeded(
                    activeSlToken,
                    (u) => onTokenUpdated?.call(u),
                  );
                } catch (_) {}
                final activated = await _safePollActivated(
                  tokenInfo: activeSlToken!,
                  token: rawTokenForPolling,
                  existingDeviceIds: request.existingDeviceIds,
                  homeId: resolvedHomeId,
                );
                if (activated.isNotEmpty) {
                  final first = activated.first;
                  yield PairingState(
                    mode: PairingMode.ez,
                    phase: nextPhase(phase, PairingEvent.deviceFound),
                    statusMessage: 'Appareil appairé avec succès !',
                    packetsSent: packetsSent,
                    result: PairedDeviceResult(
                      smartLifeDevice: first,
                      discoveredDevice:
                          discoveredLan?.gwId == first.id ? discoveredLan : null,
                    ),
                  );
                  return;
                }
              } else if (discoveredLan != null) {
                yield PairingState(
                  mode: PairingMode.ez,
                  phase: nextPhase(phase, PairingEvent.deviceFound),
                  statusMessage: 'Nouvel appareil détecté sur le réseau local !',
                  packetsSent: packetsSent,
                  result: PairedDeviceResult(discoveredDevice: discoveredLan),
                );
                return;
              }
            }
          }
        } finally {
          try {
            sock?.close();
          } catch (_) {}
          try {
            releaseLock?.call();
          } catch (_) {}
        }
      }

      // Wait for cloud activation + LAN broadcast
      phase = nextPhase(phase, PairingEvent.wifiSentOrAcked);
      yield PairingState(
        mode: request.mode,
        phase: phase,
        statusMessage: request.mode == PairingMode.ap
            ? 'En attente d\'activation… Reconnectez votre appareil à votre Wi-Fi habituel si nécessaire.'
            : 'En attente de connexion et d\'activation de l\'appareil sur le réseau…',
        detectedGatewayIp: detectedGw,
        packetsSent: packetsSent,
        apAckReceived: apAckReceived,
      );

      final deadline = DateTime.now()
          .add(Duration(milliseconds: request.activationTimeoutMs));
      while (DateTime.now().isBefore(deadline)) {
        if (activeSlToken != null) {
          try {
            activeSlToken = await SmartLifeImporter.refreshTokenIfNeeded(
              activeSlToken,
              (u) => onTokenUpdated?.call(u),
            );
          } catch (_) {}
          final activated = await _safePollActivated(
            tokenInfo: activeSlToken!,
            token: rawTokenForPolling,
            existingDeviceIds: request.existingDeviceIds,
            homeId: resolvedHomeId,
          );
          if (activated.isNotEmpty) {
            final matched = activated.first;
            yield PairingState(
              mode: request.mode,
              phase: nextPhase(phase, PairingEvent.deviceFound),
              statusMessage: 'Appareil détecté et activé !',
              detectedGatewayIp: detectedGw,
              packetsSent: packetsSent,
              apAckReceived: apAckReceived,
              result: PairedDeviceResult(
                smartLifeDevice: matched,
                discoveredDevice:
                    discoveredLan?.gwId == matched.id ? discoveredLan : null,
              ),
            );
            return;
          }
        } else if (discoveredLan != null) {
          yield PairingState(
            mode: request.mode,
            phase: nextPhase(phase, PairingEvent.deviceFound),
            statusMessage: 'Nouvel appareil détecté sur le réseau local !',
            detectedGatewayIp: detectedGw,
            packetsSent: packetsSent,
            apAckReceived: apAckReceived,
            result: PairedDeviceResult(discoveredDevice: discoveredLan),
          );
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: _pollIntervalMs));
      }

      if (discoveredLan != null) {
        yield PairingState(
          mode: request.mode,
          phase: nextPhase(phase, PairingEvent.deviceFound),
          statusMessage: 'Appareil détecté sur le réseau local !',
          detectedGatewayIp: detectedGw,
          packetsSent: packetsSent,
          apAckReceived: apAckReceived,
          result: PairedDeviceResult(discoveredDevice: discoveredLan),
        );
        return;
      }

      yield PairingState(
        mode: request.mode,
        phase: nextPhase(phase, PairingEvent.failed),
        errorMessage:
            'Délai dépassé sans réponse de l\'appareil. Vérifiez le mot de passe Wi-Fi 2,4 GHz et réessayez.',
        detectedGatewayIp: detectedGw,
        packetsSent: packetsSent,
        apAckReceived: apAckReceived,
      );
    } catch (e, st) {
      DiagnosticLog.recordError('WARN', _tag, e, st);
      yield PairingState(
        mode: request.mode,
        phase: nextPhase(phase, PairingEvent.failed),
        errorMessage: '$e',
      );
    } finally {
      await discoverySub.cancel();
    }
  }

  static Future<List<SmartLifeImportedDevice>> _safePollActivated({
    required SmartLifeTokenInfo tokenInfo,
    required String token,
    required Set<String> existingDeviceIds,
    required int homeId,
  }) async {
    try {
      return await SmartLifeImporter.pollActivatedDevices(
        tokenInfo: tokenInfo,
        token: token,
        existingDeviceIds: existingDeviceIds,
        homeId: homeId,
      );
    } catch (_) {
      return const [];
    }
  }
}
