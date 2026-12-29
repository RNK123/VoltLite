import 'dart:convert';
import 'dart:typed_data';

class ParsedTuyaResponse {
  const ParsedTuyaResponse({this.devId, this.dps = const {}});

  final String? devId;
  final Map<int, Object?> dps;
}

class TuyaApiException extends StateError {
  TuyaApiException(super.message, {this.code = ''});

  final String code;

  @override
  String toString() => message;
}

class TuyaJsonCodec {
  TuyaJsonCodec._();

  static const int _asciiSpace = 0x20;
  static const int _openBrace = 0x7B;

  static String? trimAsciiJson(Uint8List buf, [int start = 0, int? end]) {
    var s = start;
    var e = end ?? buf.length;
    while (s < e && (buf[s] & 0xFF) <= _asciiSpace) {
      s++;
    }
    while (e > s && (buf[e - 1] & 0xFF) <= _asciiSpace) {
      e--;
    }
    if (s >= e || buf[s] != _openBrace) return null;
    try {
      return utf8.decode(Uint8List.sublistView(buf, s, e));
    } catch (_) {
      return null;
    }
  }

  static String? extractDevId(String jsonText) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is Map && decoded['devId'] != null) {
        return decoded['devId'].toString();
      }
    } catch (_) {}
    return null;
  }

  static ParsedTuyaResponse parseResponse(String jsonText) {
    try {
      final decoded = jsonDecode(jsonText);
      if (decoded is! Map) return const ParsedTuyaResponse();
      final devId = decoded['devId']?.toString();
      dynamic dpsObj = decoded['dps'];
      if (dpsObj == null && decoded['data'] is Map) {
        dpsObj = (decoded['data'] as Map)['dps'];
      }
      if (dpsObj is! Map || dpsObj.isEmpty) {
        return ParsedTuyaResponse(devId: devId);
      }
      final dps = <int, Object?>{};
      dpsObj.forEach((k, v) {
        final dpId = int.tryParse(k.toString());
        if (dpId != null && (v is bool || v is num || v is String)) {
          dps[dpId] = v;
        }
      });
      return ParsedTuyaResponse(devId: devId, dps: dps);
    } catch (_) {
      return const ParsedTuyaResponse();
    }
  }

  static Map<String, dynamic> requireApiSuccess(
    String rawBody,
    String defaultError,
  ) {
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty) {
      throw TuyaApiException(defaultError);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      throw TuyaApiException(defaultError);
    }
    if (decoded is! Map<String, dynamic>) {
      throw TuyaApiException(defaultError);
    }
    if (decoded['success'] != true) {
      final code = decoded['code']?.toString().trim() ?? '';
      final rawMsg = decoded['msg']?.toString().trim() ?? '';
      throw TuyaApiException(
        translateApiError(code: code, rawMessage: rawMsg, fallback: defaultError),
        code: code,
      );
    }
    return decoded;
  }

  static String translateApiError({
    String code = '',
    String rawMessage = '',
    required String fallback,
  }) {
    final upperCode = code.toUpperCase();
    final lowerMsg = rawMessage.toLowerCase();
    if (upperCode == 'USERCODE_INCORRECT' ||
        lowerMsg.contains('user code incorrect')) {
      return 'Code utilisateur invalide. Vérifiez-le dans Smart Life / Tuya Smart → Moi → ⚙ Paramètres → Compte et sécurité → Code utilisateur.';
    }
    if (upperCode.contains('EXPIRE') && upperCode.contains('QR') ||
        lowerMsg.contains('qr') && lowerMsg.contains('expir')) {
      return 'Le QR Code a expiré. Générez-en un nouveau puis scannez-le.';
    }
    if (upperCode == '1010' ||
        upperCode == 'TOKEN_INVALID' ||
        lowerMsg.contains('token invalid') ||
        lowerMsg.contains('token is expired')) {
      return 'Session Smart Life expirée. Reconnectez votre compte via le QR Code.';
    }
    if (upperCode == '1004' || lowerMsg.contains('sign invalid')) {
      return 'Signature refusée par Smart Life. Vérifiez l\'heure de votre appareil ou reconnectez-vous.';
    }
    if (upperCode == '1106' ||
        lowerMsg.contains('permission deny') ||
        lowerMsg.contains('no permission')) {
      return 'Accès refusé par Smart Life pour cette action.';
    }
    if (rawMessage.isNotEmpty) return rawMessage;
    return fallback;
  }

  static String buildControlJson(
    String deviceId,
    Map<String, Object?> dps,
    int timestampSec, {
    required bool isV34,
  }) {
    if (isV34) {
      return jsonEncode({
        'protocol': 5,
        't': timestampSec,
        'data': {'dps': dps},
      });
    }
    return jsonEncode({
      'devId': deviceId,
      'uid': deviceId,
      't': timestampSec.toString(),
      'dps': dps,
    });
  }

  static String buildControlJsonIntKeys(
    String deviceId,
    Map<int, Object?> dps,
    int timestampSec, {
    required bool isV34,
  }) {
    final strMap = <String, Object?>{};
    dps.forEach((k, v) => strMap[k.toString()] = v);
    return buildControlJson(deviceId, strMap, timestampSec, isV34: isV34);
  }

  static String buildQueryJson(String deviceId, int timestampSec) =>
      jsonEncode({
        'gwId': deviceId,
        'devId': deviceId,
        'uid': deviceId,
        't': timestampSec.toString(),
      });

  static String buildV31QueryJson(String deviceId) => jsonEncode({
        'gwId': deviceId,
        'devId': deviceId,
      });
}
