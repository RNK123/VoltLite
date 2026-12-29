import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import 'tuya_crypto.dart';
import 'tuya_json_codec.dart';
import 'tuya_transport.dart';

@immutable
class SmartLifeTokenInfo {
  const SmartLifeTokenInfo({
    required this.endpoint,
    required this.uid,
    required this.accessToken,
    required this.refreshToken,
    required this.expireTimeMs,
  });

  final String endpoint;
  final String uid;
  final String accessToken;
  final String refreshToken;
  final int expireTimeMs;

  Map<String, dynamic> toJson() => {
        'endpoint': endpoint,
        'uid': uid,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expireTimeMs': expireTimeMs,
      };

  factory SmartLifeTokenInfo.fromJson(Map<String, dynamic> json) =>
      SmartLifeTokenInfo(
        endpoint: (json['endpoint'] as String?) ?? SmartLifeImporter.loginHost,
        uid: (json['uid'] as String?) ?? '',
        accessToken: (json['accessToken'] as String?) ?? '',
        refreshToken: (json['refreshToken'] as String?) ?? '',
        expireTimeMs: (json['expireTimeMs'] as num?)?.toInt() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SmartLifeTokenInfo &&
          endpoint == other.endpoint &&
          uid == other.uid &&
          accessToken == other.accessToken &&
          refreshToken == other.refreshToken &&
          expireTimeMs == other.expireTimeMs;

  @override
  int get hashCode =>
      Object.hash(endpoint, uid, accessToken, refreshToken, expireTimeMs);
}

@immutable
class SmartLifeImportedDevice {
  const SmartLifeImportedDevice({
    required this.id,
    required this.name,
    required this.localKey,
    required this.category,
    required this.roomName,
    required this.channels,
    this.lanIp = '',
  });

  final String id;
  final String name;
  final String localKey;
  final String category;
  final String roomName;
  final List<ChannelConfig> channels;
  final String lanIp;
}

@immutable
class SmartLifeHome {
  const SmartLifeHome({required this.homeId, required this.name});
  final int homeId;
  final String name;
}

@immutable
class SmartLifePairingToken {
  const SmartLifePairingToken({
    required this.region,
    required this.token,
    required this.secret,
    required this.homeId,
  });

  final String region;
  final String token;
  final String secret;
  final int homeId;

  String get compositeToken => '$region$token$secret';
}

@immutable
class DeviceLocalStrategy {
  const DeviceLocalStrategy({
    this.shutterControlDp = 1,
    this.shutterOpenValue = 'open',
    this.shutterCloseValue = 'close',
    this.shutterStopValue = 'stop',
    this.shutterSupportsPosition = false,
  });

  final int shutterControlDp;
  final String shutterOpenValue;
  final String shutterCloseValue;
  final String shutterStopValue;
  final bool shutterSupportsPosition;
}

enum QrPollStatus { pending, authorized, expired, failed }

@immutable
class QrLoginPollResult {
  const QrLoginPollResult({
    required this.status,
    this.tokenInfo,
    this.errorCode = '',
    this.errorMessage,
  });
  final QrPollStatus status;
  final SmartLifeTokenInfo? tokenInfo;
  final String errorCode;
  final String? errorMessage;
}

class SmartLifeImporter {
  SmartLifeImporter._();

  static String sanitizeUserCode(String raw) => raw.replaceAll(RegExp(r'\s+'), '');

  static const String loginHost = 'https://apigw.iotbing.com';
  static const String clientId = 'HA_3y9q4ak7g4ephrvke';
  static const String schema = 'haauthorize';
  static const int _httpTimeoutMs = 8000;
  static const int _tokenRefreshMarginMs = 60000;
  static const int _defaultTokenTtlSec = 3600;
  static const int _gcmNonceLen = 12;
  static const int _secretHexLen = 16;
  static const int _powerStripMinChannels = 3;

  static const String _nonceAlphabet =
      'ABCDEFGHJKMNPQRSTWXYZabcdefhijkmnprstwxyz2345678';
  static const List<String> _orderedSignKeys = [
    'X-appKey',
    'X-requestId',
    'X-sid',
    'X-time',
    'X-token',
  ];

