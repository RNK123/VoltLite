import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import '../../model/device_models.dart';
import '../../update/app_update_manager.dart';
import '../../viewmodel/main_viewmodel.dart';
import '../add_device_screen.dart';
import '../home_dialogs.dart';
import '../theme/volt_theme.dart';
import '../update_dialog.dart';
import '../volt_components.dart';
import 'desktop_device_cards.dart';
import 'desktop_inspector_panel.dart';

part 'desktop_workspace.dart';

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
  bool _searchOpen = false;
  String? _selectedDeviceId;

  @override
  void initState() {
    super.initState();
    widget.viewModel.addListener(_onViewModelChanged);
  }

  @override
  void didUpdateWidget(covariant DesktopShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.viewModel != widget.viewModel) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
      _onViewModelChanged();
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onViewModelChanged() {
    if (_selectedDeviceId != null &&
        widget.viewModel.findDevice(_selectedDeviceId!) == null) {
      _selectedDeviceId = null;
    }
  }

  void _selectDevice(String deviceId) {
    widget.viewModel.preWarmDevice(deviceId);
    setState(() {
      _selectedDeviceId = _selectedDeviceId == deviceId ? null : deviceId;
    });
  }

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchCtrl.clear();
    _searchFocus.unfocus();
    setState(() {
      _searchQuery = '';
      _searchOpen = false;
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
        backgroundColor: VoltColors.surface,
        title: const Text(
          'Supprimer l\'appareil ?',
          style: TextStyle(
            color: VoltColors.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          '« ${config.name} » sera retiré de VoltLite.',
          style: const TextStyle(
            color: VoltColors.textSecondary,
            fontSize: 13.5,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text(
              'Annuler',
              style: TextStyle(color: VoltColors.textSecondary),
            ),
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
    if (!mounted) return;
    if (confirmed == true) {
      if (_selectedDeviceId == config.id) {
        setState(() => _selectedDeviceId = null);
      }
      widget.viewModel.deleteDevice(config.id);
    }
  }

  void _handleEditSelected() {
    if (_searchFocus.hasFocus || _selectedDeviceId == null) return;
    if (widget.viewModel.findDevice(_selectedDeviceId!) != null) {
      _openAddEditModal(existingDeviceId: _selectedDeviceId);
    }
  }

  void _handleDeleteSelected() {
    if (_searchFocus.hasFocus || _selectedDeviceId == null) return;
    final dev = widget.viewModel.findDevice(_selectedDeviceId!);
    if (dev != null) _confirmDeleteDevice(dev);
  }

  void _handleEscape() {
    if (_searchOpen || _searchFocus.hasFocus || _searchQuery.isNotEmpty) {
      _closeSearch();
      return;
    }
    if (_selectedDeviceId != null) {
      setState(() => _selectedDeviceId = null);
    }
  }

  bool _matchesQuery(DeviceConfig d, String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    if (d.name.toLowerCase().contains(normalizedQuery)) return true;
    if (d.room.toLowerCase().contains(normalizedQuery)) return true;
    for (final ch in d.channels) {
      if (ch.name.toLowerCase().contains(normalizedQuery)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _openSearch,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _openAddEditModal(),
        const SingleActivator(LogicalKeyboardKey.keyE, control: true):
            _handleEditSelected,
        const SingleActivator(LogicalKeyboardKey.delete): _handleDeleteSelected,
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
              final roomCounts = <String, int>{};
              for (final d in devices) {
                final r = d.room.trim();
                if (r.isNotEmpty) {
                  if (!roomCounts.containsKey(r)) rooms.add(r);
                  roomCounts[r] = (roomCounts[r] ?? 0) + 1;
                }
              }

              final effectiveSelectedId = _selectedDeviceId != null &&
                      vm.findDevice(_selectedDeviceId!) != null
                  ? _selectedDeviceId
                  : null;

              final inspectorWidget = effectiveSelectedId != null
                  ? DesktopInspectorPanel(
                      key: ValueKey('inspector-$effectiveSelectedId'),
                      viewModel: vm,
                      deviceId: effectiveSelectedId,
                      onClose: () => setState(() => _selectedDeviceId = null),
                      onEdit: () => _openAddEditModal(
                        existingDeviceId: effectiveSelectedId,
                      ),
                      onDelete: () {
                        final dev = vm.findDevice(effectiveSelectedId);
                        if (dev != null) _confirmDeleteDevice(dev);
                      },
                    )
                  : null;

              final normalizedQuery = _searchQuery.trim().toLowerCase();
              final filtered = devices.where((d) {
                if (rooms.length > 1 &&
                    selectedRoom != null &&
                    d.room != selectedRoom) {
                  return false;
                }
                return _matchesQuery(d, normalizedQuery);
              }).toList();

              return LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 940;

                  return Stack(
                    children: [
                      Column(
                        children: [
                          _DesktopTopBar(
                            viewModel: vm,
                            searchOpen: _searchOpen,
                            searchController: _searchCtrl,
                            searchFocus: _searchFocus,
                            searchQuery: _searchQuery,
                            compact: compact,
                            onOpenSearch: _openSearch,
                            onCloseSearch: _closeSearch,
                            onSearchChanged: (q) =>
                                setState(() => _searchQuery = q),
                            onToggleLocalOnly: () =>
                                vm.setLocalOnlyMode(!vm.localOnlyMode),
                            onOpenPrivacy: () => showPrivacyDialog(
                              context: context,
                              viewModel: vm,
                            ),
                            onRescan: vm.rescanAndHealAllLanIps,
                            onOpenSync: () => showSyncDialog(
                              context: context,
                              viewModel: vm,
                            ),
                            onOpenUpdate: () {
                              if (!vm.updateState.value.isWorkflowActive) {
                                vm.checkForUpdatesManual();
                              }
                              showUpdateDialog(
                                context: context,
                                viewModel: vm,
                              );
                            },
                            onAddDevice: () => _openAddEditModal(),
                          ),
                          if (rooms.length > 1)
                            _DesktopRoomFilterBar(
                              rooms: rooms,
                              roomCounts: roomCounts,
                              totalCount: devices.length,
                              selectedRoom: selectedRoom,
                              onSelectRoom: vm.selectRoom,
                            ),
                          Expanded(
                            child: devices.isEmpty
                                ? _DesktopEmptyState(
                                    onAddDevice: () => _openAddEditModal(),
                                    onOpenSync: () => showSyncDialog(
                                      context: context,
                                      viewModel: vm,
                                    ),
                                  )
                                : filtered.isEmpty
                                    ? _DesktopFilteredEmpty(
                                        hasSearch: normalizedQuery.isNotEmpty,
                                        onReset: () {
                                          _closeSearch();
                                          vm.selectRoom(null);
                                        },
                                      )
                                    : _DesktopDeviceWorkspace(
                                        devices: filtered,
                                        viewModel: vm,
                                        selectedDeviceId: effectiveSelectedId,
                                        onSelectDevice: _selectDevice,
                                        onEditDevice: (id) => _openAddEditModal(
                                          existingDeviceId: id,
                                        ),
                                        onDeleteDevice: _confirmDeleteDevice,
                                      ),
                          ),
                        ],
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          ignoring: inspectorWidget == null,
                          child: AnimatedOpacity(
                            opacity: inspectorWidget != null ? 1.0 : 0.0,
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  setState(() => _selectedDeviceId = null),
                              child: const ColoredBox(
                                color: VoltColors.scrimDesktop,
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) =>
                              SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0.18, 0),
                              end: Offset.zero,
                            ).animate(animation),
                            child: FadeTransition(
                              opacity: animation,
                              child: child,
                            ),
                          ),
                          child: inspectorWidget != null
                              ? Material(
                                  key: ValueKey('panel-$effectiveSelectedId'),
                                  color: Colors.transparent,
                                  elevation: 16,
                                  shadowColor: const Color(0x88000000),
                                  child: inspectorWidget,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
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

class _DesktopTopBar extends StatelessWidget {
  const _DesktopTopBar({
    required this.viewModel,
    required this.searchOpen,
    required this.searchController,
    required this.searchFocus,
    required this.searchQuery,
    required this.compact,
    required this.onOpenSearch,
    required this.onCloseSearch,
    required this.onSearchChanged,
    required this.onToggleLocalOnly,
    required this.onOpenPrivacy,
    required this.onRescan,
    required this.onOpenSync,
    required this.onOpenUpdate,
    required this.onAddDevice,
  });

  final MainViewModel viewModel;
  final bool searchOpen;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final String searchQuery;
  final bool compact;
  final VoidCallback onOpenSearch;
  final VoidCallback onCloseSearch;
  final void Function(String) onSearchChanged;
  final VoidCallback onToggleLocalOnly;
  final VoidCallback onOpenPrivacy;
  final VoidCallback onRescan;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenUpdate;
  final VoidCallback onAddDevice;

  static (Color, String) _networkSummary(
    List<DeviceConfig> devices,
    Map<String, DeviceRuntimeState> states,
    bool localOnlyMode,
  ) {
    if (devices.isEmpty) {
      return (VoltColors.textSecondary, 'Prêt');
    }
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
    final msText = avgMs != null ? ' · ${avgMs}ms' : '';
    if (hasLan) {
      return (
        VoltColors.accentEmerald,
        localOnlyMode ? 'Local$msText' : 'LAN$msText',
      );
    }
    if (hasCloud) {
      return (VoltColors.accentCyan, 'Cloud$msText');
    }
    if (allOffline) {
      return (VoltColors.textSecondary, 'Hors ligne');
    }
    return (VoltColors.accentAmber, 'Connexion…');
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: VoltColors.sidebar,
        border: Border(
          bottom: BorderSide(color: VoltColors.borderSubtle),
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1080),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 16 : 24,
                  vertical: 12,
                ),
                child: Row(
              children: [
                // Brand + live status pill
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [VoltColors.amber28, VoltColors.surfaceElevated],
                    ),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: VoltColors.amber35),
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: VoltColors.accentAmber,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                const Text(
                  'VoltLite',
                  style: TextStyle(
                    color: VoltColors.textPrimary,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
                SizedBox(width: compact ? 8 : 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: ValueListenableBuilder<
                          Map<String, DeviceRuntimeState>>(
                        valueListenable: viewModel.runtimeStates,
                        builder: (_, states, __) {
                          final (dotColor, netLabel) = _networkSummary(
                            viewModel.devices,
                            states,
                            viewModel.localOnlyMode,
                          );
                          var totalWatts = 0.0;
                          var anyOn = false;
                          for (final d in viewModel.devices) {
                            final st = states[d.id];
                            if (st?.isAnyOn ?? false) anyOn = true;
                            final w = st?.power.watts ?? 0;
                            if (w > 0.05) totalWatts += w;
                          }
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _LiveStatusPill(
                                dotColor: dotColor,
                                label: netLabel,
                              ),
                              if (totalWatts > 0.5 &&
                                  !(compact && searchOpen)) ...[
                                const SizedBox(width: 6),
                                _WattsStatusPill(
                                  watts: totalWatts,
                                ),
                              ],
                              if (anyOn && !(compact && searchOpen)) ...[
                                const SizedBox(width: 8),
                                _AllOffLockControl(
                                  locked: viewModel.allOffLocked,
                                  onToggleLock: () => viewModel.setAllOffLocked(
                                    !viewModel.allOffLocked,
                                  ),
                                  onTurnAllOff: viewModel.turnAllOff,
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
                SizedBox(width: compact ? 8 : 12),
                // Right action controls
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 170),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  child: searchOpen
                      ? SizedBox(
                          key: const ValueKey('search-field'),
                          width: compact ? 136 : 206,
                          height: 34,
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
                              hintStyle: const TextStyle(
                                color: VoltColors.textSecondary,
                                fontSize: 12.5,
                              ),
                              fillColor: VoltColors.surface,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: 16,
                                color: VoltColors.textSecondary,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              suffixIcon: IconButton(
                                tooltip: 'Fermer la recherche (Échap)',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                onPressed: onCloseSearch,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                  color: VoltColors.textSecondary,
                                ),
                              ),
                              suffixIconConstraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 28,
                              ),
                            ),
                          ),
                        )
                      : _HeaderIconButton(
                          key: const ValueKey('search-btn'),
                          icon: Icons.search_rounded,
                          tooltip: 'Rechercher (Ctrl+K)',
                          onTap: onOpenSearch,
                        ),
                ),
                const SizedBox(width: 8),
                _LocalModePill(
                  localOnly: viewModel.localOnlyMode,
                  onToggle: onToggleLocalOnly,
                  onSecondaryTap: onOpenPrivacy,
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<bool>(
                  valueListenable: viewModel.isScanning,
                  builder: (_, scanning, __) => _HeaderIconButton(
                    icon: Icons.radar_rounded,
                    tooltip: scanning
                        ? 'Scan LAN en cours…'
                        : 'Rescan réseau LAN (Ctrl+R / F5)',
                    loading: scanning,
                    onTap: scanning ? null : onRescan,
                  ),
                ),
                const SizedBox(width: 6),
                _HeaderIconButton(
                  icon: Icons.smartphone_rounded,
                  tooltip: 'Synchro Téléphone',
                  onTap: onOpenSync,
                ),
                const SizedBox(width: 6),
                ValueListenableBuilder<UpdateState>(
                  valueListenable: viewModel.updateState,
                  builder: (_, upState, __) {
                    final hasUpdate = upState.hasActionableUpdate;
                    return _HeaderIconButton(
                      icon: Icons.system_update_alt_rounded,
                      tooltip: upState.bannerLabel ?? 'Mises à jour',
                      badgeDot: hasUpdate,
                      onTap: onOpenUpdate,
                    );
                  },
                ),
                const SizedBox(width: 10),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Tooltip(
                    message: 'Ajouter un appareil (Ctrl+N)',
                    child: FilledButton.icon(
                      onPressed: onAddDevice,
                      style: FilledButton.styleFrom(
                        backgroundColor: VoltColors.accentAmber,
                        foregroundColor: VoltColors.background,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        minimumSize: const Size(0, 34),
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 17),
                      label: const Text(
                        'Ajouter',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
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
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.lock_rounded,
                            size: 13.5,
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
            ValueListenableBuilder<bool>(
              valueListenable: viewModel.isScanning,
              builder: (_, scanning, __) => scanning
                  ? const LinearProgressIndicator(
                      minHeight: 2,
                      backgroundColor: Colors.transparent,
                      color: VoltColors.accentAmber,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
