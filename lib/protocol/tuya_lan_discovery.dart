import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../model/device_models.dart';
import 'tuya_crypto.dart';
import 'tuya_json_codec.dart';
import 'tuya_packet.dart';
import 'tuya_transport.dart';

class TuyaLanDiscovery {
  TuyaLanDiscovery._();

  static const int _prefixV35 = 0x00006699;
  static const int _suffixV35 = 0x00009966;
  static const int udpPortPlain = 6666;
  static const int udpPortEncrypted = 6667;
  static const int udpPortV35 = 7000;
  static const int _minUdpFrameSize = 24;
  static const int _udpHeaderNoRc = TuyaPacket.headerSize;
  static const int _udpHeaderWithRc =
      TuyaPacket.headerSize + TuyaPacket.returnCodeSize;
  static const int _aesBlockSize = 16;
  static const int _probeConcurrency = 64;
  static const int _probeConnectTimeoutMs = 220;
  static const int _verifyConnectTimeoutMs = 650;
  static const int _verifyReadTimeoutMs = 1000;
  static const int _v35MinFrameSize = 40;
  static const int _v35AadOffset = 4;
  static const int _v35AadLen = 14;
  static const int _v35IvOffset = 18;
  static const int _v35IvLen = 12;
  static const int _v35CipherOffset = 30;
  static const int _v35Overhead = _v35CipherOffset + 4;

  static Stream<DiscoveredTuyaDevice> discover({
    Future<void Function()> Function()? acquireMulticastLock,
  }) {
    late StreamController<DiscoveredTuyaDevice> controller;
    final sockets = <RawDatagramSocket>[];
    void Function()? releaseLock;
    var closed = false;

    Future<void> bindPort(int port, bool encrypted) async {
      try {
        final sock = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4,
          port,
          reuseAddress: true,
          reusePort: !Platform.isWindows,
        );
        if (closed) {
          sock.close();
          return;
        }
        sock.broadcastEnabled = true;
        sockets.add(sock);
        sock.listen((event) {
          if (event != RawSocketEvent.read || closed) return;
          Datagram? dg;
          while ((dg = sock.receive()) != null) {
            final parsed = parseUdpFrame(
              dg!.data,
              encrypted: encrypted,
              fallbackIp: dg.address.address,
            );
            if (parsed != null && !controller.isClosed) {
              controller.add(parsed);
            }
          }
        }, onError: (_) {});
      } catch (_) {}
    }

