import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/protocol/phone_sync_client.dart';
import 'package:voltlite/protocol/phone_sync_server.dart';
import 'package:voltlite/protocol/smart_life_importer.dart';
import 'package:voltlite/protocol/tuya_cloud_importer.dart';
import 'package:voltlite/protocol/tuya_json_codec.dart';
import 'package:voltlite/protocol/tuya_transport.dart';
import 'package:voltlite/protocol/tuya_wifi_provisioner.dart';

void main() {
  group('TuyaTransport', () {
    test('isPrivateLanIp validates RFC1918 ranges', () {
      expect(TuyaTransport.isPrivateLanIp('192.168.1.12'), isTrue);
      expect(TuyaTransport.isPrivateLanIp('10.0.0.1'), isTrue);
      expect(TuyaTransport.isPrivateLanIp('172.16.0.1'), isTrue);
      expect(TuyaTransport.isPrivateLanIp('172.31.255.254'), isTrue);
      expect(TuyaTransport.isPrivateLanIp('172.15.0.1'), isFalse);
      expect(TuyaTransport.isPrivateLanIp('172.32.0.1'), isFalse);
      expect(TuyaTransport.isPrivateLanIp('8.8.8.8'), isFalse);
      expect(TuyaTransport.isPrivateLanIp(''), isFalse);
      expect(TuyaTransport.isPrivateLanIp('192.168.1.999'), isFalse);
      expect(TuyaTransport.isPrivateLanIp('10.0.0.abc'), isFalse);
      expect(TuyaTransport.isPrivateLanIp('192.168.1'), isFalse);
      expect(TuyaTransport.isPrivateLanIp('10.1.2.3.4'), isFalse);
    });

    test('isIgnoredInterfaceName filters VPN, Docker, cellular interfaces', () {
      expect(TuyaTransport.isIgnoredInterfaceName('tun0'), isTrue);
      expect(TuyaTransport.isIgnoredInterfaceName('wg0'), isTrue);
      expect(TuyaTransport.isIgnoredInterfaceName('docker0'), isTrue);
      expect(TuyaTransport.isIgnoredInterfaceName('tailscale0'), isTrue);
      expect(TuyaTransport.isIgnoredInterfaceName('rmnet_data0'), isTrue);
      expect(TuyaTransport.isIgnoredInterfaceName('wlan0'), isFalse);
      expect(TuyaTransport.isIgnoredInterfaceName('enp3s0'), isFalse);
    });

    test('parseArpTable skips header, incomplete 0x0, and excluded IPs', () {
      const sample = '''
IP address       HW type     Flags       HW address            Mask     Device
192.168.1.1      0x1         0x2         aa:bb:cc:dd:ee:01     *        wlan0
192.168.1.12     0x1         0x2         aa:bb:cc:dd:ee:02     *        wlan0
192.168.1.50     0x1         0x0         00:00:00:00:00:00     *        wlan0
192.168.1.99     0x1         0x2         aa:bb:cc:dd:ee:03     *        wlan0
8.8.8.8          0x1         0x2         aa:bb:cc:dd:ee:04     *        wlan0
''';
      final parsed = TuyaTransport.parseArpTable(
        sample,
        excludeIps: {'192.168.1.99'},
      );
      expect(parsed, ['192.168.1.1', '192.168.1.12']);
    });
  });

  group('PhoneSyncServer & PhoneSyncClient', () {
    test('parseHostPort handles bare IP, host:port, URLs, and rejects invalid', () {
      expect(
        PhoneSyncClient.parseHostPort('192.168.1.42'),
        ('192.168.1.42', PhoneSyncServer.defaultPort),
      );
      expect(
        PhoneSyncClient.parseHostPort('http://192.168.1.42:47832/info'),
        ('192.168.1.42', 47832),
      );
      expect(PhoneSyncClient.parseHostPort(''), isNull);
      expect(PhoneSyncClient.parseHostPort('192.168.1.42:99999'), isNull);
      expect(PhoneSyncClient.parseHostPort('bad host:47832'), isNull);
    });

    test('end-to-end loopback HTTP /info, /export, and UDP discovery', () async {
      var syncedCalled = false;
      const sampleDevice = DeviceConfig(
        id: 'dev-1',
        name: 'Prise Salon',
        room: 'Salon',
        type: DeviceType.smartPlug,
        ip: '192.168.1.25',
        deviceId: 'dev-1',
        localKey: '0123456789abcdef',
      );
      final exportPayload = jsonEncode({
        'devices': [sampleDevice.toJson()],
      });

      final server = PhoneSyncServer(
        infoProvider: () => (1, ['Prise Salon']),
        jsonProvider: () => exportPayload,
        onSynced: () => syncedCalled = true,
      );
      final session = await server.start(
        preferredPort: 0,
        udpPort: 0,
        ipOverride: '127.0.0.1',
      );
      expect(session, isNotNull);
      addTearDown(server.stop);

      final peer = await PhoneSyncClient.probePhone(
        '${session!.ip}:${session.port}',
      );
      expect(peer.deviceCount, 1);
      expect(peer.names, ['Prise Salon']);

      final fetchedJson =
          await PhoneSyncClient.fetchExportJson(session.ip, session.port);
      final imported = PhoneSyncClient.parseExportedDevices(fetchedJson);
      expect(imported, [sampleDevice]);
      expect(syncedCalled, isTrue);

      final udpPort = server.currentUdpPort;
      expect(udpPort, isNotNull);
      final discovered = await PhoneSyncClient.discoverPhones(
        timeoutMs: 1200,
        udpPort: udpPort!,
        broadcastTargets: [InternetAddress.loopbackIPv4],
        enableTcpLanScan: false,
      );
      expect(discovered.length, 1);
      expect(discovered.first.port, session.port);
    });

    test('parseInfoJson prevents SSRF/host spoofing and rejects public IPs', () {
      final spoofedPayload = jsonEncode({
        'app': 'VoltLite',
        'ip': '169.254.169.254',
        'port': 80,
        'deviceCount': 2,
        'names': ['A'],
      });
      final peer = PhoneSyncClient.parseInfoJson(
        spoofedPayload,
        fallbackIp: '192.168.1.50',
        fallbackPort: 47832,
      );
      expect(peer, isNotNull);
      expect(peer!.ip, '192.168.1.50');
      expect(peer.port, 47832);

      expect(
        PhoneSyncClient.parseInfoJson(
          spoofedPayload,
          fallbackIp: '8.8.8.8',
          fallbackPort: 47832,
        ),
        isNull,
      );
    });
  });

  group('SmartLifeImporter & TuyaCloudImporter', () {
    test('SmartLife secret, AES-GCM roundtrip, and restfulSign', () {
      const rid = '550e8400-e29b-41d4-a716-446655440000';
      const hashKey = '0123456789abcdef0123456789abcdef';
      final secret = SmartLifeImporter.generateSecret(rid, hashKey);
      expect(secret.length, 16);

      const plain = '{"homeId":"12345"}';
      final enc = SmartLifeImporter.aesGcmEncrypt(plain, secret);
      // Reconstruct the single combined base64 payload format expected by decrypt
      // (encrypt concatenates base64(nonce) + base64(cipher), server sends base64(nonce + cipher))
      expect(enc.length, greaterThan(16));

      final combinedBytes = Uint8List.fromList([
        ...base64Decode(enc.substring(0, 16)),
        ...base64Decode(enc.substring(16)),
      ]);
      final dec = SmartLifeImporter.aesGcmDecrypt(
        base64Encode(combinedBytes),
        secret,
      );
      expect(dec, plain);

      final sig = SmartLifeImporter.restfulSign(
        hashKey,
        'queryEnc',
        'bodyEnc',
        {
          'X-appKey': SmartLifeImporter.clientId,
          'X-requestId': rid,
          'X-sid': '',
          'X-time': '1700000000000',
          'X-token': 'tok123',
        },
      );
      expect(sig.length, 64);
    });

    test('parseChannelsFromStatus, mapCategoryToDeviceType, and region', () {
      final channels = SmartLifeImporter.parseChannelsFromStatus([
        {'code': 'switch_2', 'value': false},
        {'code': 'switch_1', 'value': true},
        {'code': 'switch_3', 'value': false},
      ]);
      expect(channels.map((c) => c.dpId).toList(), [1, 2, 3]);
      expect(channels.first.name, 'Principal');

      expect(
        SmartLifeImporter.mapCategoryToDeviceType('cl', []),
        DeviceType.rollerShutter,
      );
      expect(
        SmartLifeImporter.mapCategoryToDeviceType('cz', [1, 2, 3]),
        DeviceType.powerStrip,
      );
      expect(
        SmartLifeImporter.mapCategoryToDeviceType('kg', [1]),
        DeviceType.wallSwitch,
      );
      expect(
        SmartLifeImporter.inferRegionFromEndpoint('https://openapi.tuyaeu.com'),
        'EU',
      );
      expect(
        SmartLifeImporter.inferRegionFromEndpoint('https://openapi.tuyaus.com'),
        'AZ',
      );

      final parsed = SmartLifeImporter.parsePairingTokenResult(
        {'token': 'abc', 'secret': 'xyz', 'region': 'EU'},
        homeId: 42,
        fallbackRegion: 'EU',
      );
      expect(parsed?.compositeToken, 'EUabcxyz');
    });

    test('TuyaCloudImporter signature and response parsing', () {
      final signStr = TuyaCloudImporter.buildSignString(
        'GET',
        '/v1.0/token?grant_type=1',
      );
      expect(signStr, startsWith('GET\ne3b0c44298fc1c149afbf4c8996fb92427'));

      final sig = TuyaCloudImporter.computeSignature(
        accessId: 'acc',
        accessSecret: 'sec',
        timestampMs: '1700000000000',
        method: 'GET',
        pathWithQuery: '/v1.0/token?grant_type=1',
      );
      expect(sig.length, 64);
      expect(sig, equals(sig.toUpperCase()));

      final dev = TuyaCloudImporter.parseDeviceInfoResponse(
        'dev42',
        jsonEncode({
          'success': true,
          'result': {
            'name': 'Multiprise Bureau',
            'local_key': '0123456789abcdef',
            'category': 'pc',
            'status': [
              {'code': 'switch_1', 'value': true},
              {'code': 'switch_2', 'value': false},
            ],
          },
        }),
      );
      expect(dev.name, 'Multiprise Bureau');
      expect(dev.localKey, '0123456789abcdef');
      expect(dev.channels.length, 2);
    });
  });

  group('TuyaJsonCodec error translation', () {
    test('requireApiSuccess throws TuyaApiException with French messages',
        () {
      // Success path returns the decoded map.
      final ok = TuyaJsonCodec.requireApiSuccess(
        '{"success":true,"result":{"token":"abc"}}',
        'fallback',
      );
      expect(ok['result'], isA<Map>());

      // Empty body -> TuyaApiException carrying the fallback message.
      expect(
        () => TuyaJsonCodec.requireApiSuccess('   ', 'Erreur par défaut'),
        throwsA(
          isA<TuyaApiException>().having(
            (e) => e.message,
            'message',
            'Erreur par défaut',
          ),
        ),
      );

      // Non JSON body -> TuyaApiException, never a raw FormatException.
      expect(
        () => TuyaJsonCodec.requireApiSuccess('<html>oops</html>', 'fallback'),
        throwsA(isA<TuyaApiException>()),
      );

      // JSON that is not a map -> TuyaApiException.
      expect(
        () => TuyaJsonCodec.requireApiSuccess('[1,2,3]', 'fallback'),
        throwsA(isA<TuyaApiException>()),
      );

      // success != true -> TuyaApiException with a translated French message.
      expect(
        () => TuyaJsonCodec.requireApiSuccess(
          '{"success":false,"code":"USERCODE_INCORRECT","msg":"user code incorrect"}',
          'fallback',
        ),
        throwsA(
          isA<TuyaApiException>()
              .having((e) => e.code, 'code', 'USERCODE_INCORRECT')
              .having(
                (e) => e.message,
                'message',
                contains('Code utilisateur invalide'),
              ),
        ),
      );
    });

    test('TuyaApiException never exposes a "Bad state:" prefix', () {
      final ex = TuyaApiException('Code utilisateur invalide.');
      expect(ex.toString(), 'Code utilisateur invalide.');
      expect(ex.toString(), isNot(contains('Bad state')));
      expect(ex.toString(), isNot(contains('Bad state: ')));
      // It is still a StateError so existing catch blocks keep working.
      expect(ex, isA<StateError>());
    });

    test('translateApiError maps known codes to French guidance', () {
      expect(
        TuyaJsonCodec.translateApiError(
          code: 'USERCODE_INCORRECT',
          rawMessage: 'user code incorrect',
          fallback: 'fallback',
        ),
        contains('Code utilisateur invalide'),
      );
      expect(
        TuyaJsonCodec.translateApiError(
          code: 'QRCODE_EXPIRED',
          rawMessage: '',
          fallback: 'fallback',
        ),
        contains('a expiré'),
      );
      expect(
        TuyaJsonCodec.translateApiError(
          code: '1010',
          rawMessage: 'token invalid',
          fallback: 'fallback',
        ),
        contains('Session Smart Life expirée'),
      );
      expect(
        TuyaJsonCodec.translateApiError(
          code: '1004',
          rawMessage: 'sign invalid',
          fallback: 'fallback',
        ),
        contains('Signature refusée'),
      );
      expect(
        TuyaJsonCodec.translateApiError(
          code: '1106',
          rawMessage: 'permission deny',
          fallback: 'fallback',
        ),
        contains('Accès refusé'),
      );
      // Unknown code with a raw message keeps the raw message.
      expect(
        TuyaJsonCodec.translateApiError(
          code: 'WHATEVER',
          rawMessage: 'raw server text',
          fallback: 'fallback',
        ),
        'raw server text',
      );
      // Unknown code without a raw message falls back.
      expect(
        TuyaJsonCodec.translateApiError(
          code: 'WHATEVER',
          rawMessage: '',
          fallback: 'fallback',
        ),
        'fallback',
      );
    });
  });

  group('SmartLifeImporter QR login', () {
    test('sanitizeUserCode strips all whitespace', () {
      expect(SmartLifeImporter.sanitizeUserCode('  a b\tc\nd  '), 'abcd');
      expect(SmartLifeImporter.sanitizeUserCode(''), '');
      expect(SmartLifeImporter.sanitizeUserCode('   '), '');
      expect(SmartLifeImporter.sanitizeUserCode('abc123'), 'abc123');
    });

    test('QrLoginPollResult exposes status, token and error fields', () {
      const pending = QrLoginPollResult(status: QrPollStatus.pending);
      expect(pending.status, QrPollStatus.pending);
      expect(pending.tokenInfo, isNull);
      expect(pending.errorCode, '');
      expect(pending.errorMessage, isNull);

      const failed = QrLoginPollResult(
        status: QrPollStatus.failed,
        errorCode: 'USERCODE_INCORRECT',
        errorMessage: 'Code utilisateur invalide.',
      );
      expect(failed.status, QrPollStatus.failed);
      expect(failed.errorCode, 'USERCODE_INCORRECT');
      expect(failed.errorMessage, 'Code utilisateur invalide.');

      const token = SmartLifeTokenInfo(
        endpoint: 'https://apigw.iotbing.com',
        uid: 'u1',
        accessToken: 'at',
        refreshToken: 'rt',
        expireTimeMs: 123,
      );
      final authorized = QrLoginPollResult(
        status: QrPollStatus.authorized,
        tokenInfo: token,
      );
      expect(authorized.status, QrPollStatus.authorized);
      expect(authorized.tokenInfo, token);
    });

    test('requestQrToken rejects an empty user code with a French error',
        () async {
      await expectLater(
        SmartLifeImporter.requestQrToken('   '),
        throwsA(
          isA<TuyaApiException>().having(
            (e) => e.message,
            'message',
            contains('Veuillez saisir votre Code utilisateur'),
          ),
        ),
      );
    });
  });

  group('TuyaWifiProvisioner', () {
    test('AP packet format and ACK detection', () {
      final pkt = TuyaWifiProvisioner.buildApConfigPacket(
        ssid: 'HomeWifi',
        password: 'pass"123',
        token: 'EU1234',
        seqNo: 7,
      );
      expect(TuyaWifiProvisioner.isApAckPacket(pkt), isTrue);
      expect(
        TuyaWifiProvisioner.isApAckPacket(Uint8List.fromList([1, 2, 3])),
        isFalse,
      );
      expect(
        TuyaWifiProvisioner.buildApConfigJson('A', 'B"C', 'T'),
        '{"ssid":"A","passwd":"B\\"C","token":"T"}',
      );
    });

    test('EZ payload, CRC8, packet lengths, and state machine', () {
      expect(
        TuyaWifiProvisioner.crc8(Uint8List.fromList([0x01, 0x02, 0x03])),
        isA<int>(),
      );
      final raw = TuyaWifiProvisioner.buildEzPayloadBytes('MyWifi', 'pwd', 'tok');
      expect(raw.first, 3); // passwd length
      final lengths =
          TuyaWifiProvisioner.buildEzPacketLengths('MyWifi', 'pwd', 'tok');
      expect(lengths.take(4).toList(), TuyaWifiProvisioner.ezPreambleLengths);
      expect(lengths.length, greaterThan(10));

      expect(
        TuyaWifiProvisioner.nextPhase(
          PairingPhase.idle,
          PairingEvent.startToken,
        ),
        PairingPhase.preparingToken,
      );
      expect(
        TuyaWifiProvisioner.nextPhase(
          PairingPhase.sendingWifi,
          PairingEvent.wifiSentOrAcked,
        ),
        PairingPhase.waitingForActivation,
      );
      expect(
        TuyaWifiProvisioner.detectDeviceApGatewayFromList(['192.168.176.2']),
        '192.168.176.1',
      );
      expect(
        TuyaWifiProvisioner.detectDeviceApGatewayFromList(['192.168.1.10']),
        isNull,
      );
    });
  });
}
