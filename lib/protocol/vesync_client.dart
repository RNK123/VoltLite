import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../model/device_models.dart';

part 'vesync_parsers.dart';

@immutable
class PurifierTimerInfo {
  const PurifierTimerInfo({
    this.id = '',
    this.remainingSeconds = 0,
    this.totalSeconds = 0,
    this.action = 'off',
  });

  final String id;
  final int remainingSeconds;
  final int totalSeconds;
  final String action;
}

@immutable
class PurifierStatusSnapshot {
  const PurifierStatusSnapshot({
    required this.state,
    required this.latencyMs,
  });

  final AirPurifierState state;
  final int latencyMs;
}

typedef VeSyncHttpTransport = Future<String> Function(String url, String body);

class VeSyncException implements Exception {
  const VeSyncException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Pure-Dart VeSync v3 cloud client for Levoit / VeSync air purifiers
/// (Core 200S/300S/400S/600S, Vital, Everest, LV-PUR).
class VeSyncClient {
  VeSyncClient({
    VeSyncHttpTransport? transport,
    String Function()? timeZoneProvider,
    String Function()? deviceModelProvider,
  })  : _transport = transport,
        _timeZoneProvider = timeZoneProvider ?? _defaultTimeZone,
        _deviceModelProvider = deviceModelProvider ?? _defaultDeviceModel;

  static const String baseUrlEu = 'https://smartapi.vesync.eu';
  static const String baseUrlUs = 'https://smartapi.vesync.com';
  static const String appVersion = '5.6.60';
  static const String clientVersion = 'VeSync 5.6.60';
  static const String clientType = 'vesyncApp';
  static const String phoneBrand = 'VoltLite';
  static const String phoneOs = 'Android';
  static const String appId = 'eldodkfj';
  static const String acceptLanguage = 'en';
  static const String fallbackTimeZone = 'Europe/Paris';
  static const int crossRegionCode = -11260022;

  static const String _authStep1Path =
      '/globalPlatform/api/accountAuth/v1/authByPWDOrOTM';
  static const String _authStep2Path =
      '/user/api/accountManage/v1/loginByAuthorizeCode4Vesync';
  static const String _deviceListPath = '/cloud/v1/deviceManaged/devices';
  static const String _bypassV2Path = '/cloud/v2/deviceManaged/bypassV2';

  static const int _connectTimeoutMs = 8000;
  static const int _readTimeoutMs = 10000;
  static const int _maxResponseBytes = 2 * 1024 * 1024;

  static const Set<String> _usCountries = {'US', 'CA', 'MX', 'JP'};
  static const List<String> _purifierMarkers = [
    'core',
    'lap-',
    'vital',
    'lv-pur',
    'everest',
  ];

  final VeSyncHttpTransport? _transport;
  final String Function() _timeZoneProvider;
  final String Function() _deviceModelProvider;
  HttpClient? _sharedHttpClient;

  void close() {
    _sharedHttpClient?.close(force: true);
    _sharedHttpClient = null;
  }

  Future<VeSyncTokenInfo> login({
    required String email,
    required String password,
    String countryCode = 'FR',
    VeSyncTokenInfo? previous,
  }) async {
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty) {
      throw const VeSyncException('Veuillez saisir votre email VeSync.');
    }
    if (password.isEmpty) {
      throw const VeSyncException('Veuillez saisir votre mot de passe VeSync.');
    }

    final cc = countryCode.trim().isEmpty
        ? 'FR'
        : countryCode.trim().toUpperCase();
    final tz = _timeZone();
    final prevTerminal = previous?.terminalId.trim() ?? '';
    final terminalId = prevTerminal.isNotEmpty
        ? prevTerminal
        : buildTerminalId(_deviceModelProvider(), _randomHex(16));

    final initialBase = baseUrlFor(cc);
    final step1Body = jsonEncode({
      'email': cleanEmail,
      'password': md5Hex(password),
      'method': 'authByPWDOrOTM',
      'acceptLanguage': acceptLanguage,
      'accountID': '',
      'authProtocolType': 'generic',
      'clientInfo': phoneBrand,
      'clientType': clientType,
      'clientVersion': clientVersion,
      'debugMode': false,
      'osInfo': phoneOs,
      'terminalId': terminalId,
      'timeZone': tz,
      'token': '',
      'userCountryCode': cc,
      'appID': appId,
      'sourceAppID': appId,
      'traceId': traceId(),
    });

