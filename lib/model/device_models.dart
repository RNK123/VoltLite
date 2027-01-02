import 'package:flutter/foundation.dart';

enum DeviceType {
  smartPlug('SMART_PLUG'),
  powerStrip('POWER_STRIP'),
  wallSwitch('WALL_SWITCH'),
  rollerShutter('ROLLER_SHUTTER');

  const DeviceType(this.wireName);
  final String wireName;

  static DeviceType fromWire(String? raw) {
    for (final v in values) {
      if (v.wireName == raw) return v;
    }
    return DeviceType.smartPlug;
  }
}

enum TuyaProtocolVersion {
  v31('3.1', 'V3_1'),
  v33('3.3', 'V3_3'),
  v34('3.4', 'V3_4');

  const TuyaProtocolVersion(this.code, this.wireName);
  final String code;
  final String wireName;

  static TuyaProtocolVersion fromCode(String raw) {
    if (raw.startsWith('3.1')) return TuyaProtocolVersion.v31;
    if (raw.startsWith('3.4')) return TuyaProtocolVersion.v34;
    return TuyaProtocolVersion.v33;
  }

  static TuyaProtocolVersion fromWire(String? raw) {
    for (final v in values) {
      if (v.wireName == raw || v.code == raw) return v;
    }
    return TuyaProtocolVersion.v33;
  }
}

@immutable
class ChannelConfig {
  const ChannelConfig({
    required this.dpId,
    required this.name,
    this.commandCode = 'switch_1',
    this.locked = false,
  });

  final int dpId;
  final String name;
  final String commandCode;
  final bool locked;

  ChannelConfig copyWith({
    int? dpId,
    String? name,
    String? commandCode,
    bool? locked,
  }) =>
      ChannelConfig(
        dpId: dpId ?? this.dpId,
        name: name ?? this.name,
        commandCode: commandCode ?? this.commandCode,
        locked: locked ?? this.locked,
      );

  Map<String, dynamic> toJson() => {
        'dpId': dpId,
        'name': name,
        'commandCode': commandCode,
        if (locked) 'locked': true,
      };

  factory ChannelConfig.fromJson(Map<String, dynamic> json) => ChannelConfig(
        dpId: (json['dpId'] as num?)?.toInt() ?? 1,
        name: (json['name'] as String?) ?? 'Principal',
        commandCode: (json['commandCode'] as String?) ?? 'switch_1',
        locked: (json['locked'] as bool?) ?? false,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChannelConfig &&
          dpId == other.dpId &&
          name == other.name &&
          commandCode == other.commandCode &&
          locked == other.locked;

  @override
  int get hashCode => Object.hash(dpId, name, commandCode, locked);
}

enum ConnectionState { connected, cloud, connecting, offline }

enum ShutterDirection { idle, opening, closing }

@immutable
class DeviceConfig {
  const DeviceConfig({
    required this.id,
    required this.name,
    required this.room,
    required this.type,
    this.ip = '',
    this.deviceId = '',
    this.localKey = '',
    this.protocolVersion = TuyaProtocolVersion.v33,
    this.channels = const [ChannelConfig(dpId: 1, name: 'Principal')],
    this.shutterControlDp = 1,
    this.shutterPositionDp = 2,
    this.shutterCurrentPosDp = 3,
    this.shutterUseOnOff = false,
    this.shutterOpenValue = 'open',
    this.shutterCloseValue = 'close',
    this.shutterStopValue = 'stop',
    this.shutterSupportsPosition = true,
    this.strategySynced = false,
    this.powerDp = 19,
    this.voltageDp = 20,
    this.currentDp = 18,
    this.countdownDp = 9,
    this.locked = false,
  });

