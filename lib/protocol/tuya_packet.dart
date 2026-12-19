import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'tuya_crypto.dart';
import 'tuya_json_codec.dart';

class DecodedPacket {
  const DecodedPacket({
    required this.seqNo,
    required this.cmd,
    required this.returnCode,
    required this.rawPayload,
    this.jsonText,
    this.decryptionFailed = false,
  });

  final int seqNo;
  final int cmd;
  final int returnCode;
  final Uint8List rawPayload;
  final String? jsonText;
  final bool decryptionFailed;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DecodedPacket &&
          seqNo == other.seqNo &&
          cmd == other.cmd &&
          returnCode == other.returnCode &&
          listEquals(rawPayload, other.rawPayload) &&
          jsonText == other.jsonText &&
          decryptionFailed == other.decryptionFailed;

  @override
  int get hashCode => Object.hash(
        seqNo,
        cmd,
        returnCode,
        Object.hashAll(rawPayload),
        jsonText,
        decryptionFailed,
      );
}

class FrameBounds {
  const FrameBounds(this.start, this.length);
  final int start;
  final int length;
}

class ExtractedFrame {
  const ExtractedFrame(this.frame, this.remaining);
  final Uint8List frame;
  final Uint8List remaining;
}

class TuyaPacket {
  TuyaPacket._();

  static const int prefix = 0x000055AA;
  static const int suffix = 0x0000AA55;

  static const int cmdUdp = 0;
  static const int cmdSessKeyNegStart = 3;
  static const int cmdSessKeyNegResp = 4;
  static const int cmdSessKeyNegFinish = 5;
  static const int cmdControl = 7;
  static const int cmdStatus = 8;
  static const int cmdHeartBeat = 9;
  static const int cmdDpQuery = 10;
  static const int cmdControlNew = 13;
  static const int cmdDpQueryNew = 16;
  static const int cmdUdpNew = 19;

  static const int headerSize = 16;
  static const int lengthFieldOffset = 12;
  static const int returnCodeSize = 4;
  static const int crcFooterSize = 8;
  static const int _crcSize = 4;
  static const int _suffixSize = 4;
  static const int _hmacSize = 32;
  static const int _hmacFooterSize = _hmacSize + _suffixSize;
  static const int _minFrameSize = headerSize + crcFooterSize;
  static const int _maxFrameBodyLen = 65536;
  static const int maxFrameSize = headerSize + _maxFrameBodyLen;
  static const int _versionHeaderSize = 15;
  static const int _v31PrefixLen = 3;
  static const int _v31SigHexLen = 16;
  static const int _v31BodyHeaderLen = _v31PrefixLen + _v31SigHexLen;

  static const int _byteThree = 0x33; // '3'
  static const int _byteDot = 0x2E; // '.'
  static const int _byteOne = 0x31; // '1'
  static const int _byteFour = 0x34; // '4'

  static final Uint8List _emptyBytes = Uint8List(0);
  static final Uint8List _header33 = _makeVersionHeader('3.3');
  static final Uint8List _header34 = _makeVersionHeader('3.4');
  static final Uint8List _v31DataPrefix = utf8.encode('data=');
  static final Uint8List _v31LpvSep = utf8.encode('||lpv=3.1||');

  static Uint8List _makeVersionHeader(String version) {
    final out = Uint8List(_versionHeaderSize);
    final bytes = utf8.encode(version);
    out.setRange(0, bytes.length, bytes);
    return out;
  }

