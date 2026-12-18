import 'package:flutter/material.dart' hide ConnectionState;

import '../../model/device_models.dart';
import '../../update/app_update_manager.dart';
import '../../viewmodel/main_viewmodel.dart';
import '../theme/volt_theme.dart';
import '../volt_components.dart';

class DesktopSidebar extends StatelessWidget {
  const DesktopSidebar({
    super.key,
    required this.viewModel,
    required this.rooms,
    required this.selectedRoom,
    required this.activeOnly,
    required this.onSelectAll,
    required this.onSelectActiveOnly,
    required this.onSelectRoom,
    required this.onOpenSync,
    required this.onOpenPrivacy,
    required this.onOpenUpdate,
  });

  final MainViewModel viewModel;
  final List<String> rooms;
  final String? selectedRoom;
  final bool activeOnly;
  final VoidCallback onSelectAll;
  final VoidCallback onSelectActiveOnly;
  final void Function(String room) onSelectRoom;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenPrivacy;
  final VoidCallback onOpenUpdate;

  static const double width = 238;

  @override
  Widget build(BuildContext context) {
    final devices = viewModel.devices;

    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: VoltColors.sidebar,
        border: Border(
          right: BorderSide(color: VoltColors.borderSubtle),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BrandHeader(viewModel: viewModel),
          const Divider(height: 1, color: VoltColors.borderSubtle),
          Expanded(
            child: ValueListenableBuilder<Map<String, DeviceRuntimeState>>(
              valueListenable: viewModel.runtimeStates,
              builder: (_, states, __) {
                var totalActive = 0;
                final roomTotals = <String, int>{};
                final roomActives = <String, int>{};
                for (final d in devices) {
                  final isOn = states[d.id]?.isAnyOn ?? false;
                  if (isOn) totalActive++;
                  if (d.room.trim().isNotEmpty) {
                    roomTotals[d.room] = (roomTotals[d.room] ?? 0) + 1;
                    if (isOn) {
                      roomActives[d.room] = (roomActives[d.room] ?? 0) + 1;
                    }
                  }
                }

                return ListView(
                  padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
                  children: [
                    const _SidebarSectionLabel('VUES'),
                    const SizedBox(height: 4),
                    _SidebarNavItem(
                      icon: Icons.grid_view_rounded,
                      label: 'Tous les appareils',
                      selected: selectedRoom == null && !activeOnly,
                      count: devices.length,
                      hasActiveDot: totalActive > 0,
                      onTap: onSelectAll,
                    ),
                    if (devices.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      _SidebarNavItem(
                        icon: Icons.bolt_rounded,
                        label: 'Actifs',
                        selected: activeOnly,
                        count: totalActive,
                        accentCount: totalActive > 0,
                        onTap: onSelectActiveOnly,
                      ),
                    ],
                    if (rooms.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      const _SidebarSectionLabel('PIÈCES'),
                      const SizedBox(height: 4),
                      for (final room in rooms) ...[
                        _SidebarNavItem(
                          icon: roomIcon(room),
                          label: room,
                          selected: !activeOnly && selectedRoom == room,
                          count: roomTotals[room] ?? 0,
                          hasActiveDot: (roomActives[room] ?? 0) > 0,
                          onTap: () => onSelectRoom(room),
                        ),
                        const SizedBox(height: 2),
                      ],
                    ],
                  ],
                );
              },
            ),
          ),
          const Divider(height: 1, color: VoltColors.borderSubtle),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _LocalModeCard(
                  localOnly: viewModel.localOnlyMode,
                  onToggle: viewModel.setLocalOnlyMode,
                  onOpenDetails: onOpenPrivacy,
                ),
                const SizedBox(height: 6),
                _SidebarActionRow(
                  icon: Icons.smartphone_rounded,
                  label: 'Synchro Téléphone',
                  onTap: onOpenSync,
                ),
                const SizedBox(height: 2),
                ValueListenableBuilder<UpdateState>(
                  valueListenable: viewModel.updateState,
                  builder: (_, upState, __) {
                    final badge = switch (upState) {
                      UpdateAvailable(:final release) => 'v${release.version}',
                      UpdateDownloading() => 'Téléch…',
                      UpdateVerifying() => 'Vérif…',
                      UpdateReadyToInstall() => 'Installer',
                      _ => null,
                    };
                    return _SidebarActionRow(
                      icon: Icons.system_update_alt_rounded,
                      label: 'Mises à jour',
                      badgeText: badge,
                      highlight: badge != null,
                      onTap: onOpenUpdate,
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader({required this.viewModel});

  final MainViewModel viewModel;

  static (Color, String) _networkSummary(
    List<DeviceConfig> devices,
    Map<String, DeviceRuntimeState> states,
    bool localOnlyMode,
  ) {
    if (devices.isEmpty) {
      return (VoltColors.textMuted, 'Prêt • Aucun appareil');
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
    final msText = avgMs != null ? ' · $avgMs ms' : '';
    if (hasLan) {
      return (
        VoltColors.accentEmerald,
        localOnlyMode ? 'LAN Local$msText' : 'LAN$msText',
      );
    }
    if (hasCloud) {
      return (VoltColors.accentCyan, 'Cloud$msText');
    }
    if (allOffline) {
      return (VoltColors.textMuted, 'Hors ligne');
    }
    return (VoltColors.accentAmber, 'Connexion…');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [VoltColors.amber28, VoltColors.surfaceElevated],
              ),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: VoltColors.amber35),
              boxShadow: const [
                BoxShadow(
                  color: VoltColors.amber10,
                  blurRadius: 12,
                  spreadRadius: 0,
                ),
              ],
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: VoltColors.accentAmber,
              size: 21,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Flexible(
                      child: Text(
                        'VoltLite',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: VoltColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: VoltColors.surfaceElevated,
                        borderRadius: BorderRadius.circular(5),
                        border: Border.all(color: VoltColors.border),
                      ),
                      child: Text(
                        'v${viewModel.appVersion}',
                        style: const TextStyle(
                          color: VoltColors.textMuted,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                ValueListenableBuilder<Map<String, DeviceRuntimeState>>(
                  valueListenable: viewModel.runtimeStates,
                  builder: (_, states, __) {
                    final (dotColor, label) = _networkSummary(
                      viewModel.devices,
                      states,
                      viewModel.localOnlyMode,
                    );
                    return Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: VoltColors.textSecondary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarSectionLabel extends StatelessWidget {
  const _SidebarSectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Text(
        text,
        style: const TextStyle(
          color: VoltColors.textMuted,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
        ),
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.count,
    required this.onTap,
    this.hasActiveDot = false,
    this.accentCount = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final int count;
  final VoidCallback onTap;
  final bool hasActiveDot;
  final bool accentCount;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.selected
        ? VoltColors.surfaceElevated
        : (_hovered ? VoltColors.surface : Colors.transparent);
    final border = widget.selected
        ? VoltColors.borderStrong
        : (_hovered ? VoltColors.borderSubtle : Colors.transparent);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: border),
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 17,
                color: widget.selected
                    ? VoltColors.accentAmber
                    : (_hovered
                        ? VoltColors.textPrimary
                        : VoltColors.textSecondary),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.selected
                        ? VoltColors.textPrimary
                        : (_hovered
                            ? VoltColors.textPrimary
                            : VoltColors.textSecondary),
                    fontSize: 13,
                    fontWeight:
                        widget.selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (widget.hasActiveDot) ...[
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: VoltColors.accentAmber,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: widget.accentCount
                      ? VoltColors.amber16
                      : VoltColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${widget.count}',
                  style: TextStyle(
                    color: widget.accentCount
                        ? VoltColors.accentAmber
                        : VoltColors.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocalModeCard extends StatefulWidget {
  const _LocalModeCard({
    required this.localOnly,
    required this.onToggle,
    required this.onOpenDetails,
  });

  final bool localOnly;
  final void Function(bool enabled) onToggle;
  final VoidCallback onOpenDetails;

  @override
  State<_LocalModeCard> createState() => _LocalModeCardState();
}

class _LocalModeCardState extends State<_LocalModeCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.localOnly;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onOpenDetails,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          decoration: BoxDecoration(
            color: active
                ? VoltColors.emerald08
                : (_hovered ? VoltColors.surface : VoltColors.surfaceMuted),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active
                  ? VoltColors.emerald28
                  : (_hovered ? VoltColors.borderStrong : VoltColors.borderSubtle),
            ),
          ),
          child: Row(
            children: [
              Icon(
                active ? Icons.shield_rounded : Icons.cloud_outlined,
                size: 16,
                color:
                    active ? VoltColors.accentEmerald : VoltColors.accentCyan,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      active ? '100 % Local' : 'Local + Cloud',
                      style: TextStyle(
                        color: active
                            ? VoltColors.textPrimary
                            : VoltColors.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      active ? 'Zéro cloud actif' : 'Secours cloud actif',
                      style: const TextStyle(
                        color: VoltColors.textMuted,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              Tooltip(
                message: active
                    ? 'Désactiver le mode 100 % Local'
                    : 'Activer le mode 100 % Local',
                child: GestureDetector(
                  onTap: () => widget.onToggle(!active),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 34,
                    height: 19,
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: active
                          ? VoltColors.accentEmerald
                          : VoltColors.border,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment:
                        active ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      width: 15,
                      height: 15,
                      decoration: const BoxDecoration(
                        color: VoltColors.textPrimary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarActionRow extends StatefulWidget {
  const _SidebarActionRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badgeText,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? badgeText;
  final bool highlight;

  @override
  State<_SidebarActionRow> createState() => _SidebarActionRowState();
}

class _SidebarActionRowState extends State<_SidebarActionRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: widget.highlight
                ? VoltColors.amber10
                : (_hovered ? VoltColors.surface : Colors.transparent),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: widget.highlight
                  ? VoltColors.amber35
                  : (_hovered ? VoltColors.borderSubtle : Colors.transparent),
            ),
          ),
          child: Row(
            children: [
              Icon(
                widget.icon,
                size: 16,
                color: widget.highlight
                    ? VoltColors.accentAmber
                    : (_hovered
                        ? VoltColors.textPrimary
                        : VoltColors.textSecondary),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.highlight
                        ? VoltColors.accentAmber
                        : (_hovered
                            ? VoltColors.textPrimary
                            : VoltColors.textSecondary),
                    fontSize: 12.5,
                    fontWeight:
                        widget.highlight ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
              if (widget.badgeText != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: VoltColors.amber18,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    widget.badgeText!,
                    style: const TextStyle(
                      color: VoltColors.accentAmber,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