  final String id;
  final String name;
  final String room;
  final DeviceType type;
  final String ip;
  final String deviceId;
  final String localKey;
  final TuyaProtocolVersion protocolVersion;
  final List<ChannelConfig> channels;
  final int shutterControlDp;
  final int shutterPositionDp;
  final int shutterCurrentPosDp;
  final bool shutterUseOnOff;
  final String shutterOpenValue;
  final String shutterCloseValue;
  final String shutterStopValue;
  final bool shutterSupportsPosition;
  final bool strategySynced;
  final int powerDp;
  final int voltageDp;
  final int currentDp;
  final int countdownDp;
  final bool locked;

  int get primaryDpId => channels.isNotEmpty ? channels.first.dpId : 1;

  ShutterDirection resolveShutterDirection(
    String? rawValue,
    ShutterDirection fallback,
  ) {
    if (rawValue == null) return fallback;
    final lower = rawValue.toLowerCase();
    if (lower == 'open' ||
        lower == 'on' ||
        lower == shutterOpenValue.toLowerCase()) {
      return ShutterDirection.opening;
    }
    if (lower == 'close' ||
        lower == 'off' ||
        lower == shutterCloseValue.toLowerCase()) {
      return ShutterDirection.closing;
    }
    if (lower == 'stop' || lower == shutterStopValue.toLowerCase()) {
      return ShutterDirection.idle;
    }
    return fallback;
  }

  DeviceConfig copyWith({
    String? id,
    String? name,
    String? room,
    DeviceType? type,
    String? ip,
    String? deviceId,
    String? localKey,
    TuyaProtocolVersion? protocolVersion,
    List<ChannelConfig>? channels,
    int? shutterControlDp,
    int? shutterPositionDp,
    int? shutterCurrentPosDp,
    bool? shutterUseOnOff,
    String? shutterOpenValue,
    String? shutterCloseValue,
    String? shutterStopValue,
    bool? shutterSupportsPosition,
    bool? strategySynced,
    int? powerDp,
    int? voltageDp,
    int? currentDp,
    int? countdownDp,
    bool? locked,
  }) =>
      DeviceConfig(
        id: id ?? this.id,
        name: name ?? this.name,
        room: room ?? this.room,
        type: type ?? this.type,
        ip: ip ?? this.ip,
        deviceId: deviceId ?? this.deviceId,
        localKey: localKey ?? this.localKey,
        protocolVersion: protocolVersion ?? this.protocolVersion,
        channels: channels ?? this.channels,
        shutterControlDp: shutterControlDp ?? this.shutterControlDp,
        shutterPositionDp: shutterPositionDp ?? this.shutterPositionDp,
        shutterCurrentPosDp: shutterCurrentPosDp ?? this.shutterCurrentPosDp,
        shutterUseOnOff: shutterUseOnOff ?? this.shutterUseOnOff,
        shutterOpenValue: shutterOpenValue ?? this.shutterOpenValue,
        shutterCloseValue: shutterCloseValue ?? this.shutterCloseValue,
        shutterStopValue: shutterStopValue ?? this.shutterStopValue,
        shutterSupportsPosition:
            shutterSupportsPosition ?? this.shutterSupportsPosition,
        strategySynced: strategySynced ?? this.strategySynced,
        powerDp: powerDp ?? this.powerDp,
        voltageDp: voltageDp ?? this.voltageDp,
        currentDp: currentDp ?? this.currentDp,
        countdownDp: countdownDp ?? this.countdownDp,
        locked: locked ?? this.locked,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'room': room,
        'type': type.wireName,
        'ip': ip,
        'deviceId': deviceId,
        'localKey': localKey,
        'protocolVersion': protocolVersion.wireName,
        'channels': channels.map((c) => c.toJson()).toList(),
        'shutterControlDp': shutterControlDp,
        'shutterPositionDp': shutterPositionDp,
        'shutterCurrentPosDp': shutterCurrentPosDp,
        'shutterUseOnOff': shutterUseOnOff,
        'shutterOpenValue': shutterOpenValue,
        'shutterCloseValue': shutterCloseValue,
        'shutterStopValue': shutterStopValue,
        'shutterSupportsPosition': shutterSupportsPosition,
        'strategySynced': strategySynced,
        'powerDp': powerDp,
        'voltageDp': voltageDp,
        'currentDp': currentDp,
        'countdownDp': countdownDp,
        if (locked) 'locked': true,
      };

