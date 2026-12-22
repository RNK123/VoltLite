import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/ecb.dart';
import 'package:pointycastle/block/modes/gcm.dart';
import 'package:pointycastle/padded_block_cipher/padded_block_cipher_impl.dart';
import 'package:pointycastle/paddings/pkcs7.dart';

class TuyaCrypto {
  TuyaCrypto._();

  static const String _udpKeySeed = 'yGAdlopoPVldABfn';
  static const int gcmTagBits = 128;
  static const int _v31SigStartByte = 4;
  static const int _v31SigEndByte = 12;

  static const String hexChars = '0123456789abcdef';
  static final Uint8List _hexBytes = utf8.encode(hexChars);

  static final Random secureRandom = Random.secure();

  static final Uint8List udpBroadcastKey = md5(utf8.encode(_udpKeySeed));

  static final Uint8List _emptyAad = Uint8List(0);
  static final PaddedBlockCipherImpl _aesEcbCipher = PaddedBlockCipherImpl(
    PKCS7Padding(),
    ECBBlockCipher(AESEngine()),
  );
  static final GCMBlockCipher _aesGcmCipher = GCMBlockCipher(AESEngine());

  static final Uint32List _crc32Table = _buildCrc32Table();

  static Uint32List _buildCrc32Table() {
    final table = Uint32List(256);
    for (var i = 0; i < 256; i++) {
      var c = i;
      for (var j = 0; j < 8; j++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      table[i] = c;
    }
    return table;
  }

  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = secureRandom.nextInt(256);
    }
    return out;
  }

  static Uint8List aesEcbEncrypt(
    Uint8List data,
    Uint8List key, {
    int offset = 0,
    int? length,
  }) {
    final slice = _slice(data, offset, length);
    _aesEcbCipher.init(
      true,
      PaddedBlockCipherParameters<CipherParameters, CipherParameters?>(
        KeyParameter(key),
        null,
      ),
    );
    return _aesEcbCipher.process(slice);
  }

  static Uint8List aesEcbDecrypt(
    Uint8List data,
    Uint8List key, {
    int offset = 0,
    int? length,
  }) {
    final slice = _slice(data, offset, length);
    _aesEcbCipher.init(
      false,
      PaddedBlockCipherParameters<CipherParameters, CipherParameters?>(
        KeyParameter(key),
        null,
      ),
    );
    return _aesEcbCipher.process(slice);
  }

  static Uint8List aesGcmEncrypt(
    Uint8List plain,
    Uint8List key,
    Uint8List iv, {
    Uint8List? aad,
  }) {
    _aesGcmCipher.init(
      true,
      AEADParameters(
        KeyParameter(key),
        gcmTagBits,
        iv,
        aad ?? _emptyAad,
      ),
    );
    return _aesGcmCipher.process(plain);
  }

  static Uint8List aesGcmDecrypt(
    Uint8List cipherAndTag,
    Uint8List key,
    Uint8List iv, {
    int offset = 0,
    int? length,
    int ivOffset = 0,
    int? ivLength,
    Uint8List? aad,
    int aadOffset = 0,
    int? aadLength,
  }) {
    final ctSlice = _slice(cipherAndTag, offset, length);
    final ivSlice = _slice(iv, ivOffset, ivLength);
    final aadSlice =
        aad == null ? _emptyAad : _slice(aad, aadOffset, aadLength);
    _aesGcmCipher.init(
      false,
      AEADParameters(KeyParameter(key), gcmTagBits, ivSlice, aadSlice),
    );
    return _aesGcmCipher.process(ctSlice);
  }

  static int crc32(Uint8List data, {int offset = 0, int? length}) {
    final len = length ?? (data.length - offset);
    var crc = 0xFFFFFFFF;
    for (var i = offset; i < offset + len; i++) {
      crc = _crc32Table[(crc ^ data[i]) & 0xFF] ^ (crc >>> 8);
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static Uint8List hmacSha256(
    Uint8List data,
    Uint8List key, {
    int offset = 0,
    int? length,
  }) {
    final slice = _slice(data, offset, length);
    final digest = crypto.Hmac(crypto.sha256, key).convert(slice);
    return Uint8List.fromList(digest.bytes);
  }

  static String sha256Hex(Uint8List data) =>
      toHexString(Uint8List.fromList(crypto.sha256.convert(data).bytes));

  static Uint8List md5(Uint8List input) =>
      Uint8List.fromList(crypto.md5.convert(input).bytes);

  static void writeV31Md5SignatureHex(
    Uint8List part1,
    Uint8List part2,
    Uint8List part3,
    Uint8List part4,
    Uint8List dest,
    int destOffset,
  ) {
    final sink = _SingleDigestSink();
    final input = crypto.md5.startChunkedConversion(sink);
    input.add(part1);
    input.add(part2);
    input.add(part3);
    input.add(part4);
    input.close();
    final digest = sink.value!.bytes;
    var out = destOffset;
    for (var i = _v31SigStartByte; i < _v31SigEndByte; i++) {
      final b = digest[i];
      dest[out++] = _hexBytes[(b >>> 4) & 0x0F];
      dest[out++] = _hexBytes[b & 0x0F];
    }
  }

  static bool constantTimeEquals(
    Uint8List a,
    int aOffset,
    Uint8List b,
    int bOffset,
    int length,
  ) {
    if (aOffset < 0 ||
        bOffset < 0 ||
        aOffset + length > a.length ||
        bOffset + length > b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < length; i++) {
      diff |= a[aOffset + i] ^ b[bOffset + i];
    }
    return diff == 0;
  }

  static String toHexString(List<int> bytes) {
    final out = Uint8List(bytes.length * 2);
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i] & 0xFF;
      out[i * 2] = _hexBytes[(b >>> 4) & 0x0F];
      out[i * 2 + 1] = _hexBytes[b & 0x0F];
    }
    return String.fromCharCodes(out);
  }

  static Uint8List _slice(Uint8List data, int offset, int? length) {
    final len = length ?? (data.length - offset);
    if (offset == 0 && len == data.length) return data;
    return Uint8List.sublistView(data, offset, offset + len);
  }
}

class _SingleDigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;

  @override
  void add(crypto.Digest data) => value = data;

  @override
  void close() {}
}
