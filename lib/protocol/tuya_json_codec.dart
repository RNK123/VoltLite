import 'dart:convert';
import 'dart:typed_data';

class ParsedTuyaResponse {
  const ParsedTuyaResponse({this.devId, this.dps = const {}});

  final String? devId;
  final Map<int, Object?> dps;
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
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map<String, dynamic>) {
      throw StateError(defaultError);
    }
    if (decoded['success'] != true) {
      throw StateError(decoded['msg']?.toString() ?? defaultError);
    }
    return decoded;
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
