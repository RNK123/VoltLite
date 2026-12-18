import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import '../../model/device_models.dart';
import '../../viewmodel/main_viewmodel.dart';
import '../add_device_screen.dart';
import '../home_dialogs.dart';
import '../theme/volt_theme.dart';
import '../update_dialog.dart';
import 'desktop_device_cards.dart';
import 'desktop_inspector_panel.dart';
import 'desktop_sidebar.dart';

class DesktopShell extends StatefulWidget {
  const DesktopShell({
    super.key,
    required this.viewModel,
  });

  final MainViewModel viewModel;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  String _searchQuery = '';
  bool _activeOnly = false;
  String? _selectedDeviceId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _selectDevice(String deviceId) {
    widget.viewModel.preWarmDevice(deviceId);
    setState(() {
      _selectedDeviceId = _selectedDeviceId == deviceId ? null : deviceId;
    });
  }

  void _openAddEditModal({String? existingDeviceId}) {
    showAddEditDeviceDialog(
      context: context,
      viewModel: widget.viewModel,
      existingDeviceId: existingDeviceId,
    );
  }

  Future<void> _confirmDeleteDevice(DeviceConfig config) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer l\'appareil ?'),
        content: Text('« ${config.name} » sera retiré de VoltLite.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: VoltColors.accentCoral,
              foregroundColor: VoltColors.textPrimary,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      if (_selectedDeviceId == config.id) {
        setState(() => _selectedDeviceId = null);
      }
      widget.viewModel.deleteDevice(config.id);
    }
  }

  void _handleEscape() {
    if (_searchFocus.hasFocus || _searchQuery.isNotEmpty) {
      _searchCtrl.clear();
      setState(() => _searchQuery = '');
      _searchFocus.unfocus();
      return;
    }
    if (_selectedDeviceId != null) {
      setState(() => _selectedDeviceId = null);
    }
  }

  bool _matchesQuery(DeviceConfig d, String q) {
    if (q.isEmpty) return true;
    final lower = q.toLowerCase();
    if (d.name.toLowerCase().contains(lower)) return true;
    if (d.room.toLowerCase().contains(lower)) return true;
    for (final ch in d.channels) {
      if (ch.name.toLowerCase().contains(lower)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            _searchFocus.requestFocus(),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _openAddEditModal(),
        const SingleActivator(LogicalKeyboardKey.keyR, control: true):
            vm.rescanAndHealAllLanIps,
        const SingleActivator(LogicalKeyboardKey.f5):
            vm.rescanAndHealAllLanIps,
        const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: VoltColors.background,
          body: ListenableBuilder(
            listenable: vm,
            builder: (context, _) {
              final devices = vm.devices;
              final selectedRoom = vm.selectedRoom;
              final rooms = <String>[];
              for (final d in devices) {
                if (d.room.trim().isNotEmpty && !rooms.contains(d.room)) {
                  rooms.add(d.room);
                }
              }

              final effectiveSelectedId = _selectedDeviceId != null &&
                      vm.findDevice(_selectedDeviceId!) != null
                  ? _selectedDeviceId
                  : null;

              return LayoutBuilder(
                builder: (context, shellConstraints) {
                  final dockInspector = shellConstraints.maxWidth >= 1060;
                  final workspaceColumn = Column(
                    children: [
                      _DesktopWorkspaceHeader(
                        title: _activeOnly
                            ? 'Appareils actifs'
                            : (selectedRoom ?? 'Tous les appareils'),
                        viewModel: vm,
                        searchController: _searchCtrl,
                        searchFocus: _searchFocus,
                        searchQuery: _searchQuery,
                        compact: shellConstraints.maxWidth < 980,
                        onSearchChanged: (q) =>
                            setState(() => _searchQuery = q),
                        onClearSearch: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                        onRescan: vm.rescanAndHealAllLanIps,
                        onAddDevice: () => _openAddEditModal(),
                      ),
                      const Divider(height: 1, color: VoltColors.borderSubtle),
                      Expanded(
                        child: devices.isEmpty
                            ? _DesktopEmptyState(
                                onAddDevice: () => _openAddEditModal(),
                                onOpenSync: () => showSyncDialog(
                                  context: context,
                                  viewModel: vm,
                                ),
                              )
                            : ValueListenableBuilder<
                                Map<String, DeviceRuntimeState>>(
                                valueListenable: vm.runtimeStates,
                                builder: (context, states, _) {
                                  final filtered = devices.where((d) {
                                    if (!_activeOnly &&
                                        selectedRoom != null &&
                                        d.room != selectedRoom) {
                                      return false;
                                    }
                                    if (_activeOnly &&
                                        !(states[d.id]?.isAnyOn ?? false)) {
                                      return false;
                                    }
                                    return _matchesQuery(d, _searchQuery);
                                  }).toList();

                                  if (filtered.isEmpty) {
                                    return _DesktopFilteredEmpty(
                                      activeOnly: _activeOnly,
                                      hasSearch: _searchQuery.isNotEmpty,
                                      onReset: () {
                                        _searchCtrl.clear();
                                        setState(() {
                                          _searchQuery = '';
                                          _activeOnly = false;
                                        });
                                        vm.selectRoom(null);
                                      },
                                    );
                                  }

                                  return _DesktopDeviceWorkspace(
                                    devices: filtered,
                                    viewModel: vm,
                                    selectedDeviceId: effectiveSelectedId,
                                    onSelectDevice: _selectDevice,
                                    onEditDevice: (id) =>
                                        _openAddEditModal(existingDeviceId: id),
                                    onDeleteDevice: _confirmDeleteDevice,
                                  );
                                },
                              ),
                      ),
                    ],
                  );

                  final inspectorWidget = effectiveSelectedId != null
                      ? DesktopInspectorPanel(
                          key: ValueKey('inspector-$effectiveSelectedId'),
                          viewModel: vm,
                          deviceId: effectiveSelectedId,
                          onClose: () =>
                              setState(() => _selectedDeviceId = null),
                          onEdit: () => _openAddEditModal(
                            existingDeviceId: effectiveSelectedId,
                          ),
                          onDelete: () {
                            final dev = vm.findDevice(effectiveSelectedId);
                            if (dev != null) _confirmDeleteDevice(dev);
                          },
                        )
                      : null;

                  return Row(
                    children: [
                      DesktopSidebar(
                        viewModel: vm,
                        rooms: rooms,
                        selectedRoom: selectedRoom,
                        activeOnly: _activeOnly,
                        onSelectAll: () {
                          setState(() => _activeOnly = false);
                          vm.selectRoom(null);
                        },
                        onSelectActiveOnly: () {
                          setState(() => _activeOnly = true);
                          vm.selectRoom(null);
                        },
                        onSelectRoom: (room) {
                          setState(() => _activeOnly = false);
                          vm.selectRoom(room);
                        },
                        onOpenSync: () =>
                            showSyncDialog(context: context, viewModel: vm),
                        onOpenPrivacy: () =>
                            showPrivacyDialog(context: context, viewModel: vm),
                        onOpenUpdate: () {
                          vm.checkForUpdatesManual();
                          showUpdateDialog(context: context, viewModel: vm);
                        },
                      ),
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(child: workspaceColumn),
                            if (!dockInspector && inspectorWidget != null) ...[
                              Positioned.fill(
                                child: GestureDetector(
                                  onTap: () =>
                                      setState(() => _selectedDeviceId = null),
                                  child: const ColoredBox(
                                    color: Color(0x7A000000),
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                bottom: 0,
                                right: 0,
                                child: inspectorWidget,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (dockInspector && inspectorWidget != null)
                        inspectorWidget,
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DesktopWorkspaceHeader extends StatelessWidget {
  const _DesktopWorkspaceHeader({
    required this.title,
    required this.viewModel,
    required this.searchController,
    required this.searchFocus,
    required this.searchQuery,
    required this.compact,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onRescan,
    required this.onAddDevice,
  });

  final String title;
  final MainViewModel viewModel;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final String searchQuery;
  final bool compact;
  final void Function(String) onSearchChanged;
  final VoidCallback onClearSearch;
  final VoidCallback onRescan;
  final VoidCallback onAddDevice;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 62,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      color: VoltColors.background,
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: VoltColors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ValueListenableBuilder<Map<String, DeviceRuntimeState>>(
                  valueListenable: viewModel.runtimeStates,
                  builder: (_, states, __) {
                    var activeCount = 0;
                    var totalWatts = 0.0;
                    for (final d in viewModel.devices) {
                      final st = states[d.id];
                      if (st == null) continue;
                      if (st.isAnyOn) activeCount++;
                      if (st.power.watts > 0.05) totalWatts += st.power.watts;
                    }
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (activeCount > 0)
                          _HeaderStatPill(
                            icon: Icons.power_settings_new_rounded,
                            label:
                                '$activeCount actif${activeCount > 1 ? 's' : ''}',
                            color: VoltColors.accentAmber,
                            bg: VoltColors.amber14,
                            border: VoltColors.amber28,
                          ),
                        if (totalWatts > 0.5) ...[
                          const SizedBox(width: 6),
                          _HeaderStatPill(
                            icon: Icons.bolt_rounded,
                            label: '${totalWatts.toStringAsFixed(1)} W',
                            color: VoltColors.accentCyan,
                            bg: VoltColors.cyan12,
                            border: VoltColors.cyan28,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: compact ? 156 : 218,
            height: 35,
            child: TextField(
              controller: searchController,
              focusNode: searchFocus,
              onChanged: onSearchChanged,
              style: const TextStyle(
                color: VoltColors.textPrimary,
                fontSize: 12.5,
              ),
              decoration: InputDecoration(
                hintText: 'Rechercher…',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  size: 16,
                  color: VoltColors.textMuted,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
                suffixIcon: searchQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Effacer',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: onClearSearch,
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: VoltColors.textMuted,
                        ),
                      )
                    : (compact
                        ? null
                        : Padding(
                            padding: const EdgeInsets.only(right: 7),
                            child: Center(
                              widthFactor: 1,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: VoltColors.surface,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: VoltColors.border),
                                ),
                                child: const Text(
                                  'Ctrl+K',
                                  style: TextStyle(
                                    color: VoltColors.textMuted,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          )),
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 30,
                  minHeight: 28,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ValueListenableBuilder<bool>(
            valueListenable: viewModel.isScanning,
            builder: (_, scanning, __) => Tooltip(
              message: 'Rescan réseau LAN (Ctrl+R)',
              child: OutlinedButton.icon(
                onPressed: onRescan,
                style: OutlinedButton.styleFrom(
                  backgroundColor: VoltColors.surface,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 35),
                ),
                icon: scanning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: VoltColors.accentAmber,
                        ),
                      )
                    : const Icon(Icons.radar_rounded, size: 16),
                label: const Text('LAN', style: TextStyle(fontSize: 12.5)),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: 'Ajouter un appareil (Ctrl+N)',
            child: FilledButton.icon(
              onPressed: onAddDevice,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 13,
                  vertical: 8,
                ),
                minimumSize: const Size(0, 35),
              ),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Ajouter', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderStatPill extends StatelessWidget {
  const _HeaderStatPill({
    required this.icon,
    required this.label,
    required this.color,
    required this.bg,
    required this.border,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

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
