import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'smart_life_importer.dart';
import 'tuya_crypto.dart';
import 'tuya_json_codec.dart';
import 'tuya_transport.dart';

enum TuyaCloudRegion {
  eu('Europe (EU)', 'https://openapi.tuyaeu.com'),
  us('Amériques (US)', 'https://openapi.tuyaus.com'),
  cn('Chine (CN)', 'https://openapi.tuyacn.com'),
  inRegion('Inde (IN)', 'https://openapi.tuyain.com');

  const TuyaCloudRegion(this.label, this.baseUrl);
  final String label;
  final String baseUrl;
}

@immutable
class ImportedTuyaDeviceInfo {
  const ImportedTuyaDeviceInfo({
    required this.deviceId,
    required this.name,
    required this.localKey,
    required this.category,
    this.channels = const [],
  });

  final String deviceId;
  final String name;
  final String localKey;
  final String category;
  final List<ChannelConfig> channels;
}

class TuyaCloudImporter {
  TuyaCloudImporter._();

  static const int _httpTimeoutMs = 5000;
  static const String _signMethod = 'HMAC-SHA256';
  static const String _tokenPath = '/v1.0/token?grant_type=1';
  static const String _emptyBodySha256 =
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

  static String buildSignString(
    String method,
    String pathWithQuery, {
    Uint8List? body,
  }) {
    final contentSha256 = (body == null || body.isEmpty)
        ? _emptyBodySha256
        : TuyaCrypto.sha256Hex(body);
    return '$method\n$contentSha256\n\n$pathWithQuery';
  }

  static String computeSignature({
    required String accessId,
    required String accessSecret,
    required String timestampMs,
    String? accessToken,
    required String method,
    required String pathWithQuery,
  }) {
    final signStr = buildSignString(method, pathWithQuery);
    final payload = (accessToken == null || accessToken.isEmpty)
        ? '$accessId$timestampMs$signStr'
        : '$accessId$accessToken$timestampMs$signStr';
    return TuyaCrypto.toHexString(
      TuyaCrypto.hmacSha256(
        Uint8List.fromList(utf8.encode(payload)),
        Uint8List.fromList(utf8.encode(accessSecret)),
      ),
    ).toUpperCase();
  }

  static Future<ImportedTuyaDeviceInfo> fetchDeviceInfo({
    required TuyaCloudRegion region,
    required String accessId,
    required String accessSecret,
    required String deviceId,
  }) async {
    final tokenBody = await TuyaTransport.executeHttpRequest(
      method: 'GET',
      urlStr: '${region.baseUrl}$_tokenPath',
      headers: _signedGetHeaders(accessId, accessSecret, _tokenPath),
      timeoutMs: _httpTimeoutMs,
    );
    final tokenJson = TuyaJsonCodec.requireApiSuccess(
      tokenBody,
      'Erreur d\'authentification Tuya',
    );
    final resObj = tokenJson['result'];
    final accessToken =
        resObj is Map ? resObj['access_token']?.toString() : null;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('Token Tuya manquant');
    }

    final devPath = '/v1.0/devices/$deviceId';
    final devBody = await TuyaTransport.executeHttpRequest(
      method: 'GET',
      urlStr: '${region.baseUrl}$devPath',
      headers: _signedGetHeaders(
        accessId,
        accessSecret,
        devPath,
        accessToken: accessToken,
      ),
      timeoutMs: _httpTimeoutMs,
    );
    return parseDeviceInfoResponse(deviceId, devBody);
  }

  static ImportedTuyaDeviceInfo parseDeviceInfoResponse(
    String deviceId,
    String rawBody,
  ) {
    final devJson = TuyaJsonCodec.requireApiSuccess(
      rawBody,
      'Appareil introuvable',
    );
    final result = devJson['result'];
    if (result is! Map) throw StateError('Réponse Tuya vide');
    final localKey = result['local_key']?.toString();
    if (localKey == null || localKey.isEmpty) {
      throw StateError('local_key absente');
    }
    return ImportedTuyaDeviceInfo(
      deviceId: deviceId,
      name: result['name']?.toString() ?? 'Appareil Tuya',
      localKey: localKey,
      category: result['category']?.toString() ?? '',
      channels: SmartLifeImporter.parseChannelsFromStatus(
        result['status'] as List?,
      ),
    );
  }

  static Map<String, String> _signedGetHeaders(
    String accessId,
    String accessSecret,
    String pathWithQuery, {
    String? accessToken,
  }) {
    final ts = DateTime.now().millisecondsSinceEpoch.toString();
    final sign = computeSignature(
      accessId: accessId,
      accessSecret: accessSecret,
      timestampMs: ts,
      accessToken: accessToken,
      method: 'GET',
      pathWithQuery: pathWithQuery,
    );
    return {
      'client_id': accessId,
      if (accessToken != null && accessToken.isNotEmpty)
        'access_token': accessToken,
      'sign': sign,
      't': ts,
      'sign_method': _signMethod,
    };
  }
}