  factory DeviceConfig.fromJson(Map<String, dynamic> json) {
    final rawChannels = json['channels'];
    final parsedChannels = rawChannels is List
        ? rawChannels
            .whereType<Map>()
            .map((m) => ChannelConfig.fromJson(Map<String, dynamic>.from(m)))
            .toList()
        : const [ChannelConfig(dpId: 1, name: 'Principal')];
    return DeviceConfig(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Appareil Tuya',
      room: (json['room'] as String?) ?? 'Maison',
      type: DeviceType.fromWire(json['type'] as String?),
      ip: (json['ip'] as String?) ?? '',
      deviceId: (json['deviceId'] as String?) ?? '',
      localKey: (json['localKey'] as String?) ?? '',
      protocolVersion:
          TuyaProtocolVersion.fromWire(json['protocolVersion'] as String?),
      channels: parsedChannels,
      shutterControlDp: (json['shutterControlDp'] as num?)?.toInt() ?? 1,
      shutterPositionDp: (json['shutterPositionDp'] as num?)?.toInt() ?? 2,
      shutterCurrentPosDp: (json['shutterCurrentPosDp'] as num?)?.toInt() ?? 3,
      shutterUseOnOff: (json['shutterUseOnOff'] as bool?) ?? false,
      shutterOpenValue: (json['shutterOpenValue'] as String?) ?? 'open',
      shutterCloseValue: (json['shutterCloseValue'] as String?) ?? 'close',
      shutterStopValue: (json['shutterStopValue'] as String?) ?? 'stop',
      shutterSupportsPosition:
          (json['shutterSupportsPosition'] as bool?) ?? true,
      strategySynced: (json['strategySynced'] as bool?) ?? false,
      powerDp: (json['powerDp'] as num?)?.toInt() ?? 19,
      voltageDp: (json['voltageDp'] as num?)?.toInt() ?? 20,
      currentDp: (json['currentDp'] as num?)?.toInt() ?? 18,
      countdownDp: (json['countdownDp'] as num?)?.toInt() ?? 9,
      locked: (json['locked'] as bool?) ?? false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceConfig &&
          id == other.id &&
          name == other.name &&
          room == other.room &&
          type == other.type &&
          ip == other.ip &&
          deviceId == other.deviceId &&
          localKey == other.localKey &&
          protocolVersion == other.protocolVersion &&
          listEquals(channels, other.channels) &&
          shutterControlDp == other.shutterControlDp &&
          shutterPositionDp == other.shutterPositionDp &&
          shutterCurrentPosDp == other.shutterCurrentPosDp &&
          shutterUseOnOff == other.shutterUseOnOff &&
          shutterOpenValue == other.shutterOpenValue &&
          shutterCloseValue == other.shutterCloseValue &&
          shutterStopValue == other.shutterStopValue &&
          shutterSupportsPosition == other.shutterSupportsPosition &&
          strategySynced == other.strategySynced &&
          powerDp == other.powerDp &&
          voltageDp == other.voltageDp &&
          currentDp == other.currentDp &&
          countdownDp == other.countdownDp &&
          locked == other.locked;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        room,
        type,
        ip,
        deviceId,
        localKey,
        protocolVersion,
        Object.hashAll(channels),
        shutterControlDp,
        shutterPositionDp,
        shutterCurrentPosDp,
        shutterUseOnOff,
        shutterOpenValue,
        shutterCloseValue,
        shutterStopValue,
        shutterSupportsPosition,
        strategySynced,
        powerDp,
        Object.hash(voltageDp, currentDp, countdownDp, locked),
      );
}

@immutable
class PowerMetrics {
  const PowerMetrics({
    this.watts = 0.0,
    this.voltage = 230.0,
    this.currentMa = 0,
    this.historyWatts = const [],
  });

