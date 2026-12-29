import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/ecb.dart';

import 'tuya_crypto.dart';
import 'tuya_packet.dart';

final class TuyaWifiPackets {
  TuyaWifiPackets._();

  static const int apCmdConfig = 0x00000001;
  static const int _packetPrefix = 0x000055AA;
  static const int _packetSuffix = 0x0000AA55;
  static const int _headerSize = 16;
  static const int _footerSize = 8;
  static const int _minAckSize = _headerSize + _footerSize;
  static const List<int> ezPreambleLengths = [1, 3, 6, 10];

  static String escapeJsonString(String raw) {
    final buffer = StringBuffer();
    for (final rune in raw.runes) {
      switch (rune) {
        case 0x5C:
          buffer.write(r'\');
          buffer.write(r'\');
          break;
        case 0x22:
          buffer.write(r'\"');
          break;
        case 0x08:
          buffer.write(r'\b');
          break;
        case 0x0C:
          buffer.write(r'\f');
          break;
        case 0x0A:
          buffer.write(r'\n');
          break;
        case 0x0D:
          buffer.write(r'\r');
          break;
        case 0x09:
          buffer.write(r'\t');
          break;
        default:
          if (rune < 0x20) {
            buffer.write(r'\u');
            buffer.write(rune.toRadixString(16).padLeft(4, '0'));
          } else {
            buffer.writeCharCode(rune);
          }
      }
    }
    return buffer.toString();
  }

  static String buildApConfigJson(String ssid, String password, String token) =>
      '{"ssid":"${escapeJsonString(ssid)}","passwd":"${escapeJsonString(password)}","token":"${escapeJsonString(token)}"}';

  static Uint8List buildApConfigPacket({
    required String ssid,
    required String password,
    required String token,
    int seqNo = 1,
  }) =>
      buildApConfigPacketFromPayload(
        Uint8List.fromList(utf8.encode(buildApConfigJson(ssid, password, token))),
        seqNo,
      );

  static Uint8List buildApConfigPacketFromPayload(
    Uint8List payload,
    int seqNo,
  ) {
    final frame = Uint8List(_headerSize + payload.length + _footerSize);
    TuyaPacket.writeIntBE(frame, 0, _packetPrefix);
    TuyaPacket.writeIntBE(frame, 4, seqNo);
    TuyaPacket.writeIntBE(frame, 8, apCmdConfig);
    TuyaPacket.writeIntBE(frame, 12, payload.length + _footerSize);
    frame.setRange(_headerSize, _headerSize + payload.length, payload);
    final crcOffset = _headerSize + payload.length;
    TuyaPacket.writeIntBE(
      frame,
      crcOffset,
      TuyaCrypto.crc32(frame, offset: 0, length: crcOffset),
    );
    TuyaPacket.writeIntBE(frame, crcOffset + 4, _packetSuffix);
    return frame;
  }

  static bool isApAckPacket(
    Uint8List data, {
    int? length,
    Uint8List? sentPacket,
  }) {
    final len = length ?? data.length;
    if (len < _minAckSize || len > data.length) return false;
    if (TuyaPacket.readIntBE(data, 0) != _packetPrefix) return false;

    final bodyLen = TuyaPacket.readIntBE(data, 12);
    if (bodyLen < _footerSize || _headerSize + bodyLen > len) return false;

    final crcOffset = _headerSize + bodyLen - 8;
    final suffixOffset = _headerSize + bodyLen - 4;
    if (TuyaPacket.readIntBE(data, suffixOffset) != _packetSuffix) return false;
    if (TuyaPacket.readIntBE(data, crcOffset) !=
        TuyaCrypto.crc32(data, offset: 0, length: crcOffset)) {
      return false;
    }

    if (sentPacket != null && len == sentPacket.length) {
      var identical = true;
      for (var i = 0; i < len; i++) {
        if (data[i] != sentPacket[i]) {
          identical = false;
          break;
        }
      }
      if (identical) return false;
    }

    return true;
  }

  static int crc8(Uint8List data) {
    var crc = 0;
    for (final currentByte in data) {
      var current = currentByte & 0xFF;
      for (var j = 0; j < 8; j++) {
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
    final ssidBytes = utf8.encode(ssid);
    final passwdBytes = utf8.encode(password);
    final tokenBytes = utf8.encode(token);

    if (passwdBytes.length > 0xFF) {
      throw ArgumentError('Mot de passe Wi-Fi trop long (max 255 octets).');
    }
    if (tokenBytes.length > 0xFF) {
      throw ArgumentError('Jeton d\'appairage trop long (max 255 octets).');
    }

    return Uint8List.fromList([
      passwdBytes.length,
      ...passwdBytes,
      tokenBytes.length,
      ...tokenBytes,
      ...ssidBytes,
    ]);
  }

  static List<int> buildEzPacketLengths(
    String ssid,
    String password,
    String token,
  ) {
    final payload = buildEzPayloadBytes(ssid, password, token);
    final totalLen = payload.length;
    if (totalLen > 0xFF) {
      throw ArgumentError('Charge utile EZ trop longue (max 255 octets).');
    }

    final lenCrc = crc8(Uint8List.fromList([totalLen]));
    final out = <int>[];
    out.addAll(ezPreambleLengths);
    out.add(0x10 | ((totalLen >>> 4) & 0x0F));
    out.add(0x20 | (totalLen & 0x0F));
    out.add(0x30 | ((lenCrc >>> 4) & 0x0F));
    out.add(0x40 | (lenCrc & 0x0F));

    var seq = 0;
    for (var i = 0; i + 4 <= payload.length; i += 4) {
      final b0 = payload[i];
      final b1 = payload[i + 1];
      final b2 = payload[i + 2];
      final b3 = payload[i + 3];
      final blockBuf = Uint8List.fromList([seq & 0xFF, b0, b1, b2, b3]);
      final blockCrc = crc8(blockBuf);
      out.add(0x80 | (blockCrc & 0x7F));
      out.add(0x80 | (seq & 0x7F));
      out.add(0x100 | (b0 & 0xFF));
      out.add(0x100 | (b1 & 0xFF));
      out.add(0x100 | (b2 & 0xFF));
      out.add(0x100 | (b3 & 0xFF));
      seq++;
    }

    return out;
  }

  static List<String> buildEzMulticastHeaderAddresses() {
    const seqStart = 120;
    final bytes = utf8.encode('TYST01');
    final out = <String>[];
    var seq = seqStart;
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      final b0 = bytes[i];
      final b1 = bytes[i + 1];
      out.add('226.${seq & 0xFF}.${b1 & 0xFF}.${b0 & 0xFF}');
      seq++;
    }
    return out;
  }

  static Uint8List _encodePlain(Uint8List bytes) {
    final len = bytes.length;
    final out = Uint8List(3 + len);
    out[0] = len & 0xFF;
    out[1] = len & 0xFF;
    final crc = TuyaCrypto.crc32(bytes);
    out[2] = crc & 0xFF;
    out[3] = (crc >>> 8) & 0xFF;
    out[4] = (crc >>> 16) & 0xFF;
    out[5] = (crc >>> 24) & 0xFF;
    out.setRange(6, 6 + len, bytes);
    // Header is [len, len, crc LE 4 bytes], so crc starts at offset 2.
    final header = Uint8List(6);
    header[0] = len & 0xFF;
    header[1] = len & 0xFF;
    header[2] = crc & 0xFF;
    header[3] = (crc >>> 8) & 0xFF;
    header[4] = (crc >>> 16) & 0xFF;
    header[5] = (crc >>> 24) & 0xFF;
    final result = Uint8List(6 + len);
    result.setRange(0, 6, header);
    result.setRange(6, 6 + len, bytes);
    return result;
  }

  static Uint8List _encodePassword(String password) {
    final pwBytes = utf8.encode(password);
    final crc = TuyaCrypto.crc32(Uint8List.fromList(pwBytes));
    final paddedLen = ((pwBytes.length + 15) ~/ 16) * 16;
    final padded = Uint8List(paddedLen);
    padded.setRange(0, pwBytes.length, pwBytes);

    final key = utf8.encode('a3c6794oiu876t54');
    final encrypted = _aesEcbEncryptZeroPad(padded, Uint8List.fromList(key));

    final header = Uint8List(6);
    header[0] = pwBytes.length & 0xFF;
    header[1] = pwBytes.length & 0xFF;
    header[2] = crc & 0xFF;
    header[3] = (crc >>> 8) & 0xFF;
    header[4] = (crc >>> 16) & 0xFF;
    header[5] = (crc >>> 24) & 0xFF;

    final result = Uint8List(6 + encrypted.length);
    result.setRange(0, 6, header);
    result.setRange(6, result.length, encrypted);
    return result;
  }

  static Uint8List _aesEcbEncryptZeroPad(Uint8List data, Uint8List key) {
    final cipher = ECBBlockCipher(AESEngine());
    cipher.init(true, KeyParameter(key));
    final out = Uint8List(data.length);
    for (var i = 0; i < data.length; i += 16) {
      cipher.processBlock(data, i, out, i);
    }
    return out;
  }

  static List<String> _bytesToIps(List<int> data, int startSeq) {
    final bytes = List<int>.from(data);
    if (bytes.length.isOdd) bytes.add(0);
    final out = <String>[];
    var seq = startSeq;
    for (var i = 0; i < bytes.length; i += 2) {
      final b0 = bytes[i];
      final b1 = bytes[i + 1];
      out.add('226.${seq & 0xFF}.${b1 & 0xFF}.${b0 & 0xFF}');
      seq++;
    }
    return out;
  }

  static List<String> buildEzMulticastBodyAddresses(
    String ssid,
    String password,
    String token,
  ) {
    final ssidBytes = _encodePlain(Uint8List.fromList(utf8.encode(ssid)));
    final pwBytes = _encodePassword(password);
    final tokenBytes = _encodePlain(Uint8List.fromList(utf8.encode(token)));

    return [
      ..._bytesToIps(ssidBytes, 64),
      ..._bytesToIps(pwBytes, 0),
      ..._bytesToIps(tokenBytes, 32),
    ];
  }
}
