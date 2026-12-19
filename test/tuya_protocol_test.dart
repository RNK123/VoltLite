import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voltlite/model/device_models.dart';
import 'package:voltlite/protocol/device_state_reducer.dart';
import 'package:voltlite/protocol/tuya_crypto.dart';
import 'package:voltlite/protocol/tuya_json_codec.dart';
import 'package:voltlite/protocol/tuya_lan_discovery.dart';
import 'package:voltlite/protocol/tuya_packet.dart';

void main() {
  final testKey = Uint8List.fromList(utf8.encode('0123456789abcdef'));

  group('TuyaCrypto', () {
    test('AES-128-ECB roundtrip', () {
      final plain = Uint8List.fromList(utf8.encode('{"dps":{"1":true}}'));
      final enc = TuyaCrypto.aesEcbEncrypt(plain, testKey);
      expect(enc.length % 16, 0);
      final dec = TuyaCrypto.aesEcbDecrypt(enc, testKey);
      expect(dec, plain);
    });

    test('AES-128-GCM roundtrip and tamper rejection', () {
      final plain = Uint8List.fromList(utf8.encode('hello-tuya-gcm'));
      final iv = Uint8List.fromList(List.generate(12, (i) => i + 1));
      final aad = Uint8List.fromList(utf8.encode('header-aad'));
      final ct = TuyaCrypto.aesGcmEncrypt(plain, testKey, iv, aad: aad);
      final dec = TuyaCrypto.aesGcmDecrypt(ct, testKey, iv, aad: aad);
      expect(dec, plain);

      final tampered = Uint8List.fromList(ct);
      tampered[tampered.length - 1] ^= 0xFF;
      expect(
        () => TuyaCrypto.aesGcmDecrypt(tampered, testKey, iv, aad: aad),
        throwsA(anything),
      );
    });

    test('CRC32 matches IEEE 802.3 vector and constantTimeEquals works', () {
      final check = Uint8List.fromList(utf8.encode('123456789'));
      expect(TuyaCrypto.crc32(check), 0xCBF43926);

      final a = Uint8List.fromList([1, 2, 3, 4]);
      final b = Uint8List.fromList([1, 2, 3, 4]);
      final c = Uint8List.fromList([1, 2, 3, 5]);
      expect(TuyaCrypto.constantTimeEquals(a, 0, b, 0, 4), isTrue);
      expect(TuyaCrypto.constantTimeEquals(a, 0, c, 0, 4), isFalse);
    });
  });

  group('TuyaPacket v3.1 / v3.3 / v3.4', () {
    Uint8List toResponseFrame(
      Uint8List encoded,
      Uint8List key,
      TuyaProtocolVersion version,
    ) {
      // Insert 4-byte returnCode=0 after header and recompute trailer
      final trailerSize = version == TuyaProtocolVersion.v34 ? 32 : 4;
      final oldBodyEnd = encoded.length - trailerSize - 4;
      final body = encoded.sublist(TuyaPacket.headerSize, oldBodyEnd);
      final newBodyLen = 4 + body.length;
      final withoutFooter = TuyaPacket.headerSize + newBodyLen;
      final out = Uint8List(withoutFooter + trailerSize + 4);
      out.setRange(0, TuyaPacket.headerSize, encoded);
      TuyaPacket.writeIntBE(
        out,
        TuyaPacket.lengthFieldOffset,
        newBodyLen + trailerSize + 4,
      );
      TuyaPacket.writeIntBE(out, TuyaPacket.headerSize, 0);
      out.setRange(
        TuyaPacket.headerSize + 4,
        TuyaPacket.headerSize + 4 + body.length,
        body,
      );
      if (version == TuyaProtocolVersion.v34) {
        final mac = TuyaCrypto.hmacSha256(
          out,
          key,
          offset: 0,
          length: withoutFooter,
        );
        out.setRange(withoutFooter, withoutFooter + 32, mac);
        TuyaPacket.writeIntBE(out, withoutFooter + 32, TuyaPacket.suffix);
      } else {
        final crc = TuyaCrypto.crc32(out, offset: 0, length: withoutFooter);
        TuyaPacket.writeIntBE(out, withoutFooter, crc);
        TuyaPacket.writeIntBE(out, withoutFooter + 4, TuyaPacket.suffix);
      }
      return out;
    }

    test('v3.1 control and query encode/decode roundtrip', () {
      const jsonPayload = '{"devId":"abc","dps":{"1":true}}';
      final ctrl = TuyaPacket.encodeV31(
        1,
        TuyaPacket.cmdControl,
        Uint8List.fromList(utf8.encode(jsonPayload)),
        testKey,
      );
      final resp = toResponseFrame(ctrl, testKey, TuyaProtocolVersion.v31);
      final decoded =
          TuyaPacket.decode(resp, testKey, TuyaProtocolVersion.v31);
      expect(decoded.seqNo, 1);
      expect(decoded.cmd, TuyaPacket.cmdControl);
      expect(decoded.returnCode, 0);
      expect(decoded.jsonText, jsonPayload);

      final query = TuyaPacket.encodeV31(
        2,
        TuyaPacket.cmdDpQuery,
        Uint8List.fromList(utf8.encode('{"gwId":"abc","devId":"abc"}')),
        testKey,
      );
      final qResp = toResponseFrame(query, testKey, TuyaProtocolVersion.v31);
      final qDecoded =
          TuyaPacket.decode(qResp, testKey, TuyaProtocolVersion.v31);
      expect(qDecoded.jsonText, '{"gwId":"abc","devId":"abc"}');
    });

    test('v3.3 encode/decode roundtrip and invalid CRC rejection', () {
      const jsonPayload = '{"devId":"dev33","dps":{"1":false,"19":125}}';
      final frame = TuyaPacket.encodeV33(
        5,
        TuyaPacket.cmdControl,
        Uint8List.fromList(utf8.encode(jsonPayload)),
        testKey,
      );
      final resp = toResponseFrame(frame, testKey, TuyaProtocolVersion.v33);
      final decoded =
          TuyaPacket.decode(resp, testKey, TuyaProtocolVersion.v33);
      expect(decoded.jsonText, jsonPayload);
      expect(TuyaPacket.parseDpsFromJson(decoded.jsonText!), {1: false, 19: 125});

      final badCrc = Uint8List.fromList(resp);
      badCrc[badCrc.length - 6] ^= 0x01;
      expect(
        () => TuyaPacket.decode(badCrc, testKey, TuyaProtocolVersion.v33),
        throwsArgumentError,
      );
    });

    test('v3.4 encode/decode roundtrip and invalid HMAC rejection', () {
      const jsonPayload = '{"protocol":5,"t":1700000,"data":{"dps":{"1":true}}}';
      final frame = TuyaPacket.encodeV34(
        9,
        TuyaPacket.cmdControlNew,
        Uint8List.fromList(utf8.encode(jsonPayload)),
        testKey,
      );
      final resp = toResponseFrame(frame, testKey, TuyaProtocolVersion.v34);
      final decoded =
          TuyaPacket.decode(resp, testKey, TuyaProtocolVersion.v34);
      expect(decoded.seqNo, 9);
      expect(decoded.jsonText, jsonPayload);
      expect(TuyaPacket.parseDpsFromJson(decoded.jsonText!), {1: true});

      final badMac = Uint8List.fromList(resp);
      badMac[badMac.length - 10] ^= 0x80;
      expect(
        () => TuyaPacket.decode(badMac, testKey, TuyaProtocolVersion.v34),
        throwsArgumentError,
      );
    });

    test('extractCompleteFrame skips leading garbage and preserves remainder',
        () {
      final frame = TuyaPacket.encodeV33(
        3,
        TuyaPacket.cmdHeartBeat,
        Uint8List(0),
        testKey,
      );
      final combined = Uint8List.fromList([0xDE, 0xAD, ...frame, 0x00, 0x00]);
      final extracted = TuyaPacket.extractCompleteFrame(combined);
      expect(extracted, isNotNull);
      expect(extracted!.frame, frame);
      expect(extracted.remaining, Uint8List.fromList([0x00, 0x00]));
    });

    test('surfaces decryption failure and handles overlapping prefixes', () {
      const jsonPayload = '{"devId":"dev33","dps":{"1":true}}';
      final frame = TuyaPacket.encodeV33(
        7,
        TuyaPacket.cmdControl,
        utf8.encode(jsonPayload),
        testKey,
      );
      final resp = toResponseFrame(frame, testKey, TuyaProtocolVersion.v33);
      final wrongKey = utf8.encode('fedcba9876543210');
      final decoded =
          TuyaPacket.decode(resp, wrongKey, TuyaProtocolVersion.v33);
      expect(decoded.decryptionFailed, isTrue);
      expect(decoded.jsonText, isNull);

      final hb = TuyaPacket.encodeV33(
        4,
        TuyaPacket.cmdHeartBeat,
        Uint8List(0),
        testKey,
      );
      final overlapped = Uint8List.fromList([0x00, 0x00, ...hb]);
      final bounds =
          TuyaPacket.findCompleteFrameBounds(overlapped, overlapped.length);
      expect(bounds, isNotNull);
      expect(bounds!.start, 2);
      expect(bounds.length, hb.length);
    });
  });

  group('TuyaJsonCodec, TuyaLanDiscovery & DeviceStateReducer', () {
    test('TuyaJsonCodec builds v3.3 and v3.4 control JSON', () {
      final v33 = TuyaJsonCodec.buildControlJson(
        'dev1',
        {'1': true},
        100,
        isV34: false,
      );
      expect(jsonDecode(v33)['devId'], 'dev1');
      final v34 = TuyaJsonCodec.buildControlJson(
        'dev1',
        {'1': true},
        100,
        isV34: true,
      );
      expect(jsonDecode(v34)['protocol'], 5);
    });

    test('TuyaLanDiscovery parses plain, encrypted 3.3, and 3.5 GCM UDP frames',
        () {
      // Plain UDP 6666 frame
      final plainJson =
          Uint8List.fromList(utf8.encode('{"ip":"192.168.1.40","gwId":"g1","version":"3.1"}'));
      final plainFrame = TuyaPacket.encodeV31(0, TuyaPacket.cmdUdp, plainJson, testKey);
      final dPlain = TuyaLanDiscovery.parseUdpFrame(plainFrame, encrypted: false);
      expect(dPlain?.gwId, 'g1');
      expect(dPlain?.ip, '192.168.1.40');

      // Encrypted 3.3 UDP 6667 frame
      final encJson = Uint8List.fromList(
        utf8.encode('{"ip":"192.168.1.41","gwId":"g2","productKey":"pk","version":"3.3"}'),
      );
      final encFrame = TuyaPacket.encodeV33(
        0,
        TuyaPacket.cmdUdpNew,
        encJson,
        TuyaCrypto.udpBroadcastKey,
      );
      final dEnc = TuyaLanDiscovery.parseUdpFrame(encFrame, encrypted: true);
      expect(dEnc?.gwId, 'g2');
      expect(dEnc?.version, '3.3');

      // Encrypted 3.5 (0x00006699) AES-GCM UDP frame
      final aad = Uint8List(14);
      final iv = Uint8List.fromList(List.generate(12, (i) => i + 3));
      final v35Payload = Uint8List.fromList([
        0, 0, 0, 0,
        ...utf8.encode('{"ip":"192.168.1.42","gwId":"g3","version":"3.5"}'),
      ]);
      final cipherAndTag = TuyaCrypto.aesGcmEncrypt(
        v35Payload,
        TuyaCrypto.udpBroadcastKey,
        iv,
        aad: aad,
      );
      final v35Frame = Uint8List(4 + 14 + 12 + cipherAndTag.length + 4);
      TuyaPacket.writeIntBE(v35Frame, 0, 0x00006699);
      v35Frame.setRange(4, 18, aad);
      v35Frame.setRange(18, 30, iv);
      v35Frame.setRange(30, 30 + cipherAndTag.length, cipherAndTag);
      TuyaPacket.writeIntBE(v35Frame, v35Frame.length - 4, 0x00009966);
      final d35 = TuyaLanDiscovery.parseUdpFrame(v35Frame, encrypted: true);
      expect(d35?.gwId, 'g3');
      expect(d35?.version, '3.5');

      expect(
        TuyaLanDiscovery.buildVersionProbeOrder(TuyaProtocolVersion.v31),
        [
          TuyaProtocolVersion.v31,
          TuyaProtocolVersion.v33,
          TuyaProtocolVersion.v34,
        ],
      );
    });

    test('DeviceStateReducer reduces local/cloud DPs and deduplicates steady 0W',
        () {
      const cfg = DeviceConfig(
        id: 'plug',
        name: 'Plug',
        room: 'Salon',
        type: DeviceType.smartPlug,
      );
      var st = DeviceStateReducer.initialState(cfg);
      st = DeviceStateReducer.applyLocalDps(
        st,
        cfg,
        {1: true, 19: 0, 20: 2300, 18: 0},
        12,
      );
      expect(st.isAnyOn, isTrue);
      expect(st.power.watts, 0.0);
      expect(st.power.voltage, 230.0);
      expect(st.power.historyWatts, [0.0]);

      // Steady 0W should preserve exact PowerMetrics reference
      final prevPower = st.power;
      st = DeviceStateReducer.applyLocalDps(
        st,
        cfg,
        {19: 0, 20: 2300, 18: 0},
        12,
      );
      expect(identical(st.power, prevPower), isTrue);

      final cloud = DeviceStateReducer.applyCloudStatus(
        st,
        cfg,
        {'switch_1': false, 'cur_power': 450},
        85,
      );
      expect(cloud.connectionState, ConnectionState.cloud);
      expect(cloud.isAnyOn, isFalse);
      expect(cloud.power.watts, 45.0);

      // Unchanged cloud status should short-circuit and return identical state
      final cloudUnchanged = DeviceStateReducer.applyCloudStatus(
        cloud,
        cfg,
        {'switch_1': false},
        85,
      );
      expect(identical(cloudUnchanged, cloud), isTrue);
    });

    test('TuyaLanDiscovery rejects bad CRC32 and bad v3.5 suffix', () {
      final plainJson =
          utf8.encode('{"ip":"192.168.1.40","gwId":"g1","version":"3.1"}');
      final plainFrame =
          TuyaPacket.encodeV31(0, TuyaPacket.cmdUdp, plainJson, testKey);
      final badCrc = Uint8List.fromList(plainFrame);
      badCrc[badCrc.length - 6] ^= 0xFF;
      expect(
        TuyaLanDiscovery.parseUdpFrame(badCrc, encrypted: false),
        isNull,
      );

      final aad = Uint8List(14);
      final iv = Uint8List.fromList(List.generate(12, (i) => i + 3));
      final v35Payload = Uint8List.fromList([
        0, 0, 0, 0,
        ...utf8.encode('{"ip":"192.168.1.42","gwId":"g3","version":"3.5"}'),
      ]);
      final cipherAndTag = TuyaCrypto.aesGcmEncrypt(
        v35Payload,
        TuyaCrypto.udpBroadcastKey,
        iv,
        aad: aad,
      );
      final badSuffixFrame = Uint8List(4 + 14 + 12 + cipherAndTag.length + 4);
      TuyaPacket.writeIntBE(badSuffixFrame, 0, 0x00006699);
      badSuffixFrame.setRange(4, 18, aad);
      badSuffixFrame.setRange(18, 30, iv);
      badSuffixFrame.setRange(30, 30 + cipherAndTag.length, cipherAndTag);
      TuyaPacket.writeIntBE(badSuffixFrame, badSuffixFrame.length - 4, 0xDEADBEEF);
      expect(
        TuyaLanDiscovery.parseUdpFrame(badSuffixFrame, encrypted: true),
        isNull,
      );
    });
  });
}
