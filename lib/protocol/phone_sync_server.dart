import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'tuya_transport.dart';

@immutable
class PhoneSyncSession {
  const PhoneSyncSession({
    required this.ip,
    required this.port,
    this.synced = false,
  });

  final String ip;
  final int port;
  final bool synced;

  PhoneSyncSession copyWith({String? ip, int? port, bool? synced}) =>
      PhoneSyncSession(
        ip: ip ?? this.ip,
        port: port ?? this.port,
        synced: synced ?? this.synced,
      );
}

class PhoneSyncServer {
  PhoneSyncServer({
    required this.infoProvider,
    required this.jsonProvider,
    this.onSynced,
    this.acquireMulticastLock,
  });

  static const int defaultPort = 47832;
  static const String _discoverMagic = 'VOLTLITE_DISCOVER';

  final (int count, List<String> names) Function() infoProvider;
  final String Function() jsonProvider;
  final void Function()? onSynced;
  final Future<void Function()> Function()? acquireMulticastLock;

  HttpServer? _httpServer;
  RawDatagramSocket? _udpSocket;
  void Function()? _releaseLock;
  bool _running = false;

  int? get currentUdpPort => _udpSocket?.port;

  Future<PhoneSyncSession?> start({
    int preferredPort = defaultPort,
    int? udpPort = defaultPort,
    String? ipOverride,
  }) async {
    await stop();
    final ip = ipOverride ??
        await TuyaTransport.findLocalLanIpv4(includeEthAndWifiAlias: true);
    if (ip == null || ip.isEmpty) return null;

    try {
      HttpServer server;
      try {
        server = await HttpServer.bind(
          InternetAddress.anyIPv4,
          preferredPort,
          shared: true,
        );
      } catch (_) {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
      _httpServer = server;
      _running = true;

      server.listen(
        _handleHttpRequest,
        onError: (_) {},
      );

      if (udpPort != null) {
        await _startUdpResponder(udpPort, ip, server.port);
      }

      return PhoneSyncSession(ip: ip, port: server.port);
    } catch (_) {
      await stop();
      return null;
    }
  }

  Future<void> stop() async {
    _running = false;
    final http = _httpServer;
    _httpServer = null;
    try {
      await http?.close(force: true);
    } catch (_) {}

    final udp = _udpSocket;
    _udpSocket = null;
    try {
      udp?.close();
    } catch (_) {}

    final release = _releaseLock;
    _releaseLock = null;
    try {
      release?.call();
    } catch (_) {}
  }

  Future<void> _startUdpResponder(int udpPort, String ip, int tcpPort) async {
    try {
      if (acquireMulticastLock != null) {
        _releaseLock = await acquireMulticastLock!();
      }
      final udp = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        udpPort,
        reuseAddress: true,
        reusePort: !Platform.isWindows,
      );
      udp.broadcastEnabled = true;
      _udpSocket = udp;
      udp.listen((event) {
        if (event != RawSocketEvent.read || !_running) return;
        Datagram? dg;
        while ((dg = udp.receive()) != null) {
          final msg = utf8.decode(dg!.data, allowMalformed: true).trim();
          if (msg == _discoverMagic) {
            try {
              final (count, names) = infoProvider();
              final reply = _buildInfoJson(count, names, ip: ip, port: tcpPort);
              udp.send(utf8.encode(reply), dg.address, dg.port);
            } catch (_) {}
          }
        }
      }, onError: (_) {});
    } catch (_) {
      try {
        _udpSocket?.close();
      } catch (_) {}
      _udpSocket = null;
      try {
        _releaseLock?.call();
      } catch (_) {}
      _releaseLock = null;
    }
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    try {
      final response = request.response;
      response.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/json; charset=utf-8',
      );
      response.headers.set(HttpHeaders.connectionHeader, 'close');

      if (request.method != 'GET') {
        response.statusCode = HttpStatus.methodNotAllowed;
        response.write('{"error":"Method not allowed"}');
        await response.close();
        return;
      }

      switch (request.uri.path) {
        case '/info':
          final (count, names) = infoProvider();
          response.statusCode = HttpStatus.ok;
          response.write(_buildInfoJson(count, names));
          await response.close();
        case '/export':
          response.statusCode = HttpStatus.ok;
          response.write(jsonProvider());
          await response.close();
          onSynced?.call();
        default:
          response.statusCode = HttpStatus.notFound;
          response.write('{"error":"Not found"}');
          await response.close();
      }
    } catch (_) {}
  }

  static String _buildInfoJson(
    int count,
    List<String> names, {
    String? ip,
    int? port,
  }) =>
      jsonEncode({
        'app': 'VoltLite',
        if (ip != null) 'ip': ip,
        if (port != null) 'port': port,
        'deviceCount': count,
        'names': names,
      });
}
