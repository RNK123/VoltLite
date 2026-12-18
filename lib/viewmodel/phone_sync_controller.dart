import 'dart:async';

import 'package:flutter/foundation.dart';

import '../protocol/phone_sync_server.dart';

class PhoneSyncController {
  PhoneSyncController({required this.acquireMulticastLock});

  final Future<void Function()> Function() acquireMulticastLock;

  final ValueNotifier<PhoneSyncSession?> session = ValueNotifier(null);
  final ValueNotifier<String?> error = ValueNotifier(null);

  PhoneSyncServer? _server;
  int _generation = 0;

  bool get isActive => session.value != null;

  Future<void> start({
    required (int count, List<String> names) Function() infoProvider,
    required String Function() jsonProvider,
  }) async {
    final gen = ++_generation;
    final previous = _server;
    _server = null;
    error.value = null;

    await previous?.stop();
    if (gen != _generation) return;

    final next = PhoneSyncServer(
      infoProvider: infoProvider,
      jsonProvider: jsonProvider,
      onSynced: () {
        final cur = session.value;
        if (cur != null) session.value = cur.copyWith(synced: true);
      },
      acquireMulticastLock: acquireMulticastLock,
    );
    final started = await next.start();
    if (gen != _generation) {
      await next.stop();
      return;
    }
    if (started != null) {
      _server = next;
      session.value = started;
    } else {
      await next.stop();
      session.value = null;
      error.value =
          'Impossible de démarrer le serveur Wi-Fi local. Vérifiez que le Wi-Fi est activé (et que le VPN autorise le réseau local).';
    }
  }

  Future<void> stop() async {
    _generation++;
    final prev = _server;
    _server = null;
    session.value = null;
    error.value = null;
    await prev?.stop();
  }
}
