import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../model/device_models.dart';
import 'tuya_crypto.dart';
import 'tuya_packet.dart';

class TuyaKeyMaterial {
  TuyaKeyMaterial(this.keyBytes);

  final Uint8List keyBytes;

  factory TuyaKeyMaterial.fromLocalKey(String localKey) {
    final encoded = utf8.encode(localKey);
    final padded = Uint8List(TuyaTransport.localKeyLen);
    final copyLen = encoded.length < padded.length ? encoded.length : padded.length;
    padded.setRange(0, copyLen, encoded);
    return TuyaKeyMaterial(padded);
  }

  factory TuyaKeyMaterial.fromRawKey(Uint8List rawKey) => TuyaKeyMaterial(rawKey);
}

class SocketFrameReader {
  SocketFrameReader(this._socket) {
    _sub = _socket.listen(
      (chunk) {
        if (chunk.isNotEmpty) {
          _appendChunk(chunk);
        }
        final c = _dataReady;
        if (c != null && !c.isCompleted) {
          _dataReady = null;
          c.complete();
        }
      },
      onError: (Object err, StackTrace st) {
        _error = err;
        _closed = true;
        final c = _dataReady;
        if (c != null && !c.isCompleted) {
          _dataReady = null;
          c.complete();
        }
      },
      onDone: () {
        _closed = true;
        final c = _dataReady;
        if (c != null && !c.isCompleted) {
          _dataReady = null;
          c.complete();
        }
      },
      cancelOnError: true,
    );
  }

  static const int _initialCapacity = 2048;

  final Socket _socket;
  late final StreamSubscription<Uint8List> _sub;
  Uint8List _buf = Uint8List(_initialCapacity);
  int _readPos = 0;
  int _writePos = 0;
  Completer<void>? _dataReady;
  bool _closed = false;
  Object? _error;

  bool get isClosed => _closed;

  void _appendChunk(Uint8List chunk) {
    final len = chunk.length;
    if (_buf.length - _writePos < len) {
      final activeLen = _writePos - _readPos;
      if (_readPos > 0 && _buf.length - activeLen >= len) {
        _buf.setRange(0, activeLen, _buf, _readPos);
        _readPos = 0;
        _writePos = activeLen;
      } else {
        var newCap = _buf.length * 2;
        while (newCap < activeLen + len) {
          newCap *= 2;
        }
        final next = Uint8List(newCap);
        if (activeLen > 0) {
          next.setRange(0, activeLen, _buf, _readPos);
        }
        _buf = next;
        _readPos = 0;
        _writePos = activeLen;
      }
    }
    _buf.setRange(_writePos, _writePos + len, chunk);
    _writePos += len;
  }

  Future<Uint8List?> readNextFrame(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final available = _writePos - _readPos;
      if (available > 0) {
        final view = Uint8List.sublistView(_buf, _readPos, _writePos);
        final bounds = TuyaPacket.findCompleteFrameBounds(view, available);
        if (bounds != null) {
          final frameStart = _readPos + bounds.start;
          final frameEnd = frameStart + bounds.length;
          final frame = _buf.sublist(frameStart, frameEnd);
          _readPos = frameEnd;
          if (_readPos == _writePos) {
            _readPos = 0;
            _writePos = 0;
          }
          return frame;
        }
        if (available > TuyaPacket.maxFrameSize) {
          final trimmed = TuyaTransport.compactOrTrimGarbageBytes(view);
          if (trimmed.isNotEmpty) {
            _buf.setRange(0, trimmed.length, trimmed);
            _readPos = 0;
            _writePos = trimmed.length;
          } else {
            _readPos = 0;
            _writePos = 0;
          }
        }
      }
      if (_error != null) throw _error!;
      if (_closed) return null;

      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        throw TimeoutException('Socket read timed out');
      }
      _dataReady ??= Completer<void>();
      try {
        await _dataReady!.future.timeout(remaining);
      } on TimeoutException {
        rethrow;
      }
    }
  }

  Future<void> dispose() async {
    _closed = true;
    final c = _dataReady;
    if (c != null && !c.isCompleted) {
      _dataReady = null;
      c.complete();
    }
    await _sub.cancel();
  }
}

class TuyaTransport {
  TuyaTransport._();

  static const int tuyaTcpPort = 6668;
  static const int localKeyLen = 16;
  static const int v34NonceLen = 16;
  static const int wakeBurstCount = 3;
  static const int wakeBurstSpacingMs = 50;

  static const int _minPrefixTail = 3;
  static const int _private172Min = 16;
  static const int _private172Max = 31;
  static final Uint8List _wakeByte = Uint8List.fromList([0x00]);

