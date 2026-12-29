import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'phone_sync_server.dart';
import 'tuya_transport.dart';

@immutable
class PhoneSyncPeer {
  const PhoneSyncPeer({
    required this.ip,
    required this.port,
    required this.deviceCount,
    this.names = const [],
  });

  final String ip;
  final int port;
  final int deviceCount;
  final List<String> names;
}

sealed class PhoneSyncClientState {
  const PhoneSyncClientState();
}

class PhoneSyncIdle extends PhoneSyncClientState {
  const PhoneSyncIdle();
}

class PhoneSyncSearching extends PhoneSyncClientState {
  const PhoneSyncSearching();
}

class PhoneSyncFound extends PhoneSyncClientState {
  const PhoneSyncFound(this.peers);
  final List<PhoneSyncPeer> peers;
}

class PhoneSyncNotFound extends PhoneSyncClientState {
  const PhoneSyncNotFound();
}

class PhoneSyncSyncing extends PhoneSyncClientState {
  const PhoneSyncSyncing(this.peer);
  final PhoneSyncPeer peer;
}

class PhoneSyncSynced extends PhoneSyncClientState {
  const PhoneSyncSynced(this.importedCount, {this.peer});
  final int importedCount;
  final PhoneSyncPeer? peer;
}

class PhoneSyncError extends PhoneSyncClientState {
  const PhoneSyncError(this.message);
  final String message;
}

class PhoneSyncClient {
  PhoneSyncClient._();

  static const String _discoverMagic = 'VOLTLITE_DISCOVER';
  static const int _defaultDiscoverTimeoutMs = 2500;
  static const int _earlyExitAfterFoundMs = 350;
  static const int _tcpArpConnectTimeoutMs = 350;
  static const int _tcpSweepConnectTimeoutMs = 220;
  static const int _tcpSweepHeadstartMs = 90;
  static const int _tcpSweepConcurrency = 64;
  static const int _httpConnectTimeoutMs = 2500;
  static const int _httpInfoReadTimeoutMs = 2000;
  static const int _httpExportReadTimeoutMs = 5000;
  static const int _maxExportBytes = 4 * 1024 * 1024;

  static Future<List<PhoneSyncPeer>> discoverPhones({
    int timeoutMs = _defaultDiscoverTimeoutMs,
    int udpPort = PhoneSyncServer.defaultPort,
    List<InternetAddress>? broadcastTargets,
    bool? enableTcpLanScan,
  }) async {
    final useTcp = enableTcpLanScan ?? (broadcastTargets == null);
    final found = <String, PhoneSyncPeer>{};
    final firstFound = Completer<void>();
    var cancelled = false;

    void recordPeer(PhoneSyncPeer peer) {
      found['${peer.ip}:${peer.port}'] = peer;
      if (!firstFound.isCompleted) firstFound.complete();
    }

    final effectiveTimeout = timeoutMs < 300 ? 300 : timeoutMs;
    final futures = <Future<void>>[
      _discoverViaUdp(
        timeoutMs: effectiveTimeout,
        udpPort: udpPort,
        broadcastTargets: broadcastTargets,
        isCancelled: () => cancelled,
        onFound: recordPeer,
      ),
      if (useTcp)
        _discoverViaTcpLan(
          port: udpPort,
          firstFound: firstFound,
          isCancelled: () => cancelled,
          onFound: recordPeer,
        ),
    ];

    final earlyExit = firstFound.future.then((_) async {
      await Future<void>.delayed(
        const Duration(milliseconds: _earlyExitAfterFoundMs),
      );
      cancelled = true;
    });

    try {
      await Future.any([
        Future.wait(futures),
        earlyExit,
        Future<void>.delayed(Duration(milliseconds: effectiveTimeout)),
      ]);
    } finally {
      cancelled = true;
    }

    final list = found.values.toList()
      ..sort((a, b) => '${a.ip}:${a.port}'.compareTo('${b.ip}:${b.port}'));
    return list;
  }

