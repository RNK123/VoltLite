part of 'vesync_client.dart';

class VeSyncParsers {
  VeSyncParsers._();

  static const Set<String> _validModes = {'auto', 'manual', 'sleep'};
  static const Set<String> _validAutoPrefs = {'default', 'efficient', 'quiet'};
  static const Set<int> _expiredSessionCodes = {
    -11201000,
    -11201001,
    -11200001,
    -11260001,
    -11260002,
  };

  static AirPurifierState parsePurifierStatusResponse(String raw) {
    final root = decodeJsonMap(raw);
    return parsePurifierStatusFromInner(
      extractInnerFromRoot(root, 'getPurifierStatus'),
    );
  }

  static AirPurifierState parsePurifierStatusFromInner(
    Map<String, dynamic>? inner,
  ) {
    if (inner == null) return const AirPurifierState();
    final modeRaw = asString(inner['mode'], 'auto').toLowerCase();
    final mode = _validModes.contains(modeRaw) ? modeRaw : 'auto';
    final configuration = asMap(inner['configuration']);
    final autoPref = asMap(configuration?['auto_preference']) ??
        asMap(inner['auto_preference']);
    final prefTypeRaw = asString(autoPref?['type'], 'default').toLowerCase();
    final prefType =
        _validAutoPrefs.contains(prefTypeRaw) ? prefTypeRaw : 'default';
    final roomSize = asInt(autoPref?['room_size'], 0);
    final display = inner.containsKey('display')
        ? asBool(inner['display'], true)
        : asBool(configuration?['display'], true);
    final rawPm25 = asInt(inner['air_quality_value'], 0);

    return AirPurifierState(
      enabled: asBool(inner['enabled'], false),
      filterLife: asInt(inner['filter_life'], 100).clamp(0, 100),
      mode: mode,
      fanLevel: asInt(inner['level'], 1).clamp(1, 4),
      airQuality: asInt(inner['air_quality'], 1).clamp(1, 4),
      pm25: rawPm25 < 0 ? 0 : rawPm25,
      display: display,
      childLock: asBool(inner['child_lock'], false),
      autoPreferenceType: prefType,
      autoRoomSize: roomSize < 0 ? 0 : roomSize,
    );
  }

  static PurifierTimerInfo parseTimerResponse(String raw) {
    final root = decodeJsonMap(raw);
    return parseTimerFromInner(extractInnerFromRoot(root, 'getTimer'));
  }

  static PurifierTimerInfo parseTimerFromInner(Map<String, dynamic>? inner) {
    final rawTimers = inner?['timers'];
    if (rawTimers is! List) return const PurifierTimerInfo();
    PurifierTimerInfo? best;
    for (final entry in rawTimers) {
      final item = asMap(entry);
      if (item == null) continue;
      final remain = asInt(item['remain'], 0);
      final total = asInt(item['total'], 0);
      final timer = PurifierTimerInfo(
        id: asString(item['id']),
        remainingSeconds: remain < 0 ? 0 : remain,
        totalSeconds: total < 0 ? 0 : total,
        action: asString(item['action'], 'off'),
      );
      if (best == null || timer.remainingSeconds > best.remainingSeconds) {
        best = timer;
      }
    }
    return best ?? const PurifierTimerInfo();
  }

