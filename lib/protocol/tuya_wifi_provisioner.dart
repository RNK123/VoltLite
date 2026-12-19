import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import '../util/diagnostic_log.dart';
import 'smart_life_importer.dart';
import 'tuya_crypto.dart';
import 'tuya_lan_discovery.dart';
import 'tuya_packet.dart';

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
  });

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
  static const int apCmdConfig = 0x00000001;
  static const int ezUdpPort = 30011;
  static const String ezBroadcastAddress = '255.255.255.255';

  static const int _packetPrefix = 0x000055AA;
  static const int _packetSuffix = 0x0000AA55;
  static const int _headerSize = 16;
  static const int _footerSize = 8;
  static const int _minAckSize = _headerSize + _footerSize;

  static const int _apSendIntervalMs = 500;
  static const int _ezInterPacketDelayMs = 4;
  static const int _ezCyclePauseMs = 40;
  static const int _pollIntervalMs = 3000;

  static const String _apPrefix175 = '192.168.175.';
  static const String _apPrefix176 = '192.168.176.';
  static const String _apGateway175 = '192.168.175.1';
  static const String _apGateway176 = '192.168.176.1';

  static const List<String> defaultApTargets = [
    _apGateway175,
    _apGateway176,
    ezBroadcastAddress,
  ];

  static const List<int> ezPreambleLengths = [1, 3, 6, 10];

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

  static String escapeJsonString(String raw) {
    final sb = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      switch (ch) {
        case r'\':
          sb.write(r'\\');
        case '"':
          sb.write(r'\"');
        case '\b':
          sb.write(r'\b');
        case '\f':
          sb.write(r'\f');
        case '\n':
          sb.write(r'\n');
        case '\r':
          sb.write(r'\r');
        case '\t':
          sb.write(r'\t');
        default:
          final code = ch.codeUnitAt(0);
          if (code < 0x20) {
            sb.write('\\u${code.toRadixString(16).padLeft(4, '0')}');
          } else {
            sb.write(ch);
          }
      }
    }
    return sb.toString();
  }

  static String buildApConfigJson(String ssid, String password, String token) =>
      '{"ssid":"${escapeJsonString(ssid)}","passwd":"${escapeJsonString(password)}","token":"${escapeJsonString(token)}"}';

  static Uint8List buildApConfigPacket({
    required String ssid,
    required String password,
    required String token,
    int seqNo = 1,
  }) =>
      _buildApConfigPacketFromPayload(
        utf8.encode(buildApConfigJson(ssid, password, token)),
        seqNo,
      );

  static Uint8List _buildApConfigPacketFromPayload(
    Uint8List payload,
    int seqNo,
  ) {
    final totalLen = _headerSize + payload.length + _footerSize;
    final frame = Uint8List(totalLen);
    TuyaPacket.writeIntBE(frame, 0, _packetPrefix);
    TuyaPacket.writeIntBE(frame, 4, seqNo);
    TuyaPacket.writeIntBE(frame, 8, apCmdConfig);
    TuyaPacket.writeIntBE(frame, 12, payload.length + _footerSize);
    frame.setRange(_headerSize, _headerSize + payload.length, payload);

    final crcOffset = _headerSize + payload.length;
    final crc = TuyaCrypto.crc32(frame, offset: 0, length: crcOffset);
    TuyaPacket.writeIntBE(frame, crcOffset, crc);
    TuyaPacket.writeIntBE(frame, crcOffset + 4, _packetSuffix);
    return frame;
  }

  static bool isApAckPacket(Uint8List data, {int? length}) {
    final len = length ?? data.length;
    if (len < _minAckSize || len > data.length) return false;
    if (TuyaPacket.readIntBE(data, 0) != _packetPrefix) return false;
    final bodyLen = TuyaPacket.readIntBE(data, 12);
    if (bodyLen < _footerSize || _headerSize + bodyLen > len) return false;
    final suffixOffset = _headerSize + bodyLen - 4;
    return TuyaPacket.readIntBE(data, suffixOffset) == _packetSuffix;
  }

  static int crc8(Uint8List data) {
    var crc = 0;
    for (final byte in data) {
      var current = byte & 0xFF;
      for (var bit = 0; bit < 8; bit++) {
        final mix = (crc ^ current) & 0x01;
        crc = crc >>> 1;
        if (mix != 0) crc ^= 0x8C;
        current = current >>> 1;
      }
    }
    return crc & 0xFF;
  }

  static Uint8List buildEzPayloadBytes(
    String ssid,
    String password,
    String token,
  ) {
    final passwdBytes = utf8.encode(password);
    final tokenBytes = utf8.encode(token);
    final ssidBytes = utf8.encode(ssid);
    if (passwdBytes.length > 0xFF) {
      throw ArgumentError('Mot de passe Wi-Fi trop long (max 255 octets).');
    }
    if (tokenBytes.length > 0xFF) {
      throw ArgumentError('Jeton d\'appairage trop long (max 255 octets).');
    }
    final out = Uint8List(
      1 + passwdBytes.length + 1 + tokenBytes.length + ssidBytes.length,
    );
    var pos = 0;
    out[pos++] = passwdBytes.length;
    out.setRange(pos, pos + passwdBytes.length, passwdBytes);
    pos += passwdBytes.length;
    out[pos++] = tokenBytes.length;
    out.setRange(pos, pos + tokenBytes.length, tokenBytes);
    pos += tokenBytes.length;
    out.setRange(pos, pos + ssidBytes.length, ssidBytes);
    return out;
  }

  static List<int> buildEzPacketLengths(
    String ssid,
    String password,
    String token,
  ) {
    final raw = buildEzPayloadBytes(ssid, password, token);
    final totalLen = raw.length;
    if (totalLen > 0xFF) {
      throw ArgumentError(
        'Données Wi-Fi + jeton trop longues pour le mode EZ (max 255 octets).',
      );
    }
    final lenCrc = crc8(Uint8List.fromList([totalLen]));
    final blockCount = (raw.length + 3) ~/ 4;
    final result = <int>[
      ...ezPreambleLengths,
      0x10 | ((totalLen >>> 4) & 0x0F),
      0x20 | (totalLen & 0x0F),
      0x30 | ((lenCrc >>> 4) & 0x0F),
      0x40 | (lenCrc & 0x0F),
    ];

    final blockBuf = Uint8List(5);
    for (var seq = 0; seq < blockCount; seq++) {
      final base = seq * 4;
      final b0 = base < raw.length ? raw[base] : 0;
      final b1 = base + 1 < raw.length ? raw[base + 1] : 0;
      final b2 = base + 2 < raw.length ? raw[base + 2] : 0;
      final b3 = base + 3 < raw.length ? raw[base + 3] : 0;
      blockBuf[0] = seq & 0xFF;
      blockBuf[1] = b0;
      blockBuf[2] = b1;
      blockBuf[3] = b2;
      blockBuf[4] = b3;
      final blockCrc = crc8(blockBuf);

      result.add(0x80 | (blockCrc & 0x7F));
      result.add(0x80 | (seq & 0x7F));
      result.add(0x100 | (b0 & 0xFF));
      result.add(0x100 | (b1 & 0xFF));
      result.add(0x100 | (b2 & 0xFF));
      result.add(0x100 | (b3 & 0xFF));
    }
    return result;
  }

  static String? detectDeviceApGatewayFromList(List<String> addresses) {
    for (final addr in addresses) {
      if (addr.startsWith(_apPrefix175)) return _apGateway175;
      if (addr.startsWith(_apPrefix176)) return _apGateway176;
    }
    return null;
  }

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

    final manual = request.manualToken?.trim() ?? '';
    if (manual.isNotEmpty) {
      compositeToken = manual;
      rawTokenForPolling = manual;
      resolvedHomeId = request.homeId ?? 0;
    } else {
      final slToken = request.smartLifeToken;
      if (slToken == null) {
        yield PairingState(
          mode: request.mode,
          phase: nextPhase(phase, PairingEvent.failed),
          errorMessage:
              'Connectez votre compte Smart Life (QR) ou saisissez un jeton manuel.',
        );
        return;
      }
      try {
        resolvedHomeId = request.homeId ??
            (await SmartLifeImporter.fetchHomes(slToken)).firstOrNull?.homeId ??
            (throw StateError('Aucun foyer Smart Life trouvé sur ce compte.'));
        final pairingToken = await SmartLifeImporter.createPairingToken(
          slToken,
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
            final pkt = _buildApConfigPacketFromPayload(apPayload, seqNo++);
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
              final slToken = request.smartLifeToken;
              if (slToken != null) {
                final activated = await _safePollActivated(
                  tokenInfo: slToken,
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
        final slToken = request.smartLifeToken;
        if (slToken != null) {
          final activated = await _safePollActivated(
            tokenInfo: slToken,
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