  static Future<List<PhoneSyncPeer>> discoverViaTcpHosts(
    List<String> hosts,
    int port, {
    int connectTimeoutMs = _tcpArpConnectTimeoutMs,
    int concurrency = _tcpSweepConcurrency,
  }) async {
    if (hosts.isEmpty) return const [];
    final results = <PhoneSyncPeer>[];
    var cursor = 0;

    Future<void> worker() async {
      while (true) {
        final idx = cursor++;
        if (idx >= hosts.length) return;
        final peer = await _probeTcpHost(hosts[idx], port, connectTimeoutMs);
        if (peer != null) results.add(peer);
      }
    }

    final n = hosts.length < concurrency ? hosts.length : concurrency;
    await Future.wait(List.generate(n, (_) => worker()));
    return results;
  }

  static Future<void> _discoverViaTcpLan({
    required int port,
    required Completer<void> firstFound,
    required bool Function() isCancelled,
    required void Function(PhoneSyncPeer) onFound,
  }) async {
    final localIps =
        await TuyaTransport.findAllLocalLanIpv4s(includeEthAndWifiAlias: true);
    if (localIps.isEmpty || isCancelled()) return;
    final localIpSet = localIps.toSet();

    final arpNeighbors =
        TuyaTransport.readArpLanNeighbors(excludeIps: localIpSet);
    final probed = <String>{...localIpSet, ...arpNeighbors};

    if (arpNeighbors.isNotEmpty) {
      final arpPeers = await discoverViaTcpHosts(
        arpNeighbors,
        port,
        connectTimeoutMs: _tcpArpConnectTimeoutMs,
      );
      for (final p in arpPeers) {
        onFound(p);
      }
    }
    if (firstFound.isCompleted || isCancelled()) return;

    await Future.any([
      firstFound.future,
      Future<void>.delayed(const Duration(milliseconds: _tcpSweepHeadstartMs)),
    ]);
    if (firstFound.isCompleted || isCancelled()) return;

    final sweepHosts = <String>[];
    final prefixes = <String>{};
    for (final ip in localIps) {
      final dot = ip.lastIndexOf('.');
      if (dot > 0) prefixes.add(ip.substring(0, dot));
    }
    for (final prefix in prefixes) {
      for (var host = 1; host <= 254; host++) {
        final ip = '$prefix.$host';
        if (!probed.contains(ip)) sweepHosts.add(ip);
      }
    }

    var cursor = 0;
    Future<void> worker() async {
      while (!firstFound.isCompleted && !isCancelled()) {
        final idx = cursor++;
        if (idx >= sweepHosts.length) return;
        final peer = await _probeTcpHost(
          sweepHosts[idx],
          port,
          _tcpSweepConnectTimeoutMs,
        );
        if (peer != null) onFound(peer);
      }
    }

    final n = sweepHosts.length < _tcpSweepConcurrency
        ? sweepHosts.length
        : _tcpSweepConcurrency;
    await Future.wait(List.generate(n, (_) => worker()));
  }