  static const List<String> _ignoredIfacePrefixes = [
    'tun',
    'tap',
    'wg',
    'ppp',
    'rmnet',
    'ccmni',
    'v4-',
    'docker',
    'virbr',
    'br-',
    'veth',
    'tailscale',
    'utun',
    'cni',
    'podman',
  ];

  static final RegExp _arpWhitespaceRegex = RegExp(r'\s+');

  static Future<Socket> openTuyaSocket(
    String ip,
    int port,
    Duration connectTimeout,
  ) async {
    final socket = await Socket.connect(ip, port, timeout: connectTimeout);
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    return socket;
  }

  static bool isPrivateLanIp(String ip) {
    final trimmed = ip.trim();
    if (trimmed.isEmpty) return false;
    final parts = trimmed.split('.');
    if (parts.length != 4) return false;
    final octets = List<int>.filled(4, 0);
    for (var i = 0; i < 4; i++) {
      final v = int.tryParse(parts[i]);
      if (v == null || v < 0 || v > 255) return false;
      octets[i] = v;
    }
    final a = octets[0];
    final b = octets[1];
    if (a == 10) return true;
    if (a == 192 && b == 168) return true;
    if (a == 172 && b >= _private172Min && b <= _private172Max) return true;
    return false;
  }

  static bool isIgnoredInterfaceName(String name) {
    final lower = name.toLowerCase();
    for (final p in _ignoredIfacePrefixes) {
      if (lower.startsWith(p)) return true;
    }
    return false;
  }

  static Future<String?> findLocalLanIpv4({
    bool includeEthAndWifiAlias = false,
  }) async {
    final all = await findAllLocalLanIpv4s(
      includeEthAndWifiAlias: includeEthAndWifiAlias,
    );
    return all.isEmpty ? null : all.first;
  }

