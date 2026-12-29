import 'package:flutter/foundation.dart';

import '../model/device_models.dart';
import '../protocol/smart_life_importer.dart';

final RegExp _genericChannelNameRegex = RegExp(
  r'^(principal|canal\s*\d+|prise\s*\d+|switch\s*\d+|channel\s*\d+)$',
  caseSensitive: false,
);

bool isGenericChannelName(String name) =>
    name.trim().isEmpty || _genericChannelNameRegex.hasMatch(name.trim());

bool needsControllerReconnect(DeviceConfig? existing, DeviceConfig updated) =>
    existing == null ||
    existing.ip != updated.ip ||
    existing.deviceId != updated.deviceId ||
    existing.localKey != updated.localKey ||
    existing.protocolVersion != updated.protocolVersion ||
    existing.type != updated.type ||
    existing.provider != updated.provider ||
    existing.vesyncCid != updated.vesyncCid ||
    existing.vesyncConfigModule != updated.vesyncConfigModule ||
    existing.vesyncRegion != updated.vesyncRegion ||
    !listEquals(existing.channels, updated.channels) ||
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
  final existingNamesByDp = {
    if (existing != null)
      for (final ch in existing.channels) ch.dpId: ch.name,
  };
  final channels = type == DeviceType.rollerShutter
      ? const <ChannelConfig>[]
      : rawChannels.map((ch) {
          final existingName = existingNamesByDp[ch.dpId]?.trim();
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
          return chosenName == ch.name ? ch : ch.copyWith(name: chosenName);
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

({List<DeviceConfig> devices, List<DeviceConfig> changed}) mergeVeSyncBatch(
  List<DeviceConfig> current,
  List<VeSyncImportedDevice> imported,
) {
  final mutable = List<DeviceConfig>.of(current);
  final indexByCid = <String, int>{};
  for (var i = 0; i < mutable.length; i++) {
    final d = mutable[i];
    if (d.vesyncCid.isNotEmpty) indexByCid[d.vesyncCid] = i;
    indexByCid[d.id] = i;
  }
  final changed = <DeviceConfig>[];
  for (final item in imported) {
    final canonicalId = 'vesync-${item.cid}';
    final existingIdx = indexByCid[item.cid] ?? indexByCid[canonicalId];
    final existing = existingIdx != null ? mutable[existingIdx] : null;
    final merged = (existing ??
            DeviceConfig(
              id: canonicalId,
              name: item.name,
              room: item.room.trim().isNotEmpty ? item.room.trim() : 'Maison',
              type: DeviceType.airPurifier,
              deviceId: item.cid,
              channels: const [ChannelConfig(dpId: 1, name: 'Purificateur')],
              provider: 'vesync',
            ))
        .copyWith(
      name: existing != null && existing.name.trim().isNotEmpty
          ? existing.name
          : item.name,
      room: existing != null && existing.room.trim().isNotEmpty
          ? existing.room
          : (item.room.trim().isNotEmpty ? item.room.trim() : 'Maison'),
      type: DeviceType.airPurifier,
      deviceId: item.cid,
      provider: 'vesync',
      vesyncCid: item.cid,
      vesyncConfigModule: item.configModule.isNotEmpty
          ? item.configModule
          : (existing?.vesyncConfigModule ?? ''),
      vesyncDeviceType: item.deviceType.isNotEmpty
          ? item.deviceType
          : (existing?.vesyncDeviceType ?? ''),
      vesyncRegion: item.region.isNotEmpty
          ? item.region
          : (existing?.vesyncRegion ?? 'EU'),
      vesyncUuid:
          item.uuid.isNotEmpty ? item.uuid : (existing?.vesyncUuid ?? ''),
      vesyncMac: item.mac.isNotEmpty ? item.mac : (existing?.vesyncMac ?? ''),
    );
    if (existingIdx != null) {
      mutable[existingIdx] = merged;
    } else {
      indexByCid[item.cid] = mutable.length;
      indexByCid[merged.id] = mutable.length;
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
  final indexByVeSyncCid = <String, int>{};
  for (var i = 0; i < mutable.length; i++) {
    indexById[mutable[i].id] = i;
    if (mutable[i].deviceId.isNotEmpty) {
      indexByDevId[mutable[i].deviceId] = i;
    }
    if (mutable[i].vesyncCid.isNotEmpty) {
      indexByVeSyncCid[mutable[i].vesyncCid] = i;
    }
  }
  final toReconnect = <DeviceConfig>[];
  for (final item in imported) {
    final existingIdx = indexById[item.id] ??
        (item.vesyncCid.isNotEmpty ? indexByVeSyncCid[item.vesyncCid] : null) ??
        (item.deviceId.isNotEmpty ? indexByDevId[item.deviceId] : null);
    final existing = existingIdx != null ? mutable[existingIdx] : null;
    final mergedChannels = existing == null || item.channels.isEmpty
        ? item.channels
        : () {
            final existingNames = {
              for (final ch in existing.channels) ch.dpId: ch.name,
            };
            return item.channels.map((ch) {
              if (isGenericChannelName(ch.name)) {
                final prev = existingNames[ch.dpId]?.trim();
                if (prev != null &&
                    prev.isNotEmpty &&
                    !isGenericChannelName(prev)) {
                  return ch.copyWith(name: prev);
                }
              }
              return ch;
            }).toList();
          }();
    final normalized = existing != null
        ? item.copyWith(
            id: existing.id,
            ip: item.ip.isNotEmpty ? item.ip : existing.ip,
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
      if (normalized.vesyncCid.isNotEmpty) {
        indexByVeSyncCid[normalized.vesyncCid] = mutable.length;
      }
      mutable.add(normalized);
    }
    if (needsControllerReconnect(existing, normalized)) {
      toReconnect.add(normalized);
    }
  }
  return (devices: mutable, toReconnect: toReconnect);
}