    final step1 = _decodeJsonMap(await _post('$initialBase$_authStep1Path', step1Body));
    final step1Code = _asInt(step1['code'], -1);
    if (step1Code != 0) {
      throw VeSyncException(_loginErrorMessage(step1Code, _errorText(step1)));
    }
    final step1Result = _asMap(step1['result']);
    if (step1Result == null) {
      throw const VeSyncException(
        'Réponse VeSync invalide (résultat manquant).',
      );
    }
    final accountIdFromStep1 = _asString(step1Result['accountID']).isNotEmpty
        ? _asString(step1Result['accountID'])
        : _asString(step1Result['accountId']);
    final authorizeCode = _asString(step1Result['authorizeCode']);
    if (authorizeCode.isEmpty) {
      throw const VeSyncException('Code d\'autorisation VeSync manquant.');
    }

    var activeBase = initialBase;
    var currentRegion = resolveRegion(cc);
    var crossCountry = cc;
    var step2 = await _postLoginStep2(
      baseUrl: activeBase,
      authorizeCode: authorizeCode,
      terminalId: terminalId,
      tz: tz,
      countryCode: cc,
    );
    var step2Code = _asInt(step2['code'], -1);
    if (step2Code == crossRegionCode) {
      final crossResult = _asMap(step2['result']) ?? const <String, dynamic>{};
      final bizToken = _asString(crossResult['bizToken']).isNotEmpty
          ? _asString(crossResult['bizToken'])
          : _asString(crossResult['token']);
      final resultCountry = _asString(crossResult['countryCode']).isNotEmpty
          ? _asString(crossResult['countryCode'])
          : cc;
      final resultRegion = _asString(crossResult['currentRegion']);
      crossCountry = resultCountry;
      currentRegion = resolveRegion(resultCountry, currentRegion: resultRegion);
      activeBase = baseUrlForRegion(currentRegion);
      step2 = await _postLoginStep2(
        baseUrl: activeBase,
        authorizeCode: authorizeCode,
        terminalId: terminalId,
        tz: tz,
        countryCode: cc,
        bizToken: bizToken,
        regionChange: 'lastRegion',
      );
      step2Code = _asInt(step2['code'], -1);
    }
    if (step2Code != 0) {
      throw VeSyncException(_loginErrorMessage(step2Code, _errorText(step2)));
    }

    final result2 = _asMap(step2['result']);
    if (result2 == null) {
      throw const VeSyncException('Réponse de connexion VeSync invalide.');
    }
    final token = _asString(result2['token']);
    if (token.isEmpty) {
      throw const VeSyncException('Jeton VeSync manquant dans la réponse.');
    }
    final accountId = _asString(result2['accountID']).isNotEmpty
        ? _asString(result2['accountID'])
        : (_asString(result2['accountId']).isNotEmpty
            ? _asString(result2['accountId'])
            : accountIdFromStep1);
    final rawFinalCountry = _asString(result2['countryCode']);
    final finalCountry =
        (rawFinalCountry.isNotEmpty ? rawFinalCountry : crossCountry)
            .toUpperCase();
    final finalRegion = currentRegion == 'US'
        ? 'US'
        : resolveRegion(finalCountry);

    return VeSyncTokenInfo(
      email: cleanEmail,
      accountId: accountId,
      token: token,
      countryCode: finalCountry.isNotEmpty ? finalCountry : 'FR',
      region: finalRegion,
      terminalId: terminalId,
      timeZone: tz,
    );
  }

  Future<List<VeSyncImportedDevice>> fetchDevices(VeSyncTokenInfo token) async {
    if (!token.isValid) {
      throw const VeSyncException(
        'Session VeSync invalide, veuillez vous reconnecter.',
      );
    }
    final body = jsonEncode({
      'token': token.token,
      'accountID': token.accountId,
      'timeZone': token.timeZone.trim().isNotEmpty
          ? token.timeZone
          : _timeZone(),
      'method': 'devices',
      'pageNo': 1,
      'pageSize': 100,
      'appVersion': appVersion,
      'phoneBrand': phoneBrand,
      'phoneOS': phoneOs,
      'acceptLanguage': acceptLanguage,
      'traceId': traceId(),
    });
    final raw = await _post('${baseUrlForToken(token)}$_deviceListPath', body);
    return parseDevicesResponse(raw, region: token.region);
  }