  static Uint8List encodeV31(
    int seqNo,
    int cmd,
    Uint8List payload,
    Uint8List key,
  ) {
    if (payload.isEmpty) return _buildCrcFrame(seqNo, cmd, 0, (_) {});
    if (cmd != cmdControl) {
      return _buildCrcFrame(seqNo, cmd, payload.length, (frame) {
        frame.setRange(headerSize, headerSize + payload.length, payload);
      });
    }
    final encrypted = TuyaCrypto.aesEcbEncrypt(payload, key);
    final b64Bytes = utf8.encode(base64Encode(encrypted));
    return _buildCrcFrame(
      seqNo,
      cmd,
      _v31BodyHeaderLen + b64Bytes.length,
      (frame) {
        frame[headerSize] = _byteThree;
        frame[headerSize + 1] = _byteDot;
        frame[headerSize + 2] = _byteOne;
        TuyaCrypto.writeV31Md5SignatureHex(
          _v31DataPrefix,
          b64Bytes,
          _v31LpvSep,
          key,
          frame,
          headerSize + _v31PrefixLen,
        );
        frame.setRange(
          headerSize + _v31BodyHeaderLen,
          headerSize + _v31BodyHeaderLen + b64Bytes.length,
          b64Bytes,
        );
      },
    );
  }

  static Uint8List encodeV33(
    int seqNo,
    int cmd,
    Uint8List payload,
    Uint8List key,
  ) {
    if (payload.isEmpty) return _buildCrcFrame(seqNo, cmd, 0, (_) {});
    final encrypted = TuyaCrypto.aesEcbEncrypt(payload, key);
    final headerLen = cmd == cmdControl ? _header33.length : 0;
    return _buildCrcFrame(seqNo, cmd, headerLen + encrypted.length, (frame) {
      if (headerLen > 0) {
        frame.setRange(headerSize, headerSize + headerLen, _header33);
      }
      frame.setRange(
        headerSize + headerLen,
        headerSize + headerLen + encrypted.length,
        encrypted,
      );
    });
  }

  static Uint8List encodeV34(
    int seqNo,
    int cmd,
    Uint8List payload,
    Uint8List sessionKey,
  ) {
    final Uint8List encrypted;
    if (payload.isEmpty) {
      encrypted = _emptyBytes;
    } else {
      final Uint8List plainBody;
      if (cmd == cmdControlNew) {
        plainBody = Uint8List(_header34.length + payload.length);
        plainBody.setRange(0, _header34.length, _header34);
        plainBody.setRange(_header34.length, plainBody.length, payload);
      } else {
        plainBody = payload;
      }
      encrypted = TuyaCrypto.aesEcbEncrypt(plainBody, sessionKey);
    }

    final frameWithoutFooterLen = headerSize + encrypted.length;
    final frame = Uint8List(frameWithoutFooterLen + _hmacFooterSize);
    _writeHeader(frame, seqNo, cmd, encrypted.length + _hmacFooterSize);
    if (encrypted.isNotEmpty) {
      frame.setRange(headerSize, headerSize + encrypted.length, encrypted);
    }
    final hmac = TuyaCrypto.hmacSha256(
      frame,
      sessionKey,
      offset: 0,
      length: frameWithoutFooterLen,
    );
    frame.setRange(
      frameWithoutFooterLen,
      frameWithoutFooterLen + _hmacSize,
      hmac,
    );
    writeIntBE(frame, frameWithoutFooterLen + _hmacSize, suffix);
    return frame;
  }