  static Future<List<String>> findAllLocalLanIpv4s({
    bool includeEthAndWifiAlias = true,
  }) async {
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      final preferred = <String>[];
      final fallback = <String>[];
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (isIgnoredInterfaceName(name)) continue;
        final isPreferred = name.startsWith('wlan') ||
            name.startsWith('wlp') ||
            (includeEthAndWifiAlias &&
                (name.startsWith('wifi') ||
                    name.startsWith('eth') ||
                    name.startsWith('enp') ||
                    name.startsWith('eno') ||
                    name.startsWith('ens')));
        for (final addr in iface.addresses) {
          if (addr.isLoopback) continue;
          final host = addr.address;
          if (!isPrivateLanIp(host)) continue;
          if (isPreferred) {
            if (!preferred.contains(host)) preferred.add(host);
          } else {
            if (!fallback.contains(host)) fallback.add(host);
          }
        }
      }
      if (preferred.isEmpty) return fallback;
      return [
        ...preferred,
        ...fallback.where((h) => !preferred.contains(h)),
      ];
    } catch (_) {
      return const [];
    }
  }

  static List<String> readArpLanNeighbors({
    Set<String> excludeIps = const {},
    File? arpFile,
  }) {
    try {
      final file = arpFile ?? File('/proc/net/arp');
      if (!file.existsSync()) return const [];
      return parseArpTable(file.readAsStringSync(), excludeIps: excludeIps);
    } catch (_) {
      return const [];
    }
  }

  static List<String> parseArpTable(
    String content, {
    Set<String> excludeIps = const {},
  }) {
    final result = <String>{};
    var firstLine = true;
    for (final rawLine in const LineSplitter().convert(content)) {
      if (firstLine) {
        firstLine = false;
        if (rawLine.toLowerCase().startsWith('ip')) continue;
      }
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final cols = line.split(_arpWhitespaceRegex);
      if (cols.length < 3) continue;
      final ip = cols[0];
      final flags = cols[2];
      if (flags == '0x0') continue;
      if (!excludeIps.contains(ip) && isPrivateLanIp(ip)) {
        result.add(ip);
      }
    }
    return result.toList();
  }

  static Uint8List compactOrTrimGarbageBytes(Uint8List readBuf) {
    final len = readBuf.length;
    for (var i = 1; i <= len - 4; i++) {
      if (TuyaPacket.readIntBE(readBuf, i) == TuyaPacket.prefix) {
        return readBuf.sublist(i);
      }
    }
    if (len >= _minPrefixTail) {
      return readBuf.sublist(len - _minPrefixTail);
    }
    return Uint8List(0);
  }

  static Future<TuyaKeyMaterial> negotiateV34SessionKey({
    required Socket socket,
    required SocketFrameReader reader,
    required TuyaKeyMaterial baseKeys,
    required int Function() nextSeq,
    Duration timeout = const Duration(milliseconds: 1200),
  }) async {
    final localNonce = TuyaCrypto.randomBytes(v34NonceLen);
    socket.add(
      TuyaPacket.encodeV34(
        nextSeq(),
        TuyaPacket.cmdSessKeyNegStart,
        localNonce,
        baseKeys.keyBytes,
      ),
    );
    await socket.flush();

    Uint8List? remoteNonce;
    final deadline = DateTime.now().add(timeout);
    while (remoteNonce == null) {
      final rem = deadline.difference(DateTime.now());
      if (rem <= Duration.zero) {
        throw StateError('Négociation 3.4 expirée');
      }
      final frame = await reader.readNextFrame(rem);
      if (frame == null) throw StateError('Négociation 3.4 interrompue');
      DecodedPacket decoded;
      try {
        decoded = TuyaPacket.decode(
          frame,
          baseKeys.keyBytes,
          TuyaProtocolVersion.v34,
        );
      } catch (_) {
        continue;
      }
      if (decoded.returnCode == 0 &&
          !decoded.decryptionFailed &&
          decoded.cmd == TuyaPacket.cmdSessKeyNegResp &&
          decoded.rawPayload.length >= v34NonceLen) {
        remoteNonce = decoded.rawPayload.sublist(0, v34NonceLen);
      }
    }

    final finishPayload = TuyaCrypto.hmacSha256(
      remoteNonce,
      baseKeys.keyBytes,
    );
    socket.add(
      TuyaPacket.encodeV34(
        nextSeq(),
        TuyaPacket.cmdSessKeyNegFinish,
        finishPayload,
        baseKeys.keyBytes,
      ),
    );
    await socket.flush();

    final xored = Uint8List(v34NonceLen);
    for (var i = 0; i < v34NonceLen; i++) {
      xored[i] = localNonce[i] ^ remoteNonce[i];
    }
    final encrypted = TuyaCrypto.aesEcbEncrypt(xored, baseKeys.keyBytes);
    final sessionKey = encrypted.sublist(0, localKeyLen);
    return TuyaKeyMaterial.fromRawKey(sessionKey);
  }

  static Future<void> sendOneShotUdpWakeBurst(
    String ip,
    int port, {
    int spacingMs = wakeBurstSpacingMs,
    required bool Function() shouldContinue,
  }) async {
    RawDatagramSocket? udp;
    try {
      final target = InternetAddress.tryParse(ip);
      if (target == null || target.isLoopback) return;
      udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      for (var i = 0; i < wakeBurstCount; i++) {
        if (!shouldContinue()) break;
        udp.send(_wakeByte, target, port);
        if (i + 1 < wakeBurstCount) {
          await Future<void>.delayed(Duration(milliseconds: spacingMs));
        }
      }
    } catch (_) {
      // Best-effort radio wake.
    } finally {
      udp?.close();
    }
  }

  static final HttpClient _sharedHttpClient = HttpClient()
    ..idleTimeout = const Duration(seconds: 45);

  static final Map<String, int> _lastPreWarmMs = {};

  /// Best-effort TLS + TCP connection pre-warm for cloud endpoints to cut
  /// first-click command latency without blocking the UI isolate.
  static Future<void> preWarmHost(String urlStr) async {
    final uri = Uri.tryParse(urlStr);
    if (uri == null || uri.host.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = '${uri.scheme}://${uri.host}:${uri.port}';
    final prev = _lastPreWarmMs[key] ?? 0;
    if (now - prev < 20000) return;
    _lastPreWarmMs[key] = now;
    try {
      final req = await _sharedHttpClient
          .openUrl('HEAD', uri.replace(path: '/'))
          .timeout(const Duration(milliseconds: 2500));
      final resp = await req.close().timeout(const Duration(milliseconds: 2500));
      await resp.drain<void>();
    } catch (_) {
      // Best-effort warm-up only.
    }
  }

  static Future<String> executeHttpRequest({
    required String method,
    required String urlStr,
    required Map<String, String> headers,
    String? body,
    int timeoutMs = 8000,
  }) async {
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    Duration remaining() {
      final rem = deadline.difference(DateTime.now());
      if (rem <= Duration.zero) {
        throw TimeoutException('HTTP request timed out');
      }
      return rem;
    }

    final uri = Uri.parse(urlStr);
    final req = await _sharedHttpClient
        .openUrl(method, uri)
        .timeout(remaining());
    headers.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      final bodyBytes = utf8.encode(body);
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      req.contentLength = bodyBytes.length;
      if (bodyBytes.isNotEmpty) {
        req.add(bodyBytes);
      }
    }
    final resp = await req.close().timeout(remaining());
    final text = await resp
        .transform(utf8.decoder)
        .join()
        .timeout(remaining());
    if (resp.statusCode >= 400 && !text.trimLeft().startsWith('{')) {
      throw HttpException(
        'Le serveur a répondu avec le code HTTP ${resp.statusCode}.',
        uri: uri,
      );
    }
    return text;
  }
}