  Future<PurifierStatusSnapshot> fetchPurifierStatus(
    VeSyncTokenInfo token,
    DeviceConfig device,
  ) async {
    final sw = Stopwatch()..start();
    final statusFuture =
        _executeBypassRaw(token, device, 'getPurifierStatus', const {}).then((inner) {
      sw.stop();
      return (
        parsePurifierStatusFromInner(inner),
        sw.elapsedMilliseconds.clamp(1, 9999),
      );
    });
    final timerFuture = _executeBypassRaw(token, device, 'getTimer', const {})
        .then(parseTimerFromInner)
        .catchError((_) => const PurifierTimerInfo());

    final results = await Future.wait<Object>([statusFuture, timerFuture]);
    final (baseState, rtt) = results[0] as (AirPurifierState, int);
    final timer = results[1] as PurifierTimerInfo;
    return PurifierStatusSnapshot(
      state: baseState.copyWith(
        timerRemainingSec: timer.remainingSeconds,
        timerTotalSec: timer.totalSeconds,
        timerId: timer.id,
      ),
      latencyMs: rtt,
    );
  }

  Future<void> setPower(
    VeSyncTokenInfo token,
    DeviceConfig device,
    bool enabled,
  ) async {
    await _executeBypassRaw(
      token,
      device,
      'setSwitch',
      {'enabled': enabled, 'id': 0},
    );
  }

  Future<void> setMode(
    VeSyncTokenInfo token,
    DeviceConfig device,
    String mode, {
    int currentLevel = 1,
  }) async {
    final normalized = mode.trim().toLowerCase();
    if (normalized == 'manual') {
      await setFanLevel(token, device, currentLevel.clamp(1, 4));
    } else if (normalized == 'sleep') {
      await _executeBypassRaw(
        token,
        device,
        'setPurifierMode',
        const {'mode': 'sleep'},
      );
    } else {
      await _executeBypassRaw(
        token,
        device,
        'setPurifierMode',
        const {'mode': 'auto'},
      );
    }
  }

  Future<void> setFanLevel(
    VeSyncTokenInfo token,
    DeviceConfig device,
    int level,
  ) async {
    await _executeBypassRaw(
      token,
      device,
      'setLevel',
      {'id': 0, 'level': level.clamp(1, 4), 'type': 'wind'},
    );
  }

  Future<void> setDisplay(
    VeSyncTokenInfo token,
    DeviceConfig device,
    bool state,
  ) async {
    await _executeBypassRaw(
      token,
      device,
      'setDisplay',
      {'state': state},
    );
  }

  Future<void> setChildLock(
    VeSyncTokenInfo token,
    DeviceConfig device,
    bool locked,
  ) async {
    await _executeBypassRaw(
      token,
      device,
      'setChildLock',
      {'child_lock': locked},
    );
  }

  Future<void> setAutoPreference(
    VeSyncTokenInfo token,
    DeviceConfig device,
    String type,
    int roomSize,
  ) async {
    final lower = type.trim().toLowerCase();
    final normalized = switch (lower) {
      'efficient' => 'efficient',
      'quiet' => 'quiet',
      _ => 'default',
    };
    await _executeBypassRaw(
      token,
      device,
      'setAutoPreference',
      {
        'type': normalized,
        'room_size': roomSize <= 0 ? 800 : roomSize,
      },
    );
  }

  Future<String?> setTimer(
    VeSyncTokenInfo token,
    DeviceConfig device,
    int totalSeconds,
  ) async {
    final inner = await _executeBypassRaw(
      token,
      device,
      'addTimer',
      {'action': 'off', 'total': totalSeconds < 1 ? 1 : totalSeconds},
    );
    final id = _asString(inner?['id']);
    return id.isNotEmpty ? id : null;
  }

  Future<void> clearTimer(
    VeSyncTokenInfo token,
    DeviceConfig device, {
    String? timerId,
  }) async {
    var id = timerId?.trim() ?? '';
    if (id.isEmpty) {
      try {
        final inner = await _executeBypassRaw(
          token,
          device,
          'getTimer',
          const {},
        );
        id = parseTimerFromInner(inner).id;
      } catch (_) {}
    }
    if (id.isNotEmpty) {
      await _executeBypassRaw(token, device, 'delTimer', {'id': id});
    }
  }

  Future<void> resetFilter(
    VeSyncTokenInfo token,
    DeviceConfig device,
  ) async {
    await _executeBypassRaw(token, device, 'resetFilter', const {});
  }