  static Future<PhoneSyncPeer?> _probeTcpHost(
    String ip,
    int port,
    int connectTimeoutMs,
  ) async {
    try {
      final body = await _httpGetText(
        'http://$ip:$port/info',
        _httpInfoReadTimeoutMs,
        connectTimeoutMs: connectTimeoutMs,
      );
      return parseInfoJson(body, fallbackIp: ip, fallbackPort: port);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _discoverViaUdp({
    required int timeoutMs,
    required int udpPort,
    List<InternetAddress>? broadcastTargets,
    required bool Function() isCancelled,
    required void Function(PhoneSyncPeer) onFound,
  }) async {
    final targets = broadcastTargets ?? await _resolveBroadcastTargets();
    if (targets.isEmpty) return;

    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      final probeBytes = utf8.encode(_discoverMagic);

      final sub = sock.listen((event) {
        if (event != RawSocketEvent.read || isCancelled()) return;
        Datagram? dg;
        while ((dg = sock?.receive()) != null) {
          final payload = utf8.decode(dg!.data, allowMalformed: true);
          final peer = parseInfoJson(
            payload,
            fallbackIp: dg.address.address,
            fallbackPort: udpPort,
            allowPortOverride: true,
          );
          if (peer != null) onFound(peer);
        }
      }, onError: (_) {});

      const pulseDelays = [0, 450, 550];
      for (final d in pulseDelays) {
        if (d > 0) {
          await Future<void>.delayed(Duration(milliseconds: d));
        }
        if (isCancelled()) break;
        for (final addr in targets) {
          try {
            sock.send(probeBytes, addr, udpPort);
          } catch (_) {}
        }
      }
      final remaining = (timeoutMs - 1000).clamp(0, timeoutMs);
      if (remaining > 0 && !isCancelled()) {
        await Future<void>.delayed(Duration(milliseconds: remaining));
      }
      await sub.cancel();
    } catch (_) {
    } finally {
      sock?.close();
    }
  }

  static Future<PhoneSyncPeer> probePhone(
    String addressInput, {
    int defaultPort = PhoneSyncServer.defaultPort,
  }) async {
    final parsed = parseHostPort(addressInput, defaultPort: defaultPort);
    if (parsed == null) {
      throw ArgumentError(
        'Adresse invalide (exemple : 192.168.1.42 ou 192.168.1.42:47832).',
      );
    }
    final (host, port) = parsed;
    final body = await _httpGetText(
      'http://$host:$port/info',
      _httpInfoReadTimeoutMs,
    );
    final peer = parseInfoJson(body, fallbackIp: host, fallbackPort: port);
    if (peer == null) {
      throw StateError('L\'hôte $host:$port n\'est pas un serveur VoltLite valide.');
    }
    return peer;
  }

  static Future<String> fetchExportJson(String ip, int port) =>
      _httpGetText('http://$ip:$port/export', _httpExportReadTimeoutMs);

  static ({List<DeviceConfig> devices, VeSyncTokenInfo? vesyncToken})
      parseExportPayload(String rawJson) {
    final trimmed = rawJson.trim();
    if (trimmed.isEmpty) throw StateError('JSON vide.');
    final root = jsonDecode(trimmed);
    List<dynamic> list;
    VeSyncTokenInfo? vesyncToken;
    if (root is List) {
      list = root;
    } else if (root is Map && root['devices'] is List) {
      list = root['devices'] as List;
      final rawToken = root['vesyncToken'];
      if (rawToken is Map) {
        final candidate =
            VeSyncTokenInfo.fromJson(Map<String, dynamic>.from(rawToken));
        if (candidate.isValid) vesyncToken = candidate;
      }
    } else if (root is Map) {
      throw StateError('Champ « devices » manquant dans le JSON.');
    } else {
      throw StateError('Format JSON non reconnu.');
    }
    final decoded = list
        .whereType<Map>()
        .map((m) => DeviceConfig.fromJson(Map<String, dynamic>.from(m)))
        .where(
          (d) =>
              d.id.trim().isNotEmpty ||
              d.deviceId.trim().isNotEmpty ||
              d.vesyncCid.trim().isNotEmpty,
        )
        .toList();
    if (decoded.isEmpty && vesyncToken == null) {
      throw StateError('Aucun appareil trouvé dans les données synchronisées.');
    }
    return (devices: decoded, vesyncToken: vesyncToken);
  }

  static List<DeviceConfig> parseExportedDevices(String rawJson) =>
      parseExportPayload(rawJson).devices;

  static (String host, int port)? parseHostPort(
    String rawInput, {
    int defaultPort = PhoneSyncServer.defaultPort,
  }) {
    var cleaned = rawInput.trim();
    if (cleaned.startsWith('http://')) cleaned = cleaned.substring(7);
    if (cleaned.startsWith('https://')) cleaned = cleaned.substring(8);
    final slashIdx = cleaned.indexOf('/');
    if (slashIdx >= 0) cleaned = cleaned.substring(0, slashIdx);
    cleaned = cleaned.trim();
    if (cleaned.isEmpty) return null;

    final colonIdx = cleaned.lastIndexOf(':');
    String host;
    int port;
    if (colonIdx > 0 && cleaned.indexOf(':') == colonIdx) {
      host = cleaned.substring(0, colonIdx).trim();
      final p = int.tryParse(cleaned.substring(colonIdx + 1).trim());
      if (p == null) return null;
      port = p;
    } else {
      host = cleaned;
      port = defaultPort;
    }
    if (host.isEmpty || port < 1 || port > 65535) return null;
    if (RegExp(r'\s').hasMatch(host)) return null;
    return (host, port);
  }

  static PhoneSyncPeer? parseInfoJson(
    String payload, {
    required String fallbackIp,
    required int fallbackPort,
    bool allowPortOverride = false,
  }) {
    try {
      final obj = jsonDecode(payload);
      if (obj is! Map || obj['app'] != 'VoltLite') return null;
      final ip = fallbackIp.trim();
      if (ip.isEmpty) return null;
      if (!TuyaTransport.isPrivateLanIp(ip) && ip != '127.0.0.1') return null;
      final portRaw = (obj['port'] as num?)?.toInt();
      final port = (allowPortOverride &&
              portRaw != null &&
              portRaw >= 1 &&
              portRaw <= 65535)
          ? portRaw
          : fallbackPort;
      if (port < 1 || port > 65535) return null;
      final count = ((obj['deviceCount'] as num?)?.toInt() ?? 0).clamp(0, 99999);
      final rawNames = obj['names'];
      final names = rawNames is List
          ? rawNames
              .map((e) => e?.toString().trim() ?? '')
              .where((s) => s.isNotEmpty)
              .toList()
          : const <String>[];
      return PhoneSyncPeer(ip: ip, port: port, deviceCount: count, names: names);
    } catch (_) {
      return null;
    }
  }

  static Future<List<InternetAddress>> _resolveBroadcastTargets() async {
    final targets = <String, InternetAddress>{};
    final localIps =
        await TuyaTransport.findAllLocalLanIpv4s(includeEthAndWifiAlias: true);
    for (final ip in localIps) {
      final dot = ip.lastIndexOf('.');
      if (dot > 0) {
        final bcast = '${ip.substring(0, dot)}.255';
        final addr = InternetAddress.tryParse(bcast);
        if (addr != null) targets[bcast] = addr;
      }
    }
    final global = InternetAddress.tryParse('255.255.255.255');
    if (global != null) targets['255.255.255.255'] = global;
    return targets.values.toList();
  }

  static Future<String> _httpGetText(
    String urlStr,
    int readTimeoutMs, {
    int connectTimeoutMs = _httpConnectTimeoutMs,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: connectTimeoutMs);
    try {
      final req = await client
          .getUrl(Uri.parse(urlStr))
          .timeout(Duration(milliseconds: connectTimeoutMs));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.headers.set(HttpHeaders.connectionHeader, 'close');
      final resp =
          await req.close().timeout(Duration(milliseconds: readTimeoutMs));
      if (resp.statusCode < 200 || resp.statusCode > 299) {
        throw StateError('Réponse HTTP ${resp.statusCode} depuis le téléphone.');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk
          in resp.timeout(Duration(milliseconds: readTimeoutMs))) {
        builder.add(chunk);
        if (builder.length > _maxExportBytes) {
          throw StateError('Réponse trop volumineuse.');
        }
      }
      return utf8.decode(builder.toBytes());
    } finally {
      client.close(force: true);
    }
  }
}