  final double watts;
  final double voltage;
  final int currentMa;
  final List<double> historyWatts;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PowerMetrics &&
          watts == other.watts &&
          voltage == other.voltage &&
          currentMa == other.currentMa &&
          listEquals(historyWatts, other.historyWatts);

  @override
  int get hashCode =>
      Object.hash(watts, voltage, currentMa, Object.hashAll(historyWatts));
}

@immutable
class DeviceRuntimeState {
  const DeviceRuntimeState({
    this.connectionState = ConnectionState.offline,
    this.latencyMs,
    this.errorMessage,
    this.dps = const {},
    this.channelStates = const {},
    this.countdownSeconds = const {},
    this.power = const PowerMetrics(),
    this.shutterPosition = 0,
    this.shutterMoving = ShutterDirection.idle,
  });

  final ConnectionState connectionState;
  final int? latencyMs;
  final String? errorMessage;
  final Map<int, Object?> dps;
  final Map<int, bool> channelStates;
  final Map<int, int> countdownSeconds;
  final PowerMetrics power;
  final int shutterPosition;
  final ShutterDirection shutterMoving;

  bool get isAnyOn => channelStates.values.any((v) => v);
  int get activeCount => channelStates.values.where((v) => v).length;
  int get totalChannels => channelStates.length;

  static const _unset = Object();

  DeviceRuntimeState copyWith({
    ConnectionState? connectionState,
    Object? latencyMs = _unset,
    Object? errorMessage = _unset,
    Map<int, Object?>? dps,
    Map<int, bool>? channelStates,
    Map<int, int>? countdownSeconds,
    PowerMetrics? power,
    int? shutterPosition,
    ShutterDirection? shutterMoving,
  }) =>
      DeviceRuntimeState(
        connectionState: connectionState ?? this.connectionState,
        latencyMs:
            identical(latencyMs, _unset) ? this.latencyMs : latencyMs as int?,
        errorMessage: identical(errorMessage, _unset)
            ? this.errorMessage
            : errorMessage as String?,
        dps: dps ?? this.dps,
        channelStates: channelStates ?? this.channelStates,
        countdownSeconds: countdownSeconds ?? this.countdownSeconds,
        power: power ?? this.power,
        shutterPosition: shutterPosition ?? this.shutterPosition,
        shutterMoving: shutterMoving ?? this.shutterMoving,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DeviceRuntimeState &&
          connectionState == other.connectionState &&
          latencyMs == other.latencyMs &&
          errorMessage == other.errorMessage &&
          mapEquals(dps, other.dps) &&
          mapEquals(channelStates, other.channelStates) &&
          mapEquals(countdownSeconds, other.countdownSeconds) &&
          power == other.power &&
          shutterPosition == other.shutterPosition &&
          shutterMoving == other.shutterMoving;

  @override
  int get hashCode => Object.hash(
        connectionState,
        latencyMs,
        errorMessage,
        Object.hashAllUnordered(
          dps.entries.map((e) => Object.hash(e.key, e.value)),
        ),
        Object.hashAllUnordered(
          channelStates.entries.map((e) => Object.hash(e.key, e.value)),
        ),
        Object.hashAllUnordered(
          countdownSeconds.entries.map((e) => Object.hash(e.key, e.value)),
        ),
        power,
        shutterPosition,
        shutterMoving,
      );
}

@immutable
class DiscoveredTuyaDevice {
  const DiscoveredTuyaDevice({
    required this.ip,
    required this.gwId,
    required this.productKey,
    required this.version,
    required this.lastSeenMs,
  });

  final String ip;
  final String gwId;
  final String productKey;
  final String version;
  final int lastSeenMs;
}