  static List<VeSyncImportedDevice> parseDevicesResponse(
    String raw, {
    String region = 'EU',
  }) {
    final root = decodeJsonMap(raw);
    final code = asInt(root['code'], -1);
    if (code != 0) {
      throw VeSyncException(
        commandErrorMessage('devices', code, errorText(root)),
      );
    }
    final result = asMap(root['result']);
    final list = result?['list'];
    if (list is! List) return const [];

    final devices = <VeSyncImportedDevice>[];
    for (final entry in list) {
      final obj = asMap(entry);
      if (obj == null) continue;
      final type = asString(obj['type']);
      final deviceType = asString(obj['deviceType']);
      final model = asString(obj['model']);
      if (!VeSyncClient.isPurifierDevice(type, deviceType, model)) continue;

      final cid = firstNonEmpty([
        asString(obj['cid']),
        asString(obj['deviceId']),
        asString(obj['uuid']),
        asString(obj['macID']),
      ]);
      if (cid.isEmpty) continue;

      final configModule = firstNonEmpty([
        asString(obj['configModule']),
        asString(obj['configModel']),
        asString(obj['familyName']),
        type,
        deviceType,
      ]);
      final name = firstNonEmpty([
        asString(obj['deviceName']),
        asString(obj['name']),
        model,
        deviceType,
        'Purificateur VeSync',
      ]);
      final room = firstNonEmpty([
        asString(obj['room']),
        asString(obj['roomName']),
        'Maison',
      ]);
      final uuid = firstNonEmpty([
        asString(obj['uuid']),
        asString(obj['guid']),
      ]);
      final mac = firstNonEmpty([
        asString(obj['macID']),
        asString(obj['macId']),
        asString(obj['mac']),
      ]);
      final storedType = deviceType.isNotEmpty ? deviceType : type;
      final itemRegion = firstNonEmpty([
        asString(obj['deviceRegion']),
        asString(obj['region']),
        region,
        'EU',
      ]);

      devices.add(
        VeSyncImportedDevice(
          cid: cid,
          name: name,
          deviceType: storedType,
          configModule: configModule,
          region: itemRegion,
          uuid: uuid,
          mac: mac,
          model: model,
          room: room,
        ),
      );
    }
    return devices;
  }

  static Map<String, dynamic> extractInnerFromRoot(
    Map<String, dynamic> root,
    String method,
  ) {
    final outerCode = asInt(root['code'], -1);
    if (outerCode != 0) {
      throw VeSyncException(
        commandErrorMessage(method, outerCode, errorText(root)),
      );
    }
    final result = asMap(root['result']);
    if (result == null) return root;
    if (result.containsKey('code')) {
      final innerCode = asInt(result['code'], -1);
      if (innerCode != 0) {
        throw VeSyncException(
          commandErrorMessage(method, innerCode, errorText(result)),
        );
      }
      return asMap(result['result']) ?? const <String, dynamic>{};
    }
    return result;
  }

  static Map<String, dynamic> decodeJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    throw const VeSyncException('Réponse VeSync invalide.');
  }

  static Map<String, dynamic>? asMap(Object? value) =>
      value is Map ? Map<String, dynamic>.from(value) : null;

  static String asString(Object? value, [String fallback = '']) {
    if (value == null) return fallback;
    final s = value.toString().trim();
    return s.isNotEmpty ? s : fallback;
  }

  static int asInt(Object? value, int fallback) {
    if (value is num) return value.toInt();
    if (value is bool) return value ? 1 : 0;
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static bool asBool(Object? value, bool fallback) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final lower = value.trim().toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return fallback;
  }

  static String firstNonEmpty(List<String> values) {
    for (final v in values) {
      final t = v.trim();
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  static String errorText(Map<String, dynamic> obj) =>
      firstNonEmpty([asString(obj['msg']), asString(obj['message'])]);

  static String loginErrorMessage(int code, String apiText) {
    if (apiText.isNotEmpty) return 'Connexion VeSync refusée : $apiText';
    if (code == VeSyncClient.crossRegionCode) {
      return 'Changement de région VeSync requis.';
    }
    if (code == 401 || code == -11260026) {
      return 'Email ou mot de passe VeSync incorrect.';
    }
    return 'Connexion VeSync refusée (code $code).';
  }

  static String commandErrorMessage(String method, int code, String apiText) {
    if (code == VeSyncClient.crossRegionCode) {
      return 'Changement de région VeSync requis.';
    }
    if (_expiredSessionCodes.contains(code)) {
      return 'Session VeSync expirée, veuillez vous reconnecter.';
    }
    final detail = apiText.isNotEmpty ? apiText : 'code $code';
    return 'Erreur VeSync ($method) : $detail';
  }
}