    controller = StreamController<DiscoveredTuyaDevice>(
      onListen: () async {
        if (acquireMulticastLock != null) {
          try {
            releaseLock = await acquireMulticastLock();
          } catch (_) {}
          if (closed) {
            try {
              releaseLock?.call();
            } catch (_) {}
            releaseLock = null;
            return;
          }
        }
        if (closed) return;
        await Future.wait([
          bindPort(udpPortPlain, false),
          bindPort(udpPortEncrypted, true),
          bindPort(udpPortV35, true),
        ]);
      },
      onCancel: () {
        closed = true;
        for (final s in sockets) {
          try {
            s.close();
          } catch (_) {}
        }
        sockets.clear();
        try {
          releaseLock?.call();
        } catch (_) {}
        releaseLock = null;
      },
    );
    return controller.stream;
  }

  static DiscoveredTuyaDevice? parseUdpFrame(
    Uint8List data, {
    required bool encrypted,
    String? fallbackIp,
    int? dataLength,
  }) {
    final len = dataLength ?? data.length;
    if (len < _minUdpFrameSize) return null;
    final prefix = TuyaPacket.readIntBE(data, 0);
    if (prefix == _prefixV35) {
      return _parseV35UdpFrame(data, len, fallbackIp);
    }
    if (prefix != TuyaPacket.prefix) return null;

    final length = TuyaPacket.readIntBE(data, TuyaPacket.lengthFieldOffset);
    if (length < TuyaPacket.crcFooterSize ||
        length > len - TuyaPacket.headerSize) {
      return null;
    }

    final frameEnd = TuyaPacket.headerSize + length;
    final suffixOffset = frameEnd - 4;
    if (TuyaPacket.readIntBE(data, suffixOffset) != TuyaPacket.suffix) {
      return null;
    }
    final payloadEnd = frameEnd - TuyaPacket.crcFooterSize;
    if (payloadEnd <= _udpHeaderNoRc) return null;
    final expectedCrc = TuyaPacket.readIntBE(data, payloadEnd);
    final actualCrc = TuyaCrypto.crc32(data, offset: 0, length: payloadEnd);
    if (expectedCrc != actualCrc) return null;

    final preferNoRc = encrypted &&
        (payloadEnd - _udpHeaderNoRc) % _aesBlockSize == 0 &&
        (payloadEnd - _udpHeaderWithRc) % _aesBlockSize != 0;
    final firstStart = preferNoRc ? _udpHeaderNoRc : _udpHeaderWithRc;
    final secondStart = preferNoRc ? _udpHeaderWithRc : _udpHeaderNoRc;

    for (var attempt = 0; attempt <= 1; attempt++) {
      final start = attempt == 0 ? firstStart : secondStart;
      final payloadLen = payloadEnd - start;
      if (payloadLen <= 0) continue;
      String? text;
      if (encrypted) {
        try {
          final plain = TuyaCrypto.aesEcbDecrypt(
            data,
            TuyaCrypto.udpBroadcastKey,
            offset: start,
            length: payloadLen,
          );
          text = TuyaJsonCodec.trimAsciiJson(plain);
        } catch (_) {
          continue;
        }
      } else {
        text = TuyaJsonCodec.trimAsciiJson(data, start, payloadEnd);
      }
      if (text == null) continue;
      final parsed = _parseDiscoveredJson(
        text,
        fallbackIp: fallbackIp,
        defaultVersion: '3.3',
      );
      if (parsed != null) return parsed;
    }
    return null;
  }

  static Future<List<String>> probeLanPort6668() async {
    final localIps =
        await TuyaTransport.findAllLocalLanIpv4s(includeEthAndWifiAlias: true);
    if (localIps.isEmpty) return const [];
    final localIpSet = localIps.toSet();

    final targets = <String>{};
    targets.addAll(TuyaTransport.readArpLanNeighbors(excludeIps: localIpSet));
    for (final localIp in localIps) {
      final dot = localIp.lastIndexOf('.');
      if (dot <= 0) continue;
      final prefix = localIp.substring(0, dot);
      for (var host = 1; host <= 254; host++) {
        final ip = '$prefix.$host';
        if (!localIpSet.contains(ip)) targets.add(ip);
      }
    }

    final targetList = targets.toList();
    final open = <String>[];
    var cursor = 0;

    Future<void> worker() async {
      while (true) {
        final idx = cursor++;
        if (idx >= targetList.length) return;
        final ip = targetList[idx];
        try {
          final sock = await Socket.connect(
            ip,
            TuyaTransport.tuyaTcpPort,
            timeout: const Duration(milliseconds: _probeConnectTimeoutMs),
          );
          sock.destroy();
          open.add(ip);
        } catch (_) {}
      }
    }

    final workerCount = targetList.length < _probeConcurrency
        ? targetList.length
        : _probeConcurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return open;
  }

  static Future<TuyaProtocolVersion?> verifyDeviceAtIp({
    required String ip,
    required String deviceId,
    required String localKey,
    TuyaProtocolVersion? preferredVersion,
  }) async {
    if (utf8.encode(localKey).length < TuyaTransport.localKeyLen) return null;
    final keys = TuyaKeyMaterial.fromLocalKey(localKey);
    final order = buildVersionProbeOrder(preferredVersion);
    for (final version in order) {
      final matched = switch (version) {
        TuyaProtocolVersion.v33 => await _tryQueryV33(ip, deviceId, keys),
        TuyaProtocolVersion.v34 => await _tryQueryV34(ip, deviceId, keys),
        TuyaProtocolVersion.v31 => await _tryQueryV31(ip, deviceId, keys),
      };
      if (matched) return version;
    }
    return null;
  }

  static List<TuyaProtocolVersion> buildVersionProbeOrder(
    TuyaProtocolVersion? preferred,
  ) {
    const defaults = [
      TuyaProtocolVersion.v33,
      TuyaProtocolVersion.v34,
      TuyaProtocolVersion.v31,
    ];
    if (preferred == null) return defaults;
    return [preferred, ...defaults.where((v) => v != preferred)];
  }

  static Future<bool> _tryQueryV31(
    String ip,
    String deviceId,
    TuyaKeyMaterial keys,
  ) =>
      _probeSingleFrame(
        ip: ip,
        version: TuyaProtocolVersion.v31,
        keys: keys,
        frame: TuyaPacket.encodeV31(
          1,
          TuyaPacket.cmdDpQuery,
          utf8.encode(TuyaJsonCodec.buildV31QueryJson(deviceId)),
          keys.keyBytes,
        ),
        validate: (decoded) {
          final jsonText = decoded.jsonText;
          if (jsonText == null || decoded.returnCode != 0) return false;
          final respDevId = TuyaJsonCodec.extractDevId(jsonText);
          return respDevId == null || respDevId == deviceId;
        },
      );

  static Future<bool> _tryQueryV33(
    String ip,
    String deviceId,
    TuyaKeyMaterial keys,
  ) {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return _probeSingleFrame(
      ip: ip,
      version: TuyaProtocolVersion.v33,
      keys: keys,
      frame: TuyaPacket.encodeV33(
        1,
        TuyaPacket.cmdDpQuery,
        utf8.encode(TuyaJsonCodec.buildQueryJson(deviceId, nowSec)),
        keys.keyBytes,
      ),
      validate: (decoded) => decoded.jsonText != null,
    );
  }

  static Future<bool> _probeSingleFrame({
    required String ip,
    required TuyaProtocolVersion version,
    required TuyaKeyMaterial keys,
    required Uint8List frame,
    required bool Function(DecodedPacket) validate,
  }) async {
    Socket? sock;
    SocketFrameReader? reader;
    try {
      sock = await TuyaTransport.openTuyaSocket(
        ip,
        TuyaTransport.tuyaTcpPort,
        const Duration(milliseconds: _verifyConnectTimeoutMs),
      );
      reader = SocketFrameReader(sock);
      sock.add(frame);
      await sock.flush();
      final raw = await reader.readNextFrame(
        const Duration(milliseconds: _verifyReadTimeoutMs),
      );
      if (raw == null) return false;
      final decoded = TuyaPacket.decode(raw, keys.keyBytes, version);
      return validate(decoded);
    } catch (_) {
      return false;
    } finally {
      await reader?.dispose();
      sock?.destroy();
    }
  }

  static Future<bool> _tryQueryV34(
    String ip,
    String deviceId,
    TuyaKeyMaterial baseKeys,
  ) async {
    Socket? sock;
    SocketFrameReader? reader;
    try {
      sock = await TuyaTransport.openTuyaSocket(
        ip,
        TuyaTransport.tuyaTcpPort,
        const Duration(milliseconds: _verifyConnectTimeoutMs),
      );
      reader = SocketFrameReader(sock);
      var seq = 1;
      final sessKeys = await TuyaTransport.negotiateV34SessionKey(
        socket: sock,
        reader: reader,
        baseKeys: baseKeys,
        nextSeq: () => seq++,
        timeout: const Duration(milliseconds: _verifyReadTimeoutMs),
      );
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final query = TuyaJsonCodec.buildQueryJson(deviceId, nowSec);
      sock.add(
        TuyaPacket.encodeV34(
          seq++,
          TuyaPacket.cmdDpQueryNew,
          utf8.encode(query),
          sessKeys.keyBytes,
        ),
      );
      await sock.flush();
      final raw = await reader.readNextFrame(
        const Duration(milliseconds: _verifyReadTimeoutMs),
      );
      if (raw == null) return false;
      final decoded = TuyaPacket.decode(
        raw,
        sessKeys.keyBytes,
        TuyaProtocolVersion.v34,
      );
      return decoded.jsonText != null;
    } catch (_) {
      return false;
    } finally {
      await reader?.dispose();
      sock?.destroy();
    }
  }

  static DiscoveredTuyaDevice? _parseV35UdpFrame(
    Uint8List data,
    int dataLength,
    String? fallbackIp,
  ) {
    if (dataLength < _v35MinFrameSize) return null;
    if (TuyaPacket.readIntBE(data, dataLength - 4) != _suffixV35) return null;
    final declaredLen = TuyaPacket.readIntBE(data, 14);
    final int cipherLen;
    if (declaredLen > 0) {
      if (declaredLen < _v35IvLen + 16 ||
          _v35IvOffset + declaredLen + 4 > dataLength) {
        return null;
      }
      cipherLen = declaredLen - _v35IvLen;
    } else {
      cipherLen = dataLength - _v35Overhead;
      if (cipherLen < 16) return null;
    }
    try {
      final plain = TuyaCrypto.aesGcmDecrypt(
        data,
        TuyaCrypto.udpBroadcastKey,
        data,
        offset: _v35CipherOffset,
        length: cipherLen,
        ivOffset: _v35IvOffset,
        ivLength: _v35IvLen,
        aad: data,
        aadOffset: _v35AadOffset,
        aadLength: _v35AadLen,
      );
      final start = plain.length > TuyaPacket.returnCodeSize &&
              plain[0] == 0 &&
              plain[1] == 0
          ? TuyaPacket.returnCodeSize
          : 0;
      final text = TuyaJsonCodec.trimAsciiJson(plain, start, plain.length);
      if (text == null) return null;
      return _parseDiscoveredJson(
        text,
        fallbackIp: fallbackIp,
        defaultVersion: '3.5',
      );
    } catch (_) {
      return null;
    }
  }

  static DiscoveredTuyaDevice? _parseDiscoveredJson(
    String text, {
    String? fallbackIp,
    required String defaultVersion,
  }) {
    try {
      final obj = jsonDecode(text);
      if (obj is! Map) return null;
      final ip = obj['ip']?.toString() ?? fallbackIp;
      final gwId = obj['gwId']?.toString();
      if (ip == null || ip.isEmpty || gwId == null || gwId.isEmpty) return null;
      return DiscoveredTuyaDevice(
        ip: ip,
        gwId: gwId,
        productKey: obj['productKey']?.toString() ?? '',
        version: obj['version']?.toString() ?? defaultVersion,
        lastSeenMs: DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      return null;
    }
  }
}
