part of 'desktop_shell.dart';

class _DesktopDeviceWorkspace extends StatelessWidget {
  const _DesktopDeviceWorkspace({
    required this.devices,
    required this.viewModel,
    required this.selectedDeviceId,
    required this.onSelectDevice,
    required this.onEditDevice,
    required this.onDeleteDevice,
  });

  final List<DeviceConfig> devices;
  final MainViewModel viewModel;
  final String? selectedDeviceId;
  final void Function(String deviceId) onSelectDevice;
  final void Function(String deviceId) onEditDevice;
  final void Function(DeviceConfig config) onDeleteDevice;

  Widget _buildCard(BuildContext context, DeviceConfig dev) {
    return DesktopDeviceCardSlot(
      key: ValueKey('desk-card-${dev.id}'),
      device: dev,
      stateListenable: viewModel.deviceStateNotifier(dev.id),
      selected: selectedDeviceId == dev.id,
      onSelect: () => onSelectDevice(dev.id),
      onHover: () => viewModel.preWarmDevice(dev.id),
      onRefresh: () => viewModel.refreshDevice(dev.id),
      onEdit: () => onEditDevice(dev.id),
      onDelete: () => onDeleteDevice(dev),
      onToggleLock: () => viewModel.setDeviceLocked(dev.id, !dev.locked),
      onToggleChannelLock: (dp, locked) =>
          viewModel.setChannelLocked(dev.id, dp, locked),
      onToggleChannel: (dp) => viewModel.toggleChannel(dev.id, dp),
      onToggleAllChannels: (on) => viewModel.toggleAllChannels(dev.id, on),
      onControlShutter: (act) => viewModel.controlShutter(dev.id, act),
      onSetShutterPosition: (pct) => viewModel.setShutterPosition(dev.id, pct),
      onRequestRenameChannel: (ch) => showRenameChannelDialog(
        context: context,
        channel: ch,
        onSave: (name) => viewModel.renameChannel(dev.id, ch.dpId, name),
      ),
    );
  }

