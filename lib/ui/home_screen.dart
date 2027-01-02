import 'package:flutter/material.dart' hide ConnectionState;

import '../model/device_models.dart';
import '../update/app_update_manager.dart';
import '../viewmodel/main_viewmodel.dart';
import 'device_bento_cards.dart';
import 'home_dialogs.dart';
import 'theme/volt_theme.dart';
import 'update_dialog.dart';
import 'volt_components.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.viewModel,
    required this.onOpenDevice,
    required this.onAddDevice,
  });

  final MainViewModel viewModel;
  final void Function(String deviceId) onOpenDevice;
  final VoidCallback onAddDevice;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: VoltColors.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: viewModel,
          builder: (context, _) {
            final devices = viewModel.devices;
            final selectedRoom = viewModel.selectedRoom;
            final rooms = <String>[];
            for (final d in devices) {
              if (d.room.trim().isNotEmpty && !rooms.contains(d.room)) {
                rooms.add(d.room);
              }
            }
            final filteredDevices = selectedRoom == null
                ? devices
                : devices.where((d) => d.room == selectedRoom).toList();

            return Column(
              children: [
                  _HomeTopBar(
                  viewModel: viewModel,
                  onAddDevice: onAddDevice,
                ),
                ValueListenableBuilder<String?>(
                  valueListenable: viewModel.lockNotice,
                  builder: (_, msg, __) => msg == null
                      ? const SizedBox.shrink()
                      : Container(
                          width: double.infinity,
                          color: VoltColors.amber14,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 6,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.lock_rounded,
                                size: 14,
                                color: VoltColors.accentAmber,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  msg,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: VoltColors.accentAmber,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
                const Divider(height: 1, color: VoltColors.borderSubtle),
                if (devices.isEmpty)
                  Expanded(
                    child: _EmptyDevicesState(
                      onAddDevice: onAddDevice,
                      onOpenSync: () => showSyncDialog(
                        context: context,
                        viewModel: viewModel,
                      ),
                    ),
                  )
                else ...[
                  if (rooms.length > 1)
                    _RoomFilterRow(
                      rooms: rooms,
                      selectedRoom: selectedRoom,
                      onSelectRoom: viewModel.selectRoom,
                    ),
                  Expanded(
                    child: _ResponsiveBentoGrid(
                      devices: filteredDevices,
                      viewModel: viewModel,
                      onOpenDevice: onOpenDevice,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HomeTopBar extends StatelessWidget {
  const _HomeTopBar({
    required this.viewModel,
    required this.onAddDevice,
  });

  final MainViewModel viewModel;
  final VoidCallback onAddDevice;

  static String _formatSubtitle(
    List<DeviceConfig> devices,
    Map<String, DeviceRuntimeState> states,
    bool localOnlyMode,
  ) {
    if (devices.isEmpty) return 'Aucun appareil • Prêt';
    var activeCount = 0;
    var latSum = 0;
    var latCount = 0;
    var hasLan = false;
    var hasCloud = false;
    var allOffline = true;

    for (final d in devices) {
      final st = states[d.id];
      if (st == null) {
        allOffline = false;
        continue;
      }
      if (st.isAnyOn) activeCount++;
      switch (st.connectionState) {
        case ConnectionState.connected:
          hasLan = true;
          allOffline = false;
          if (st.latencyMs != null) {
            latSum += st.latencyMs!;
            latCount++;
          }
        case ConnectionState.cloud:
          hasCloud = true;
          allOffline = false;
          if (st.latencyMs != null) {
            latSum += st.latencyMs!;
            latCount++;
          }
        case ConnectionState.connecting:
          allOffline = false;
        case ConnectionState.offline:
          break;
      }
    }

    final avgMs = latCount > 0 ? latSum ~/ latCount : null;
    if (activeCount > 0) {
      final latSuffix = avgMs != null ? ' $avgMs ms' : '';
      final net = hasLan
          ? 'LAN$latSuffix'
          : (hasCloud ? 'Cloud$latSuffix' : 'Connexion…');
      final plural = activeCount > 1 ? 's' : '';
      return '$activeCount actif$plural • $net';
    }
    final bulletMs = avgMs != null ? ' • $avgMs ms' : '';
    if (localOnlyMode && hasLan) return '100 % Local$bulletMs';
    if (localOnlyMode && allOffline) return '100 % Local • Hors ligne';
    if (localOnlyMode) return '100 % Local • Connexion…';
    if (hasLan) return 'LAN$bulletMs';
    if (hasCloud) return 'Cloud$bulletMs';
    if (allOffline) return 'Hors ligne';
    return 'Connexion…';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [VoltColors.amber28, VoltColors.surfaceElevated],
              ),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: VoltColors.amber35),
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: VoltColors.accentAmber,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'VoltLite',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ValueListenableBuilder<Map<String, DeviceRuntimeState>>(
                  valueListenable: viewModel.runtimeStates,
                  builder: (_, states, __) => Text(
                    _formatSubtitle(
                      viewModel.devices,
                      states,
                      viewModel.localOnlyMode,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
          ValueListenableBuilder<UpdateState>(
            valueListenable: viewModel.updateState,
            builder: (_, upState, __) {
              final banner = upState.bannerLabel;
              if (banner == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  avatar: const Icon(
                    Icons.system_update_alt_rounded,
                    size: 16,
                    color: VoltColors.accentAmber,
                  ),
                  label: Text(
                    banner,
                    style: const TextStyle(
                      color: VoltColors.accentAmber,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  backgroundColor: VoltColors.amber14,
                  side: const BorderSide(color: VoltColors.amber35),
                  onPressed: () =>
                      showUpdateDialog(context: context, viewModel: viewModel),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Ajouter un appareil',
            style: IconButton.styleFrom(
              backgroundColor: VoltColors.accentAmber,
              foregroundColor: VoltColors.background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: onAddDevice,
            icon: const Icon(Icons.add_rounded, size: 22),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Outils et options',
            style: IconButton.styleFrom(
              backgroundColor: VoltColors.surface,
              foregroundColor: VoltColors.textPrimary,
              side: const BorderSide(color: VoltColors.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: () => _showHomeOptionsSheet(context, viewModel),
            icon: const Icon(Icons.more_vert_rounded),
          ),
        ],
      ),
    );
  }
}

Future<void> _showHomeOptionsSheet(
  BuildContext context,
  MainViewModel viewModel,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xAA000000),
    builder: (sheetCtx) => _HomeOptionsSheet(
      parentContext: context,
      viewModel: viewModel,
    ),
  );
}

class _HomeOptionsSheet extends StatelessWidget {
  const _HomeOptionsSheet({
    required this.parentContext,
    required this.viewModel,
  });

  final BuildContext parentContext;
  final MainViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: VoltColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(color: VoltColors.borderStrong),
          left: BorderSide(color: VoltColors.borderStrong),
          right: BorderSide(color: VoltColors.borderStrong),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: VoltColors.borderStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  'Outils et options',
                  style: TextStyle(
                    color: VoltColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ListenableBuilder(
                listenable: viewModel,
                builder: (_, __) {
                  final allOffLocked = viewModel.allOffLocked;
                  return _SheetActionTile(
                    icon: allOffLocked
                        ? Icons.lock_rounded
                        : Icons.power_settings_new_rounded,
                    iconColor: allOffLocked
                        ? VoltColors.accentAmber
                        : VoltColors.accentCoral,
                    iconBg: allOffLocked
                        ? VoltColors.amber14
                        : VoltColors.coral14,
                    title: 'Tout couper',
                    subtitle: allOffLocked
                        ? 'Verrouillé — déverrouillez le cadenas à droite pour couper'
                        : 'Couper tous les appareils non verrouillés',
                    onTap: () {
                      Navigator.of(context).pop();
                      viewModel.turnAllOff();
                    },
                    trailing: IconButton(
                      tooltip: allOffLocked
                          ? 'Déverrouiller Tout couper'
                          : 'Verrouiller Tout couper',
                      onPressed: () =>
                          viewModel.setAllOffLocked(!allOffLocked),
                      icon: Icon(
                        allOffLocked
                            ? Icons.lock_rounded
                            : Icons.lock_open_rounded,
                        size: 20,
                        color: allOffLocked
                            ? VoltColors.accentAmber
                            : VoltColors.textSecondary,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              ListenableBuilder(
                listenable: viewModel,
                builder: (_, __) {
                  final localOnly = viewModel.localOnlyMode;
                  return _SheetActionTile(
                    icon: localOnly
                        ? Icons.shield_rounded
                        : Icons.cloud_outlined,
                    iconColor: localOnly
                        ? VoltColors.accentEmerald
                        : VoltColors.accentCyan,
                    iconBg: localOnly ? VoltColors.emerald14 : VoltColors.cyan14,
                    title: '100 % Local',
                    subtitle: localOnly
                        ? 'Zéro Cloud actif (Wi-Fi local uniquement)'
                        : 'Local prioritaire avec secours Cloud',
                    onTap: () => viewModel.setLocalOnlyMode(!localOnly),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (viewModel.hasCloudToken)
                          IconButton(
                            tooltip: 'Options de confidentialité',
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              Navigator.of(context).pop();
                              showPrivacyDialog(
                                context: parentContext,
                                viewModel: viewModel,
                              );
                            },
                            icon: const Icon(
                              Icons.tune_rounded,
                              size: 18,
                              color: VoltColors.textSecondary,
                            ),
                          ),
                        Switch(
                          value: localOnly,
                          activeThumbColor: VoltColors.accentEmerald,
                          activeTrackColor: VoltColors.emerald28,
                          onChanged: viewModel.setLocalOnlyMode,
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              _SheetActionTile(
                icon: Icons.radar_rounded,
                iconColor: VoltColors.accentCyan,
                iconBg: VoltColors.cyan14,
                title: 'Rescan LAN',
                subtitle: 'Actualiser les adresses IP locales des appareils',
                onTap: () {
                  Navigator.of(context).pop();
                  viewModel.rescanAndHealAllLanIps();
                },
              ),
              const SizedBox(height: 8),
              _SheetActionTile(
                icon: Icons.sync_rounded,
                iconColor: VoltColors.accentAmber,
                iconBg: VoltColors.amber14,
                title: 'Synchro Téléphone',
                subtitle: 'Partager ou importer vos appareils en Wi-Fi local',
                onTap: () {
                  Navigator.of(context).pop();
                  showSyncDialog(
                    context: parentContext,
                    viewModel: viewModel,
                  );
                },
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<UpdateState>(
                valueListenable: viewModel.updateState,
                builder: (_, upState, __) {
                  final badgeText = upState.bannerLabel;
                  return _SheetActionTile(
                    icon: Icons.system_update_alt_rounded,
                    iconColor: badgeText != null
                        ? VoltColors.accentAmber
                        : VoltColors.textPrimary,
                    iconBg: badgeText != null
                        ? VoltColors.amber14
                        : VoltColors.surfaceElevated,
                    title: 'Mises à jour',
                    subtitle: badgeText != null
                        ? '$badgeText • Actuelle v${viewModel.appVersion}'
                        : 'Version ${viewModel.appVersion}',
                    trailing: badgeText != null
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: VoltColors.amber16,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: VoltColors.amber50),
                            ),
                            child: const Text(
                              'Nouveau',
                              style: TextStyle(
                                color: VoltColors.accentAmber,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          )
                        : const Icon(
                            Icons.chevron_right_rounded,
                            size: 20,
                            color: VoltColors.textSecondary,
                          ),
                    onTap: () {
                      Navigator.of(context).pop();
                      if (!viewModel.updateState.value.isWorkflowActive) {
                        viewModel.checkForUpdatesManual();
                      }
                      showUpdateDialog(
                        context: parentContext,
                        viewModel: viewModel,
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetActionTile extends StatelessWidget {
  const _SheetActionTile({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: VoltColors.surfaceMuted,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        highlightColor: VoltColors.highlightElevated,
        splashColor: VoltColors.hoverCard,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: VoltColors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: iconColor),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing ??
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: VoltColors.textSecondary,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoomFilterRow extends StatelessWidget {
  const _RoomFilterRow({
    required this.rooms,
    required this.selectedRoom,
    required this.onSelectRoom,
  });

  final List<String> rooms;
  final String? selectedRoom;
  final void Function(String?) onSelectRoom;

  Widget _buildChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        avatar: icon != null
            ? Icon(
                icon,
                size: 15,
                color:
                    selected ? VoltColors.accentAmber : VoltColors.textSecondary,
              )
            : null,
        label: Text(
          label,
          style: TextStyle(
            color: selected ? VoltColors.accentAmber : VoltColors.textPrimary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: VoltColors.amber18,
        backgroundColor: VoltColors.surface,
        side: BorderSide(
          color: selected ? VoltColors.amber50 : VoltColors.border,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        children: [
          _buildChip(
            label: 'Tous',
            selected: selectedRoom == null,
            onTap: () => onSelectRoom(null),
          ),
          for (final room in rooms)
            _buildChip(
              icon: roomIcon(room),
              label: room,
              selected: selectedRoom == room,
              onTap: () => onSelectRoom(room),
            ),
        ],
      ),
    );
  }
}

class _ResponsiveBentoGrid extends StatelessWidget {
  const _ResponsiveBentoGrid({
    required this.devices,
    required this.viewModel,
    required this.onOpenDevice,
  });

  final List<DeviceConfig> devices;
  final MainViewModel viewModel;
  final void Function(String deviceId) onOpenDevice;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 32;
        final cols = width < 640 ? 2 : (width <= 1020 ? 3 : 4);
        const gap = 12.0;
        final colWidth = (width - gap * (cols - 1)) / cols;
        final wideWidth = cols >= 2 ? (colWidth * 2 + gap) : width;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final dev in devices)
                SizedBox(
                  width: isWideBentoDevice(dev) ? wideWidth : colWidth,
                  child: DeviceBentoSlot(
                    key: ValueKey(dev.id),
                    device: dev,
                    stateListenable: viewModel.deviceStateNotifier(dev.id),
                    onOpenDevice: onOpenDevice,
                    onToggleChannel: viewModel.toggleChannel,
                    onToggleAllChannels: viewModel.toggleAllChannels,
                    onControlShutter: viewModel.controlShutter,
                    onRequestRenameChannel: (deviceId, ch) =>
                        showRenameChannelDialog(
                      context: context,
                      channel: ch,
                      onSave: (name) =>
                          viewModel.renameChannel(deviceId, ch.dpId, name),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyDevicesState extends StatelessWidget {
  const _EmptyDevicesState({
    required this.onAddDevice,
    required this.onOpenSync,
  });

  final VoidCallback onAddDevice;
  final VoidCallback onOpenSync;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: VoltColors.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: VoltColors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: VoltColors.amber14,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: VoltColors.amber35),
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: VoltColors.accentAmber,
                    size: 34,
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Aucun appareil configuré',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: VoltColors.textPrimary,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Appairez un nouvel appareil ou importez vos équipements Tuya / Smart Life pour un contrôle local instantané.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: VoltColors.textSecondary,
                    fontSize: 13.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onAddDevice,
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('Ajouter / Appairer un appareil'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: onOpenSync,
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: const Text('Synchroniser depuis le téléphone'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