  Map<String, dynamic> buildBypassBody(
    VeSyncTokenInfo token,
    DeviceConfig device,
    String payloadMethod,
    Map<String, dynamic> data,
  ) {
    final cid = device.vesyncCid.trim().isNotEmpty
        ? device.vesyncCid.trim()
        : device.deviceId;
    final configModule = device.vesyncConfigModule.trim().isNotEmpty
        ? device.vesyncConfigModule.trim()
        : (device.vesyncDeviceType.trim().isNotEmpty
            ? device.vesyncDeviceType.trim()
            : 'Core400S');
    return {
      'acceptLanguage': acceptLanguage,
      'accountID': token.accountId,
      'appVersion': appVersion,
      'cid': cid,
      'configModule': configModule,
      'configModel': configModule,
      'deviceId': cid,
      'debugMode': false,
      'method': 'bypassV2',
      'phoneBrand': phoneBrand,
      'phoneOS': phoneOs,
      'traceId': traceId(),
      'timeZone':
          token.timeZone.trim().isNotEmpty ? token.timeZone : _timeZone(),
      'token': token.token,
      'userCountryCode':
          token.countryCode.trim().isNotEmpty ? token.countryCode : 'FR',
      'payload': {
        'method': payloadMethod,
        'source': 'APP',
        'data': data,
      },
    };
  }

  Future<Map<String, dynamic>> _postLoginStep2({
    required String baseUrl,
    required String authorizeCode,
    required String terminalId,
    required String tz,
    required String countryCode,
    String? bizToken,
    String? regionChange,
  }) async {
    final body = <String, dynamic>{
      'method': 'loginByAuthorizeCode4Vesync',
      'authorizeCode': authorizeCode,
      'acceptLanguage': acceptLanguage,
      'accountID': '',
      'clientInfo': phoneBrand,
      'clientType': clientType,
      'clientVersion': clientVersion,
      'debugMode': false,
      'emailSubscriptions': false,
      'osInfo': phoneOs,
      'terminalId': terminalId,
      'timeZone': tz,
      'token': '',
      'userCountryCode': countryCode,
      'traceId': traceId(),
      if (bizToken != null && bizToken.isNotEmpty) 'bizToken': bizToken,
      if (regionChange != null && regionChange.isNotEmpty)
        'regionChange': regionChange,
    };
    final raw = await _post('$baseUrl$_authStep2Path', jsonEncode(body));
    return _decodeJsonMap(raw);
  }

  Future<Map<String, dynamic>?> _executeBypassRaw(
    VeSyncTokenInfo token,
    DeviceConfig device,
    String payloadMethod,
    Map<String, dynamic> data,
  ) async {
    if (!token.isValid) {
      throw const VeSyncException(
        'Session VeSync invalide, veuillez vous reconnecter.',
      );
    }
    final body = jsonEncode(buildBypassBody(token, device, payloadMethod, data));
    final raw = await _post('${baseUrlForToken(token)}$_bypassV2Path', body);
    final root = _decodeJsonMap(raw);
    final outerCode = _asInt(root['code'], -1);
    if (outerCode != 0) {
      throw VeSyncException(
        _commandErrorMessage(payloadMethod, outerCode, _errorText(root)),
      );
    }
    final result = _asMap(root['result']);
    if (result == null) {
      throw VeSyncException('Réponse VeSync invalide ($payloadMethod).');
    }
    final innerCode = _asInt(result['code'], -1);
    if (innerCode != 0) {
      throw VeSyncException(
        _commandErrorMessage(payloadMethod, innerCode, _errorText(result)),
      );
    }
    return _asMap(result['result']);
  }

  Future<String> _post(String url, String body) async {
    try {
      final custom = _transport;
      if (custom != null) return await custom(url, body);
      return await _defaultPost(url, body);
    } on VeSyncException {
      rethrow;
    } catch (e) {
      final raw = '$e';
      if (raw.contains('HTTP ')) {
        throw VeSyncException('Serveur VeSync indisponible ($raw).');
      }
      throw const VeSyncException(
        'Impossible de contacter les serveurs VeSync. Vérifiez votre connexion Internet.',
      );
    }
  }