  Widget _buildUniformGrid(BuildContext context, int columns) {
    const gap = 12.0;
    final rows = <Widget>[];
    for (var i = 0; i < devices.length; i += columns) {
      final isSingleTail = columns == 2 && (i + 1 == devices.length);
      if (isSingleTail) {
        rows.add(_buildCard(context, devices[i]));
      } else {
        rows.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: gap),
                Expanded(
                  child: (i + c) < devices.length
                      ? _buildCard(context, devices[i + c])
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        );
      }
      if (i + columns < devices.length) {
        rows.add(const SizedBox(height: gap));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxColumns = constraints.maxWidth < 680
            ? 1
            : (constraints.maxWidth >= 1260 ? 3 : 2);
        final columns =
            devices.length < maxColumns ? devices.length : maxColumns;
        final containerMaxWidth = devices.length == 1 ? 560.0 : 1080.0;

        return Scrollbar(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: containerMaxWidth),
                child: _buildUniformGrid(context, columns),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DesktopEmptyState extends StatelessWidget {
  const _DesktopEmptyState({
    required this.onAddDevice,
    required this.onOpenSync,
  });

  final VoidCallback onAddDevice;
  final VoidCallback onOpenSync;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: VoltColors.amber14,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: VoltColors.amber35),
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  color: VoltColors.accentAmber,
                  size: 30,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Aucun appareil configuré',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: VoltColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Synchronisez votre téléphone sur le même Wi-Fi ou ajoutez directement vos prises, multiprises et volets Tuya en local.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: VoltColors.textSecondary,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onOpenSync,
                    icon: const Icon(Icons.smartphone_rounded, size: 16),
                    label: const Text('Synchro Téléphone'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: onAddDevice,
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Ajouter un appareil'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopFilteredEmpty extends StatelessWidget {
  const _DesktopFilteredEmpty({
    required this.hasSearch,
    required this.onReset,
  });

  final bool hasSearch;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final msg = hasSearch
        ? 'Aucun appareil ne correspond à votre recherche.'
        : 'Aucun appareil dans cette pièce.';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: VoltColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: VoltColors.border),
                ),
                child: Icon(
                  hasSearch
                      ? Icons.search_off_rounded
                      : Icons.devices_other_rounded,
                  size: 24,
                  color: VoltColors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                msg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: VoltColors.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: onReset,
                icon: const Icon(Icons.restart_alt_rounded, size: 16),
                label: const Text('Réinitialiser les filtres'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveStatusPill extends StatelessWidget {
  const _LiveStatusPill({
    required this.dotColor,
    required this.label,
  });

  final Color dotColor;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: VoltColors.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: VoltColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6.5,
            height: 6.5,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: VoltColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _WattsStatusPill extends StatelessWidget {
  const _WattsStatusPill({required this.watts});

  final double watts;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: VoltColors.cyan12,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: VoltColors.cyan28),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.bolt_rounded,
            size: 12.5,
            color: VoltColors.accentCyan,
          ),
          const SizedBox(width: 3),
          Text(
            '${watts.toStringAsFixed(1)} W',
            style: const TextStyle(
              color: VoltColors.accentCyan,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _AllOffLockControl extends StatelessWidget {
  const _AllOffLockControl({
    required this.locked,
    required this.onToggleLock,
    required this.onTurnAllOff,
  });

  final bool locked;
  final VoidCallback onToggleLock;
  final VoidCallback onTurnAllOff;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Tooltip(
            message: locked
                ? '« Tout couper » verrouillé — cliquer pour déverrouiller'
                : '« Tout couper » déverrouillé — cliquer pour verrouiller',
            child: Material(
              color: locked ? VoltColors.amber16 : VoltColors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
                side: BorderSide(
                  color: locked ? VoltColors.amber50 : VoltColors.border,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onToggleLock,
                hoverColor: VoltColors.surfaceElevated,
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: Icon(
                    locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                    size: 14.5,
                    color: locked
                        ? VoltColors.accentAmber
                        : VoltColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Tooltip(
            message: locked
                ? 'Protégé contre l\'arrêt accidentel — déverrouillez le cadenas à gauche'
                : 'Couper tous les appareils non verrouillés',
            child: Material(
              color: locked ? VoltColors.surface : VoltColors.coral14,
              shape: StadiumBorder(
                side: BorderSide(
                  color: locked ? VoltColors.border : VoltColors.coral28,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTurnAllOff,
                hoverColor:
                    locked ? VoltColors.surfaceElevated : VoltColors.coral28,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        locked
                            ? Icons.lock_outline_rounded
                            : Icons.power_settings_new_rounded,
                        size: 13.5,
                        color: locked
                            ? VoltColors.textSecondary
                            : VoltColors.accentCoral,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Tout couper',
                        style: TextStyle(
                          color: locked
                              ? VoltColors.textSecondary
                              : VoltColors.accentCoral,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LocalModePill extends StatelessWidget {
  const _LocalModePill({
    required this.localOnly,
    required this.onToggle,
    required this.onSecondaryTap,
  });

  final bool localOnly;
  final VoidCallback onToggle;
  final VoidCallback onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Tooltip(
        message: localOnly
            ? 'Mode 100 % Local actif (clic droit : détails confidentialité)'
            : 'Activer le mode 100 % Local (bloquer le cloud)',
        child: GestureDetector(
          onSecondaryTap: onSecondaryTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            decoration: ShapeDecoration(
              color: localOnly ? VoltColors.emerald14 : VoltColors.surface,
              shape: StadiumBorder(
                side: BorderSide(
                  color: localOnly ? VoltColors.emerald40 : VoltColors.border,
                ),
              ),
            ),
            child: Material(
              color: Colors.transparent,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onToggle,
                hoverColor: localOnly
                    ? VoltColors.emerald18
                    : VoltColors.surfaceElevated,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        localOnly
                            ? Icons.shield_rounded
                            : Icons.shield_outlined,
                        size: 14.5,
                        color: localOnly
                            ? VoltColors.accentEmerald
                            : VoltColors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '100 % Local',
                        style: TextStyle(
                          color: localOnly
                              ? VoltColors.accentEmerald
                              : VoltColors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.loading = false,
    this.badgeDot = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool loading;
  final bool badgeDot;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: VoltColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: VoltColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            hoverColor: VoltColors.surfaceElevated,
            child: SizedBox(
              width: 34,
              height: 34,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (loading)
                    const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: VoltColors.accentAmber,
                      ),
                    )
                  else
                    Icon(
                      icon,
                      size: 17,
                      color: onTap == null
                          ? VoltColors.textMuted
                          : VoltColors.textPrimary,
                    ),
                  if (badgeDot)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: VoltColors.accentAmber,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopRoomFilterBar extends StatelessWidget {
  const _DesktopRoomFilterBar({
    required this.rooms,
    required this.roomCounts,
    required this.totalCount,
    required this.selectedRoom,
    required this.onSelectRoom,
  });

  final List<String> rooms;
  final Map<String, int> roomCounts;
  final int totalCount;
  final String? selectedRoom;
  final void Function(String? room) onSelectRoom;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: VoltColors.background,
        border: Border(
          bottom: BorderSide(color: VoltColors.borderSubtle),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            child: Row(
              children: [
                _RoomFilterChip(
                  label: 'Tous',
                  count: totalCount,
                  selected: selectedRoom == null,
                  onTap: () => onSelectRoom(null),
                ),
                for (final room in rooms) ...[
                  const SizedBox(width: 8),
                  _RoomFilterChip(
                    icon: roomIcon(room),
                    label: room,
                    count: roomCounts[room] ?? 0,
                    selected: selectedRoom == room,
                    onTap: () => onSelectRoom(room),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoomFilterChip extends StatelessWidget {
  const _RoomFilterChip({
    this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final IconData? icon;
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        decoration: ShapeDecoration(
          color: selected ? VoltColors.amber16 : VoltColors.surface,
          shape: StadiumBorder(
            side: BorderSide(
              color: selected ? VoltColors.amber50 : VoltColors.border,
            ),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            hoverColor:
                selected ? VoltColors.amber28 : VoltColors.surfaceElevated,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: 14,
                      color: selected
                          ? VoltColors.accentAmber
                          : VoltColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      color: selected
                          ? VoltColors.accentAmber
                          : VoltColors.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
                    decoration: BoxDecoration(
                      color: selected
                          ? VoltColors.amber18
                          : VoltColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$count',
                      style: TextStyle(
                        color: selected
                            ? VoltColors.accentAmber
                            : VoltColors.textSecondary,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