  static DecodedPacket decode(
    Uint8List frame,
    Uint8List key,
    TuyaProtocolVersion version, {
    int offset = 0,
    int? frameLength,
  }) {
    final len = frameLength ?? (frame.length - offset);
    if (len < _minFrameSize) {
      throw ArgumentError('Trame Tuya trop courte ($len octets)');
    }
    final pfx = readIntBE(frame, offset);
    if (pfx != prefix) {
      throw ArgumentError('Préfixe invalide: 0x${pfx.toRadixString(16)}');
    }

    final seqNo = readIntBE(frame, offset + 4);
    final cmd = readIntBE(frame, offset + 8);
    final length = readIntBE(frame, offset + lengthFieldOffset);
    if (length < crcFooterSize || length > _maxFrameBodyLen) {
      throw ArgumentError('Longueur de trame invalide: $length');
    }
    if (len < headerSize + length) {
      throw ArgumentError(
        'Trame incomplète: attendu ${headerSize + length}, reçu $len',
      );
    }

    final suffixOffset = offset + headerSize + length - _suffixSize;
    final sfx = readIntBE(frame, suffixOffset);
    if (sfx != suffix) {
      throw ArgumentError('Suffixe invalide: 0x${sfx.toRadixString(16)}');
    }

    final trailerSize =
        version == TuyaProtocolVersion.v34 ? _hmacSize : _crcSize;
    final dataEnd = suffixOffset - trailerSize;
    final bodyBase = offset + headerSize;
    if (dataEnd < bodyBase) {
      throw ArgumentError('Longueur de données invalide');
    }

    _verifyTrailer(frame, offset, dataEnd, version, key);

    final hasReturnCode = dataEnd - bodyBase >= returnCodeSize;
    final returnCode = hasReturnCode ? readIntBE(frame, bodyBase) : 0;
    final payloadStart = bodyBase + (hasReturnCode ? returnCodeSize : 0);
    if (dataEnd <= payloadStart) {
      return DecodedPacket(
        seqNo: seqNo,
        cmd: cmd,
        returnCode: returnCode,
        rawPayload: _emptyBytes,
      );
    }

    final decrypted = _decryptBody(frame, payloadStart, dataEnd, version, key);
    if (decrypted == null) {
      return DecodedPacket(
        seqNo: seqNo,
        cmd: cmd,
        returnCode: returnCode,
        rawPayload: _emptyBytes,
        decryptionFailed: true,
      );
    }
    final jsonText =
        returnCode == 0 ? TuyaJsonCodec.trimAsciiJson(decrypted) : null;
    return DecodedPacket(
      seqNo: seqNo,
      cmd: cmd,
      returnCode: returnCode,
      rawPayload: decrypted,
      jsonText: jsonText,
    );
  }

  static FrameBounds? findCompleteFrameBounds(Uint8List buffer, int size) {
    var pos = 0;
    while (pos <= size - headerSize) {
      if (readIntBE(buffer, pos) != prefix) {
        pos++;
        continue;
      }
      final length = readIntBE(buffer, pos + lengthFieldOffset);
      if (length < crcFooterSize || length > _maxFrameBodyLen) {
        pos += 1;
        continue;
      }
      final totalLen = headerSize + length;
      if (pos + totalLen > size) return null;
      return FrameBounds(pos, totalLen);
    }
    return null;
  }

  static ExtractedFrame? extractCompleteFrame(Uint8List buffer) {
    final bounds = findCompleteFrameBounds(buffer, buffer.length);
    if (bounds == null) return null;
    final end = bounds.start + bounds.length;
    final frame = buffer.sublist(bounds.start, end);
    final remaining = end == buffer.length ? _emptyBytes : buffer.sublist(end);
    return ExtractedFrame(frame, remaining);
  }

  static String? extractDevIdFromJson(String jsonText) =>
      TuyaJsonCodec.extractDevId(jsonText);

  static String buildControlJson(
    String deviceId,
    Map<String, Object?> dps,
    int timestampSec, {
    required bool isV34,
  }) =>
      TuyaJsonCodec.buildControlJson(
        deviceId,
        dps,
        timestampSec,
        isV34: isV34,
      );

  static String buildQueryJson(String deviceId, int timestampSec) =>
      TuyaJsonCodec.buildQueryJson(deviceId, timestampSec);

  static Map<int, Object?> parseDpsFromJson(String jsonText) =>
      TuyaJsonCodec.parseResponse(jsonText).dps;

  static int readIntBE(Uint8List buf, int offset) =>
      ((buf[offset] & 0xFF) << 24) |
      ((buf[offset + 1] & 0xFF) << 16) |
      ((buf[offset + 2] & 0xFF) << 8) |
      (buf[offset + 3] & 0xFF);

  static void writeIntBE(Uint8List buf, int offset, int value) {
    buf[offset] = (value >>> 24) & 0xFF;
    buf[offset + 1] = (value >>> 16) & 0xFF;
    buf[offset + 2] = (value >>> 8) & 0xFF;
    buf[offset + 3] = value & 0xFF;
  }

