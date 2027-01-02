import '../model/device_models.dart';
import '../protocol/smart_life_importer.dart';

final RegExp _genericChannelNameRegex = RegExp(
  r'^(principal|canal\s*\d+|prise\s*\d+|switch\s*\d+|channel\s*\d+)$',
  caseSensitive: false,
);

bool isGenericChannelName(String name) =>
    name.trim().isEmpty || _genericChannelNameRegex.hasMatch(name.trim());

bool _channelsProtocolEqual(List<ChannelConfig> a, List<ChannelConfig> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].dpId != b[i].dpId || a[i].commandCode != b[i].commandCode) {
      return false;
    }
  }
  return true;
}

bool needsControllerReconnect(DeviceConfig? existing, DeviceConfig updated) =>
    existing == null ||
    existing.ip != updated.ip ||
    existing.deviceId != updated.deviceId ||
    existing.localKey != updated.localKey ||
    existing.protocolVersion != updated.protocolVersion ||
    existing.type != updated.type ||
    !_channelsProtocolEqual(existing.channels, updated.channels) ||
    existing.shutterControlDp != updated.shutterControlDp ||
    existing.shutterOpenValue != updated.shutterOpenValue ||
    existing.shutterCloseValue != updated.shutterCloseValue ||
    existing.shutterStopValue != updated.shutterStopValue;

DeviceConfig mergeImportedDevice({
  required DeviceConfig? existing,
  required String id,
  required String name,
  required String defaultRoom,
  required String category,
  required List<ChannelConfig> rawChannels,
  required String localKey,
  required String lanIp,
}) {
  final type = SmartLifeImporter.mapCategoryToDeviceType(
    category,
    rawChannels.map((c) => c.dpId).toList(),
  );
  final existingByDp = {
    if (existing != null)
      for (final ch in existing.channels) ch.dpId: ch,
  };
  final channels = type == DeviceType.rollerShutter
      ? const <ChannelConfig>[]
      : rawChannels.map((ch) {
          final prev = existingByDp[ch.dpId];
          final existingName = prev?.name.trim();
          String chosenName;
          if (existingName != null &&
              existingName.isNotEmpty &&
              !isGenericChannelName(existingName)) {
            chosenName = existingName;
          } else if (existingName != null &&
              existingName.isNotEmpty &&
              isGenericChannelName(ch.name)) {
            chosenName = existingName;
          } else {
            chosenName = ch.name;
          }
          final chosenLocked = ch.locked || (prev?.locked ?? false);
          if (chosenName == ch.name && chosenLocked == ch.locked) return ch;
          return ch.copyWith(name: chosenName, locked: chosenLocked);
        }).toList();

  final base = existing ??
      DeviceConfig(
        id: id,
        name: name,
        room: defaultRoom,
        type: type,
        deviceId: id,
      );
  return base.copyWith(
    name: name,
    room: (existing != null && existing.room.trim().isNotEmpty)
        ? existing.room
        : defaultRoom,
    type: type,
    ip: lanIp.isNotEmpty ? lanIp : (existing?.ip ?? ''),
    deviceId: id,
    localKey: localKey,
    channels: channels,
  );
}

({List<DeviceConfig> devices, List<DeviceConfig> changed}) mergeSmartLifeBatch(
  List<DeviceConfig> current,
  List<SmartLifeImportedDevice> imported,
) {
  final mutable = List<DeviceConfig>.of(current);
  final indexById = <String, int>{
    for (var i = 0; i < mutable.length; i++) mutable[i].id: i,
  };
  final changed = <DeviceConfig>[];

  for (final item in imported) {
    final existingIdx = indexById[item.id];
    final existing = existingIdx != null ? mutable[existingIdx] : null;
    final merged = mergeImportedDevice(
      existing: existing,
      id: item.id,
      name: item.name,
      defaultRoom: item.roomName,
      category: item.category,
      rawChannels: item.channels,
      localKey: item.localKey,
      lanIp: item.lanIp,
    );
    if (existingIdx != null) {
      mutable[existingIdx] = merged;
    } else {
      indexById[merged.id] = mutable.length;
      mutable.add(merged);
    }
    if (needsControllerReconnect(existing, merged)) changed.add(merged);
  }

  return (devices: mutable, changed: changed);
}

({List<DeviceConfig> devices, List<DeviceConfig> toReconnect})
    mergeExportedDevicesBatch(
  List<DeviceConfig> current,
  List<DeviceConfig> imported,
) {
  final mutable = List<DeviceConfig>.of(current);
  final indexById = <String, int>{};
  final indexByDevId = <String, int>{};
  for (var i = 0; i < mutable.length; i++) {
    indexById[mutable[i].id] = i;
    if (mutable[i].deviceId.isNotEmpty) {
      indexByDevId[mutable[i].deviceId] = i;
    }
  }
  final toReconnect = <DeviceConfig>[];
  for (final item in imported) {
    final existingIdx = indexById[item.id] ??
        (item.deviceId.isNotEmpty ? indexByDevId[item.deviceId] : null);
    final existing = existingIdx != null ? mutable[existingIdx] : null;
    final mergedChannels = existing == null || item.channels.isEmpty
        ? item.channels
        : () {
            final existingByDp = {
              for (final ch in existing.channels) ch.dpId: ch,
            };
            return item.channels.map((ch) {
              final prev = existingByDp[ch.dpId];
              if (prev == null) return ch;
              final keepLocked = ch.locked || prev.locked;
              if (keepLocked != ch.locked) {
                return ch.copyWith(locked: keepLocked);
              }
              return ch;
            }).toList();
          }();
    final normalized = existing != null
        ? item.copyWith(
            id: existing.id,
            ip: item.ip.isNotEmpty ? item.ip : existing.ip,
            locked: item.locked || existing.locked,
            channels: mergedChannels,
          )
        : item;
    if (existingIdx != null) {
      mutable[existingIdx] = normalized;
    } else {
      indexById[normalized.id] = mutable.length;
      if (normalized.deviceId.isNotEmpty) {
        indexByDevId[normalized.deviceId] = mutable.length;
      }
      mutable.add(normalized);
    }
    if (needsControllerReconnect(existing, normalized)) {
      toReconnect.add(normalized);
    }
  }
  return (devices: mutable, toReconnect: toReconnect);
}
