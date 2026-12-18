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
      onRefresh: () => viewModel.refreshDevice(dev.id),
      onEdit: () => onEditDevice(dev.id),
      onDelete: () => onDeleteDevice(dev),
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

  Widget _buildAlignedRows(
    BuildContext context,
    List<DeviceConfig> group,
    int columns,
  ) {
    const gap = 12.0;
    final rows = <Widget>[];
    for (var i = 0; i < group.length; i += columns) {
      final slice = group.sublist(
        i,
        (i + columns) > group.length ? group.length : (i + columns),
      );
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var c = 0; c < columns; c++) ...[
              if (c > 0) const SizedBox(width: gap),
              Expanded(
                child: c < slice.length
                    ? _buildCard(context, slice[c])
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
      if (i + columns < group.length) {
        rows.add(const SizedBox(height: gap));
      }
    }
    return Column(children: rows);
  }

  @override
  Widget build(BuildContext context) {
    final compactDevices = <DeviceConfig>[];
    final multiDevices = <DeviceConfig>[];
    final shutterDevices = <DeviceConfig>[];

    for (final d in devices) {
      if (d.type == DeviceType.rollerShutter) {
        shutterDevices.add(d);
      } else if (d.type == DeviceType.powerStrip ||
          (d.type == DeviceType.wallSwitch && d.channels.length >= 2)) {
        multiDevices.add(d);
      } else {
        compactDevices.add(d);
      }
    }

    final nonEmptyGroups = [
      if (compactDevices.isNotEmpty) 'compact',
      if (multiDevices.isNotEmpty) 'multi',
      if (shutterDevices.isNotEmpty) 'shutter',
    ].length;
    final showSectionLabels = nonEmptyGroups > 1;

    return LayoutBuilder(
      builder: (context, constraints) {
        final usableWidth = constraints.maxWidth.clamp(0.0, 1360.0) - 48;
        final compactCols = usableWidth < 500
            ? 1
            : (usableWidth < 760 ? 2 : (usableWidth < 1080 ? 3 : 4));
        final wideCols = usableWidth < 780 ? 1 : 2;

        return Scrollbar(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1312),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (compactDevices.isNotEmpty) ...[
                      if (showSectionLabels)
                        _WorkspaceSectionHeader(
                          title: 'PRISES & INTERRUPTEURS',
                          count: compactDevices.length,
                        ),
                      _buildAlignedRows(context, compactDevices, compactCols),
                    ],
                    if (multiDevices.isNotEmpty) ...[
                      if (compactDevices.isNotEmpty) const SizedBox(height: 24),
                      if (showSectionLabels)
                        _WorkspaceSectionHeader(
                          title: 'MULTIPRISES & CANAUX',
                          count: multiDevices.length,
                        ),
                      _buildAlignedRows(context, multiDevices, wideCols),
                    ],
                    if (shutterDevices.isNotEmpty) ...[
                      if (compactDevices.isNotEmpty || multiDevices.isNotEmpty)
                        const SizedBox(height: 24),
                      if (showSectionLabels)
                        _WorkspaceSectionHeader(
                          title: 'VOLETS ROULANTS',
                          count: shutterDevices.length,
                        ),
                      _buildAlignedRows(context, shutterDevices, wideCols),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WorkspaceSectionHeader extends StatelessWidget {
  const _WorkspaceSectionHeader({
    required this.title,
    required this.count,
  });

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: VoltColors.textMuted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: VoltColors.surface,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: VoltColors.borderSubtle),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                color: VoltColors.textSecondary,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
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
    required this.activeOnly,
    required this.hasSearch,
    required this.onReset,
  });

  final bool activeOnly;
  final bool hasSearch;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final msg = hasSearch
        ? 'Aucun appareil ne correspond à votre recherche.'
        : (activeOnly
            ? 'Aucun appareil n\'est actuellement allumé.'
            : 'Aucun appareil dans cette pièce.');

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            hasSearch ? Icons.search_off_rounded : Icons.power_off_rounded,
            size: 36,
            color: VoltColors.textMuted,
          ),
          const SizedBox(height: 12),
          Text(
            msg,
            style: const TextStyle(
              color: VoltColors.textSecondary,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: onReset,
            child: const Text('Afficher tous les appareils'),
          ),
        ],
      ),
    );
  }
}