  static void _verifyTrailer(
    Uint8List frame,
    int offset,
    int dataEnd,
    TuyaProtocolVersion version,
    Uint8List key,
  ) {
    final signedLen = dataEnd - offset;
    if (version == TuyaProtocolVersion.v34) {
      final actualHmac = TuyaCrypto.hmacSha256(
        frame,
        key,
        offset: offset,
        length: signedLen,
      );
      if (!TuyaCrypto.constantTimeEquals(
        frame,
        dataEnd,
        actualHmac,
        0,
        _hmacSize,
      )) {
        throw ArgumentError('Signature HMAC-SHA256 invalide');
      }
    } else {
      final expectedCrc = readIntBE(frame, dataEnd);
      final actualCrc =
          TuyaCrypto.crc32(frame, offset: offset, length: signedLen);
      if (expectedCrc != actualCrc) {
        throw ArgumentError('Somme de contrôle CRC32 invalide');
      }
    }
  }

  static Uint8List? _decryptBody(
    Uint8List frame,
    int payloadStart,
    int dataEnd,
    TuyaProtocolVersion version,
    Uint8List key,
  ) {
    final payloadLen = dataEnd - payloadStart;
    switch (version) {
      case TuyaProtocolVersion.v34:
        Uint8List dec;
        try {
          dec = TuyaCrypto.aesEcbDecrypt(
            frame,
            key,
            offset: payloadStart,
            length: payloadLen,
          );
        } catch (_) {
          return null;
        }
        final shift = _versionHeaderShift(dec, 0, dec.length);
        return shift > 0 ? dec.sublist(shift) : dec;

      case TuyaProtocolVersion.v33:
        final shift = _versionHeaderShift(frame, payloadStart, payloadLen);
        final encStart = payloadStart + shift;
        try {
          return TuyaCrypto.aesEcbDecrypt(
            frame,
            key,
            offset: encStart,
            length: payloadLen - shift,
          );
        } catch (_) {
          return null;
        }

      case TuyaProtocolVersion.v31:
        final hasV31Tag = payloadLen > _v31BodyHeaderLen &&
            frame[payloadStart] == _byteThree &&
            frame[payloadStart + 1] == _byteDot &&
            frame[payloadStart + 2] == _byteOne;
        if (!hasV31Tag) {
          return frame.sublist(payloadStart, dataEnd);
        }
        try {
          final b64Str = utf8.decode(
            Uint8List.sublistView(
              frame,
              payloadStart + _v31BodyHeaderLen,
              dataEnd,
            ),
          );
          final cipherBytes = base64Decode(b64Str);
          return TuyaCrypto.aesEcbDecrypt(cipherBytes, key);
        } catch (_) {
          return null;
        }
    }
  }

  static int _versionHeaderShift(Uint8List bytes, int offset, int length) {
    if (length >= _versionHeaderSize &&
        bytes[offset] == _byteThree &&
        bytes[offset + 1] == _byteDot) {
      final minor = bytes[offset + 2];
      if (minor == _byteThree || minor == _byteFour) return _versionHeaderSize;
    }
    return 0;
  }

  static Uint8List _buildCrcFrame(
    int seqNo,
    int cmd,
    int bodyLen,
    void Function(Uint8List frame) writeBody,
  ) {
    final frameWithoutFooterLen = headerSize + bodyLen;
    final frame = Uint8List(frameWithoutFooterLen + crcFooterSize);
    _writeHeader(frame, seqNo, cmd, bodyLen + crcFooterSize);
    writeBody(frame);
    writeIntBE(
      frame,
      frameWithoutFooterLen,
      TuyaCrypto.crc32(frame, offset: 0, length: frameWithoutFooterLen),
    );
    writeIntBE(frame, frameWithoutFooterLen + _crcSize, suffix);
    return frame;
  }

  static void _writeHeader(
    Uint8List frame,
    int seqNo,
    int cmd,
    int lengthField,
  ) {
    writeIntBE(frame, 0, prefix);
    writeIntBE(frame, 4, seqNo);
    writeIntBE(frame, 8, cmd);
    writeIntBE(frame, lengthFieldOffset, lengthField);
  }
}