  Future<String> _defaultPost(String url, String body) async {
    final client = _sharedHttpClient ??= HttpClient()
      ..connectionTimeout = const Duration(milliseconds: _connectTimeoutMs)
      ..idleTimeout = const Duration(seconds: 30);
    final req = await client
        .postUrl(Uri.parse(url))
        .timeout(const Duration(milliseconds: _connectTimeoutMs));
    req.followRedirects = false;
    req.headers.set(
      HttpHeaders.contentTypeHeader,
      'application/json; charset=UTF-8',
    );
    req.headers.set(HttpHeaders.userAgentHeader, 'okhttp/3.12.1');
    req.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
    req.add(utf8.encode(body));

    final resp = await req
        .close()
        .timeout(const Duration(milliseconds: _readTimeoutMs));
    final builder = BytesBuilder(copy: false);
    await for (final chunk
        in resp.timeout(const Duration(milliseconds: _readTimeoutMs))) {
      builder.add(chunk);
      if (builder.length > _maxResponseBytes) {
        throw const VeSyncException('Réponse VeSync trop volumineuse.');
      }
    }
    final text = utf8.decode(builder.toBytes(), allowMalformed: true);
    if (resp.statusCode < 200 || resp.statusCode > 299) {
      throw HttpException('HTTP ${resp.statusCode}');
    }
    return text;
  }

  String _timeZone() {
    final tz = _timeZoneProvider().trim();
    return tz.isNotEmpty ? tz : fallbackTimeZone;
  }

  static String md5Hex(String input) =>
      md5.convert(utf8.encode(input)).toString();

  static String buildTerminalId(String model, String seed) =>
      '2${md5Hex('voltlite-$model-$seed')}';

  static String resolveRegion(String countryCode, {String? currentRegion}) {
    final c = countryCode.trim().toUpperCase();
    final r = currentRegion?.trim().toUpperCase() ?? '';
    return (r == 'US' || _usCountries.contains(c)) ? 'US' : 'EU';
  }

  static String baseUrlForRegion(String region) =>
      region.trim().toUpperCase() == 'US' ? baseUrlUs : baseUrlEu;

  static String baseUrlFor(String countryCode, {String? currentRegion}) =>
      baseUrlForRegion(resolveRegion(countryCode, currentRegion: currentRegion));

  static String baseUrlForToken(VeSyncTokenInfo token) =>
      baseUrlFor(token.countryCode, currentRegion: token.region);

  static String traceId() =>
      DateTime.now().millisecondsSinceEpoch.toString();

  static bool isPurifierDevice(
    String type,
    String deviceType, [
    String model = '',
  ]) {
    final fields = [
      type.toLowerCase(),
      deviceType.toLowerCase(),
      model.toLowerCase(),
    ];
    if (fields.any((f) => f.contains('air'))) return true;
    return fields.any(
      (f) => _purifierMarkers.any((marker) => f.contains(marker)),
    );
  }

  static AirPurifierState parsePurifierStatusResponse(String raw) =>
      VeSyncParsers.parsePurifierStatusResponse(raw);

  static AirPurifierState parsePurifierStatusFromInner(
    Map<String, dynamic>? inner,
  ) =>
      VeSyncParsers.parsePurifierStatusFromInner(inner);

  static PurifierTimerInfo parseTimerResponse(String raw) =>
      VeSyncParsers.parseTimerResponse(raw);

  static PurifierTimerInfo parseTimerFromInner(Map<String, dynamic>? inner) =>
      VeSyncParsers.parseTimerFromInner(inner);

  static List<VeSyncImportedDevice> parseDevicesResponse(
    String raw, {
    String region = 'EU',
  }) =>
      VeSyncParsers.parseDevicesResponse(raw, region: region);

  static Map<String, dynamic> _decodeJsonMap(String raw) =>
      VeSyncParsers.decodeJsonMap(raw);
  static Map<String, dynamic>? _asMap(Object? value) =>
      VeSyncParsers.asMap(value);
  static String _asString(Object? value, [String fallback = '']) =>
      VeSyncParsers.asString(value, fallback);
  static int _asInt(Object? value, int fallback) =>
      VeSyncParsers.asInt(value, fallback);
  static String _errorText(Map<String, dynamic> obj) =>
      VeSyncParsers.errorText(obj);
  static String _loginErrorMessage(int code, String apiText) =>
      VeSyncParsers.loginErrorMessage(code, apiText);
  static String _commandErrorMessage(
    String method,
    int code,
    String apiText,
  ) =>
      VeSyncParsers.commandErrorMessage(method, code, apiText);

  static String _defaultDeviceModel() => Platform.operatingSystem;
  static String _defaultTimeZone() => fallbackTimeZone;

  static String _randomHex(int length) {
    final rng = Random.secure();
    final buf = StringBuffer();
    for (var i = 0; i < length; i++) {
      buf.write(rng.nextInt(16).toRadixString(16));
    }
    return buf.toString();
  }
}