  static final Map<String, Future<SmartLifeTokenInfo>> _inFlightRefreshes = {};

  static Future<String> requestQrToken(String userCode) async {
    final clean = sanitizeUserCode(userCode);
    if (clean.isEmpty) {
      throw TuyaApiException('Veuillez saisir votre Code utilisateur.');
    }
    final encodedCode = Uri.encodeQueryComponent(clean);
    final url =
        '$loginHost/v1.0/m/life/home-assistant/qrcode/tokens?clientid=$clientId&usercode=$encodedCode&schema=$schema';
    final rawBody = await TuyaTransport.executeHttpRequest(
      method: 'POST',
      urlStr: url,
      headers: const {},
      body: null,
      timeoutMs: _httpTimeoutMs,
    );
    final root = TuyaJsonCodec.requireApiSuccess(
      rawBody,
      'Impossible de générer le QR Code Smart Life',
    );
    final result = root['result'];
    final qr = result is Map ? result['qrcode']?.toString() : null;
    if (qr == null || qr.isEmpty) {
      throw StateError('QR Code absent de la réponse');
    }
    return qr;
  }

  static Future<QrLoginPollResult> pollLoginStatus(
    String qrcode,
    String userCode,
  ) async {
    final clean = sanitizeUserCode(userCode);
    final encodedQr = Uri.encodeComponent(qrcode);
    final encodedCode = Uri.encodeQueryComponent(clean);
    final url =
        '$loginHost/v1.0/m/life/home-assistant/qrcode/tokens/$encodedQr?clientid=$clientId&usercode=$encodedCode';
    final rawBody = await TuyaTransport.executeHttpRequest(
      method: 'GET',
      urlStr: url,
      headers: const {},
      timeoutMs: _httpTimeoutMs,
    );
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty) {
      throw TuyaApiException('Réponse invalide du serveur Smart Life.');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      throw TuyaApiException('Réponse invalide du serveur Smart Life.');
    }
    if (decoded is! Map) {
      return const QrLoginPollResult(status: QrPollStatus.pending);
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['success'] != true) {
      final code = map['code']?.toString().trim() ?? '';
      final msg = map['msg']?.toString().trim() ?? '';
      final upper = code.toUpperCase();
      final lower = msg.toLowerCase();
      if (upper.contains('EXPIRE') ||
          upper == 'QR_CODE_INVALID' ||
          upper == 'QRCODE_INVALID' ||
          (lower.contains('qr') && lower.contains('expir'))) {
        return QrLoginPollResult(
          status: QrPollStatus.expired,
          errorCode: code,
          errorMessage: TuyaJsonCodec.translateApiError(
            code: code,
            rawMessage: msg,
            fallback: 'Le QR Code a expiré. Générez-en un nouveau.',
          ),
        );
      }
      if (upper == 'USERCODE_INCORRECT' ||
          lower.contains('user code incorrect')) {
        return QrLoginPollResult(
          status: QrPollStatus.failed,
          errorCode: code,
          errorMessage: TuyaJsonCodec.translateApiError(
            code: code,
            rawMessage: msg,
            fallback: 'Code utilisateur invalide.',
          ),
        );
      }
      return const QrLoginPollResult(status: QrPollStatus.pending);
    }
    final result = map['result'];
    if (result is! Map) {
      return const QrLoginPollResult(status: QrPollStatus.pending);
    }
    final accessToken = result['access_token']?.toString();
    final refreshToken = result['refresh_token']?.toString();
    if (accessToken == null ||
        accessToken.isEmpty ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      return const QrLoginPollResult(status: QrPollStatus.pending);
    }
    var endpoint = result['endpoint']?.toString().trim() ?? '';
    if (endpoint.isEmpty) endpoint = loginHost;
    if (!endpoint.startsWith('http://') && !endpoint.startsWith('https://')) {
      endpoint = 'https://$endpoint';
    }
    var nowMs =
        (map['t'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    if (nowMs < 100000000000) nowMs *= 1000;
    final expireSec =
        (result['expire_time'] as num?)?.toInt() ?? _defaultTokenTtlSec;
    final tokenInfo = SmartLifeTokenInfo(
      endpoint: endpoint,
      uid: result['uid']?.toString() ?? '',
      accessToken: accessToken,
      refreshToken: refreshToken,
      expireTimeMs: nowMs + expireSec * 1000,
    );
    return QrLoginPollResult(
      status: QrPollStatus.authorized,
      tokenInfo: tokenInfo,
    );
  }

  static Future<SmartLifeTokenInfo?> pollLoginResult(
    String qrcode,
    String userCode,
  ) async {
    final res = await pollLoginStatus(qrcode, userCode);
    return res.tokenInfo;
  }

  static Future<SmartLifeTokenInfo> refreshTokenIfNeeded(
    SmartLifeTokenInfo tokenInfo,
    void Function(SmartLifeTokenInfo updated) onTokenUpdated,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (tokenInfo.expireTimeMs - _tokenRefreshMarginMs > now) {
      return Future.value(tokenInfo);
    }
    final key = tokenInfo.refreshToken;
    final existing = _inFlightRefreshes[key];
    if (existing != null) {
      return existing.then((updated) {
        onTokenUpdated(updated);
        return updated;
      });
    }

    final future = _performTokenRefresh(tokenInfo, onTokenUpdated);
    _inFlightRefreshes[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlightRefreshes[key], future)) {
        _inFlightRefreshes.remove(key);
      }
    });
  }

  static Future<SmartLifeTokenInfo> _performTokenRefresh(
    SmartLifeTokenInfo tokenInfo,
    void Function(SmartLifeTokenInfo updated) onTokenUpdated,
  ) async {
    final encodedRefresh = Uri.encodeComponent(tokenInfo.refreshToken);
    final resp = await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'GET',
      path: '/v1.0/m/token/$encodedRefresh',
    );
    final result = resp['result'];
    if (result is! Map) {
      throw StateError('Réponse de renouvellement de jeton invalide');
    }
    final accessToken = result['accessToken']?.toString();
    final refreshToken = result['refreshToken']?.toString();
    if (accessToken == null ||
        accessToken.isEmpty ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      throw StateError('Jeton Smart Life manquant après renouvellement');
    }
    final expireSec =
        (result['expireTime'] as num?)?.toInt() ?? _defaultTokenTtlSec;
    final updated = SmartLifeTokenInfo(
      endpoint: tokenInfo.endpoint,
      uid: result['uid']?.toString() ?? tokenInfo.uid,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expireTimeMs: DateTime.now().millisecondsSinceEpoch + expireSec * 1000,
    );
    onTokenUpdated(updated);
    return updated;
  }

  static Future<List<SmartLifeHome>> fetchHomes(
    SmartLifeTokenInfo tokenInfo,
  ) async {
    final resp = await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'GET',
      path: '/v1.0/m/life/users/homes',
    );
    final result = resp['result'];
    if (result is! List) return const [];
    final homes = <SmartLifeHome>[];
    for (final item in result) {
      if (item is! Map) continue;
      final rawId = item['ownerId'] ?? item['groupId'] ?? item['homeId'];
      final homeId = rawId is num ? rawId.toInt() : int.tryParse('$rawId');
      if (homeId == null) continue;
      homes.add(
        SmartLifeHome(
          homeId: homeId,
          name: item['name']?.toString().trim().isNotEmpty == true
              ? item['name'].toString()
              : 'Maison',
        ),
      );
    }
    return homes;
  }

  static Future<SmartLifePairingToken> createPairingToken(
    SmartLifeTokenInfo tokenInfo,
    int homeId,
  ) async {
    final fallbackRegion = inferRegionFromEndpoint(tokenInfo.endpoint);
    final bodyJson = jsonEncode({'homeId': homeId, 'gid': homeId});
    final paramsJson = jsonEncode({'homeId': '$homeId'});

    final attempts = <({String method, String path, String? params, String? body})>[
      (
        method: 'POST',
        path: '/v1.0/m/life/devices/pairing/token',
        params: null,
        body: bodyJson,
      ),
      (
        method: 'POST',
        path: '/v1.0/m/life/ha/home/pairing/token',
        params: null,
        body: bodyJson,
      ),
      (
        method: 'GET',
        path: '/v1.0/m/life/devices/pairing/token',
        params: paramsJson,
        body: null,
      ),
    ];

    Object? lastError;
    for (final attempt in attempts) {
      try {
        final resp = await _customerRequest(
          tokenInfo: tokenInfo,
          method: attempt.method,
          path: attempt.path,
          paramsJson: attempt.params,
          bodyJson: attempt.body,
        );
        final res = resp['result'];
        if (res is Map<String, dynamic>) {
          final parsed = parsePairingTokenResult(
            res,
            homeId: homeId,
            fallbackRegion: fallbackRegion,
          );
          if (parsed != null) return parsed;
        }
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError is TuyaApiException) {
      final msg = lastError.message.toLowerCase();
      if (msg.contains('expir') || msg.contains('token')) {
        throw lastError;
      }
    }
    throw TuyaApiException(
      'La création automatique du jeton d\'appairage a échoué. Reconnectez votre compte Smart Life ou utilisez un jeton d\'appairage manuel.',
    );
  }

  static SmartLifePairingToken? parsePairingTokenResult(
    Map<String, dynamic> obj, {
    required int homeId,
    required String fallbackRegion,
  }) {
    final token = obj['token']?.toString().trim() ?? '';
    if (token.isEmpty) return null;
    final secret = obj['secret']?.toString().trim() ?? '';
    final region = obj['region']?.toString().trim();
    return SmartLifePairingToken(
      region: (region != null && region.isNotEmpty) ? region : fallbackRegion,
      token: token,
      secret: secret,
      homeId: homeId,
    );
  }

  static String inferRegionFromEndpoint(String endpoint) {
    final lower = endpoint.toLowerCase();
    if (lower.contains('tuyaeu') ||
        lower.contains('-eu') ||
        lower.contains('-we') ||
        lower.contains('eu.')) {
      return 'EU';
    }
    if (lower.contains('tuyaus') ||
        lower.contains('-us') ||
        lower.contains('-az') ||
        lower.contains('us.')) {
      return 'AZ';
    }
    if (lower.contains('tuyain') ||
        lower.contains('-in') ||
        lower.contains('in.')) {
      return 'IN';
    }
    if (lower.contains('tuyacn') ||
        lower.contains('-cn') ||
        lower.contains('-ay') ||
        lower.contains('cn.')) {
      return 'AY';
    }
    return 'EU';
  }

  static Future<List<SmartLifeImportedDevice>> pollActivatedDevices({
    required SmartLifeTokenInfo tokenInfo,
    required String token,
    required Set<String> existingDeviceIds,
    required int homeId,
  }) async {
    final cleanToken = token.trim();
    final tokenEndpointDevices = <SmartLifeImportedDevice>[];
    if (cleanToken.isNotEmpty) {
      try {
        final resp = await _customerRequest(
          tokenInfo: tokenInfo,
          method: 'GET',
          path:
              '/v1.0/m/life/devices/pairing/tokens/${Uri.encodeComponent(cleanToken)}',
          paramsJson: jsonEncode({'homeId': '$homeId'}),
        );
        final res = resp['result'];
        List<dynamic>? rawList;
        if (res is List) {
          rawList = res;
        } else if (res is Map) {
          rawList = (res['successDevices'] as List?) ?? (res['devices'] as List?);
        }
        if (rawList != null) {
          for (final item in rawList) {
            if (item is Map) {
              final dev = _parseImportedDevice(
                Map<String, dynamic>.from(item),
                'Maison',
              );
              if (dev != null) tokenEndpointDevices.add(dev);
            }
          }
        }
      } catch (_) {}
    }

    final fresh = tokenEndpointDevices
        .where(
          (d) => !existingDeviceIds.contains(d.id) && d.localKey.isNotEmpty,
        )
        .toList();
    if (fresh.isNotEmpty) return fresh;

    try {
      final all = homeId > 0
          ? await fetchDevicesForHome(tokenInfo, homeId)
          : await fetchAllDevices(tokenInfo);
      final diff =
          all.where((d) => !existingDeviceIds.contains(d.id)).toList();
      if (diff.isNotEmpty) return diff;
    } catch (_) {}

    return tokenEndpointDevices
        .where((d) => !existingDeviceIds.contains(d.id))
        .toList();
  }

  static Future<List<SmartLifeImportedDevice>> fetchDevicesForHome(
    SmartLifeTokenInfo tokenInfo,
    int homeId, {
    String homeName = 'Maison',
  }) async {
    final devResp = await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'GET',
      path: '/v1.0/m/life/ha/home/devices',
      paramsJson: jsonEncode({'homeId': '$homeId'}),
    );
    final devList = devResp['result'];
    if (devList is! List) return const [];
    final imported = <SmartLifeImportedDevice>[];
    for (final item in devList) {
      if (item is Map) {
        final parsed = _parseImportedDevice(
          Map<String, dynamic>.from(item),
          homeName,
        );
        if (parsed != null) imported.add(parsed);
      }
    }
    return imported;
  }

  static Future<List<SmartLifeImportedDevice>> fetchAllDevices(
    SmartLifeTokenInfo tokenInfo,
  ) async {
    final homesResp = await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'GET',
      path: '/v1.0/m/life/users/homes',
    );
    final homesRaw = homesResp['result'];
    if (homesRaw is! List) return const [];

    final imported = <SmartLifeImportedDevice>[];
    for (final h in homesRaw) {
      if (h is! Map) continue;
      final ownerId = h['ownerId']?.toString();
      if (ownerId == null || ownerId.isEmpty) continue;
      final homeName = h['name']?.toString().trim().isNotEmpty == true
          ? h['name'].toString()
          : 'Maison';
      final devResp = await _customerRequest(
        tokenInfo: tokenInfo,
        method: 'GET',
        path: '/v1.0/m/life/ha/home/devices',
        paramsJson: jsonEncode({'homeId': ownerId}),
      );
      final devList = devResp['result'];
      if (devList is! List) continue;
      for (final item in devList) {
        if (item is Map) {
          final parsed = _parseImportedDevice(
            Map<String, dynamic>.from(item),
            homeName,
          );
          if (parsed != null) imported.add(parsed);
        }
      }
    }
    return imported;
  }

  static Future<Map<String, Object?>> fetchDeviceStatus(
    SmartLifeTokenInfo tokenInfo,
    String deviceId,
  ) async {
    final resp = await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'GET',
      path: '/v1.0/m/life/ha/devices/detail',
      paramsJson: jsonEncode({'devIds': deviceId}),
    );
    final res = resp['result'];
    if (res is! List || res.isEmpty || res.first is! Map) {
      throw StateError('Appareil introuvable dans le cloud');
    }
    final statusList = (res.first as Map)['status'];
    if (statusList is! List) return const {};
    final map = <String, Object?>{};
    for (final s in statusList) {
      if (s is! Map) continue;
      final code = s['code']?.toString();
      if (code != null && code.isNotEmpty) {
        map[code] = s['value'];
      }
    }
    return map;
  }

  static Future<void> sendDeviceCommands(
    SmartLifeTokenInfo tokenInfo,
    String deviceId,
    List<MapEntry<String, Object?>> commands,
  ) async {
    final bodyJson = jsonEncode({
      'commands': [
        for (final c in commands) {'code': c.key, 'value': c.value},
      ],
    });
    await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'POST',
      path: '/v1.1/m/thing/${Uri.encodeComponent(deviceId)}/commands',
      bodyJson: bodyJson,
    );
  }

  static Future<DeviceLocalStrategy> fetchLocalStrategy(
    SmartLifeTokenInfo tokenInfo,
    String deviceId,
  ) async {
    final resp = await _customerRequest(
      tokenInfo: tokenInfo,
      method: 'GET',
      path: '/v1.0/m/life/devices/${Uri.encodeComponent(deviceId)}/status',
    );
    final result = resp['result'];
    if (result is! Map) return const DeviceLocalStrategy();
    final dtos = result['dpStatusRelationDTOS'];
    if (dtos is! List) return const DeviceLocalStrategy();

    var controlDp = 1;
    var openVal = 'open';
    var closeVal = 'close';
    var stopVal = 'stop';
    var supportsPosition = false;

    for (final item in dtos) {
      if (item is! Map) continue;
      final statusCode = item['statusCode']?.toString();
      final dpId = (item['dpId'] as num?)?.toInt();
      if (statusCode == 'percent_control' || statusCode == 'percent_state') {
        supportsPosition = true;
      }
      if (statusCode == 'control' && dpId != null) {
        controlDp = dpId;
        final enumMap = item['enumMappingMap'];
        if (enumMap is Map) {
          enumMap.forEach((rawDpVal, mappingObj) {
            final mappedVal = mappingObj is Map
                ? mappingObj['value']?.toString().toLowerCase()
                : null;
            if (mappedVal == 'open') openVal = rawDpVal.toString();
            if (mappedVal == 'close') closeVal = rawDpVal.toString();
            if (mappedVal == 'stop') stopVal = rawDpVal.toString();
          });
        }
      }
    }

    return DeviceLocalStrategy(
      shutterControlDp: controlDp,
      shutterOpenValue: openVal,
      shutterCloseValue: closeVal,
      shutterStopValue: stopVal,
      shutterSupportsPosition: supportsPosition,
    );
  }

  static List<ChannelConfig> parseChannelsFromStatus(List<dynamic>? statusList) {
    final list = <ChannelConfig>[];
    if (statusList != null) {
      for (final elem in statusList) {
        if (elem is! Map) continue;
        final code = elem['code']?.toString();
        if (code == null || code.isEmpty) continue;
        if (code == 'switch' || code == 'switch_1' || code == 'switch_led') {
          if (!list.any((c) => c.dpId == 1)) {
            list.add(ChannelConfig(dpId: 1, name: 'Principal', commandCode: code));
          }
        } else if (code.startsWith('switch_')) {
          final idx = int.tryParse(code.substring('switch_'.length));
          if (idx != null && !list.any((c) => c.dpId == idx)) {
            list.add(
              ChannelConfig(dpId: idx, name: 'Canal $idx', commandCode: code),
            );
          }
        }
      }
    }
    list.sort((a, b) => a.dpId.compareTo(b.dpId));
    if (list.isEmpty) {
      return const [
        ChannelConfig(dpId: 1, name: 'Principal', commandCode: 'switch_1'),
      ];
    }
    return list;
  }

  static SmartLifeImportedDevice? _parseImportedDevice(
    Map<String, dynamic> obj,
    String roomName,
  ) {
    final id = (obj['id'] ?? obj['devId'])?.toString() ?? '';
    if (id.isEmpty) return null;
    final rawIp = obj['ip']?.toString() ?? '';
    return SmartLifeImportedDevice(
      id: id,
      name: obj['name']?.toString().trim().isNotEmpty == true
          ? obj['name'].toString()
          : 'Appareil Tuya',
      localKey: (obj['local_key'] ?? obj['localKey'])?.toString() ?? '',
      category: obj['category']?.toString().isNotEmpty == true
          ? obj['category'].toString()
          : 'cz',
      roomName: roomName,
      channels: parseChannelsFromStatus(obj['status'] as List?),
      lanIp: TuyaTransport.isPrivateLanIp(rawIp) ? rawIp : '',
    );
  }

  static Future<Map<String, dynamic>> _customerRequest({
    required SmartLifeTokenInfo tokenInfo,
    required String method,
    required String path,
    String? paramsJson,
    String? bodyJson,
  }) async {
    final rid = _randomUuidV4();
    final hashKey = TuyaCrypto.toHexString(
      TuyaCrypto.md5(utf8.encode(rid + tokenInfo.refreshToken)),
    );
    final secret = generateSecret(rid, hashKey);

    final queryEncdata =
        (paramsJson != null && paramsJson.isNotEmpty)
            ? aesGcmEncrypt(paramsJson, secret)
            : '';
    final url = queryEncdata.isNotEmpty
        ? '${tokenInfo.endpoint}$path?encdata=${Uri.encodeQueryComponent(queryEncdata)}'
        : '${tokenInfo.endpoint}$path';

    final bodyEncdata =
        (bodyJson != null && bodyJson.isNotEmpty)
            ? aesGcmEncrypt(bodyJson, secret)
            : '';
    final httpBody =
        bodyEncdata.isNotEmpty ? '{"encdata":"$bodyEncdata"}' : null;

    final headers = <String, String>{
      'X-appKey': clientId,
      'X-requestId': rid,
      'X-sid': '',
      'X-time': DateTime.now().millisecondsSinceEpoch.toString(),
      'X-token': tokenInfo.accessToken,
    };
    headers['X-sign'] = restfulSign(hashKey, queryEncdata, bodyEncdata, headers);

    final rawBody = await TuyaTransport.executeHttpRequest(
      method: method,
      urlStr: url,
      headers: headers,
      body: httpBody,
      timeoutMs: _httpTimeoutMs,
    );
    final root = TuyaJsonCodec.requireApiSuccess(
      rawBody,
      'Erreur API Tuya / Smart Life',
    );
    final rawResult = root['result'];
    if (rawResult == null) return {'success': true};
    final resolvedResult = (rawResult is String && rawResult.isNotEmpty)
        ? jsonDecode(aesGcmDecrypt(rawResult, secret))
        : rawResult;
    return {'success': true, 'result': resolvedResult};
  }

  static String generateSecret(String rid, String hashKey) =>
      TuyaCrypto.toHexString(
        TuyaCrypto.hmacSha256(
          utf8.encode(hashKey),
          utf8.encode(rid),
        ),
      ).substring(0, _secretHexLen);

  static String aesGcmEncrypt(String rawJson, String secret) {
    final rng = TuyaCrypto.secureRandom;
    final nonceBytes = Uint8List(_gcmNonceLen);
    for (var i = 0; i < _gcmNonceLen; i++) {
      nonceBytes[i] = _nonceAlphabet.codeUnitAt(rng.nextInt(_nonceAlphabet.length));
    }
    final encrypted = TuyaCrypto.aesGcmEncrypt(
      utf8.encode(rawJson),
      utf8.encode(secret),
      nonceBytes,
    );
    return base64Encode(nonceBytes) + base64Encode(encrypted);
  }

  static String aesGcmDecrypt(String cipherBase64, String secret) {
    final decoded = base64Decode(cipherBase64);
    if (decoded.length <= _gcmNonceLen) {
      throw ArgumentError('Charge AES-GCM invalide');
    }
    final plain = TuyaCrypto.aesGcmDecrypt(
      decoded,
      utf8.encode(secret),
      decoded,
      offset: _gcmNonceLen,
      length: decoded.length - _gcmNonceLen,
      ivOffset: 0,
      ivLength: _gcmNonceLen,
    );
    return utf8.decode(plain);
  }

  static String restfulSign(
    String hashKey,
    String queryEncdata,
    String bodyEncdata,
    Map<String, String> headers,
  ) {
    final sb = StringBuffer();
    var hasHeader = false;
    for (final key in _orderedSignKeys) {
      final value = headers[key];
      if (value != null && value.isNotEmpty) {
        if (hasHeader) {
          sb.write('||');
        } else {
          hasHeader = true;
        }
        sb
          ..write(key)
          ..write('=')
          ..write(value);
      }
    }
    sb
      ..write(queryEncdata)
      ..write(bodyEncdata);
    return TuyaCrypto.toHexString(
      TuyaCrypto.hmacSha256(
        utf8.encode(sb.toString()),
        utf8.encode(hashKey),
      ),
    );
  }

  static DeviceType mapCategoryToDeviceType(
    String category,
    List<int> switchChannels,
  ) {
    switch (category.toLowerCase()) {
      case 'cl':
      case 'clkg':
      case 'mc':
        return DeviceType.rollerShutter;
      case 'pc':
        return DeviceType.powerStrip;
      case 'kg':
      case 'tdq':
        return switchChannels.length >= _powerStripMinChannels
            ? DeviceType.powerStrip
            : DeviceType.wallSwitch;
      default:
        return switchChannels.length >= _powerStripMinChannels
            ? DeviceType.powerStrip
            : DeviceType.smartPlug;
    }
  }

  static String _randomUuidV4() {
    final b = Uint8List(16);
    final rng = TuyaCrypto.secureRandom;
    for (var i = 0; i < 16; i++) {
      b[i] = rng.nextInt(256);
    }
    b[6] = (b[6] & 0x0F) | 0x40;
    b[8] = (b[8] & 0x3F) | 0x80;
    final hex = TuyaCrypto.toHexString(b);
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}
