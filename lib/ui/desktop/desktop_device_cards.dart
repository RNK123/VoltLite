import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../model/device_models.dart';
import '../theme/volt_theme.dart';
import '../volt_components.dart';

part 'desktop_rich_cards.dart';

class DesktopDeviceCardSlot extends StatelessWidget {
  const DesktopDeviceCardSlot({
    super.key,
    required this.device,
    required this.stateListenable,
    required this.selected,
    required this.onSelect,
    required this.onRefresh,
    required this.onEdit,
    required this.onDelete,
    required this.onToggleChannel,
    required this.onToggleAllChannels,
    required this.onControlShutter,
    required this.onSetShutterPosition,
    required this.onRequestRenameChannel,
  });

  final DeviceConfig device;
  final ValueListenable<DeviceRuntimeState> stateListenable;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onRefresh;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final void Function(int dpId) onToggleChannel;
  final void Function(bool turnOn) onToggleAllChannels;
  final void Function(String action) onControlShutter;
  final void Function(int percent) onSetShutterPosition;
  final void Function(ChannelConfig ch) onRequestRenameChannel;

  Future<void> _showContextMenu(BuildContext context, Offset globalPos) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final choice = await showMenu<String>(
      context: context,
      color: VoltColors.surfaceElevated,
      position: RelativeRect.fromRect(
        globalPos & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(
          value: 'inspect',
          height: 36,
          child: _ContextMenuItemRow(
            icon: Icons.tune_rounded,
            label: 'Inspecter',
          ),
        ),
        PopupMenuItem(
          value: 'refresh',
          height: 36,
          child: _ContextMenuItemRow(
            icon: Icons.refresh_rounded,
            label: 'Actualiser l\'état',
          ),
        ),
        PopupMenuItem(
          value: 'edit',
          height: 36,
          child: _ContextMenuItemRow(
            icon: Icons.edit_outlined,
            label: 'Modifier',
          ),
        ),
        PopupMenuDivider(height: 8),
        PopupMenuItem(
          value: 'delete',
          height: 36,
          child: _ContextMenuItemRow(
            icon: Icons.delete_outline_rounded,
            label: 'Supprimer',
            color: VoltColors.accentCoral,
          ),
        ),
      ],
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'inspect':
        onSelect();
      case 'refresh':
        onRefresh();
      case 'edit':
        onEdit();
      case 'delete':
        onDelete();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DeviceRuntimeState>(
      valueListenable: stateListenable,
      builder: (context, state, _) {
        if (device.type == DeviceType.powerStrip ||
            (device.type == DeviceType.wallSwitch &&
                device.channels.length >= 2)) {
          return _DesktopMultiChannelCard(
            config: device,
            state: state,
            selected: selected,
            onSelect: onSelect,
            onContextMenu: (pos) => _showContextMenu(context, pos),
            onToggleChannel: onToggleChannel,
            onToggleAll: onToggleAllChannels,
            onRenameChannel: onRequestRenameChannel,
          );
        }

        if (device.type == DeviceType.rollerShutter) {
          return _DesktopShutterCard(
            config: device,
            state: state,
            selected: selected,
            onSelect: onSelect,
            onContextMenu: (pos) => _showContextMenu(context, pos),
            onAction: onControlShutter,
            onSetPosition: onSetShutterPosition,
          );
        }

        return _DesktopCompactCard(
          config: device,
          state: state,
          selected: selected,
          onSelect: onSelect,
          onContextMenu: (pos) => _showContextMenu(context, pos),
          onQuickToggle: () => onToggleChannel(device.primaryDpId),
        );
      },
    );
  }
}

class _ContextMenuItemRow extends StatelessWidget {
  const _ContextMenuItemRow({
    required this.icon,
    required this.label,
    this.color,
  });

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final textColor = color ?? VoltColors.textPrimary;
    final iconColor = color ?? VoltColors.textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: iconColor),
        const SizedBox(width: 9),
        Text(
          label,
          style: TextStyle(
            color: textColor,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _DesktopCardFrame extends StatefulWidget {
  const _DesktopCardFrame({
    required this.isActive,
    required this.selected,
    required this.onTap,
    required this.onContextMenu,
    required this.builder,
    this.accentBorder = VoltColors.borderActive,
    this.accentGlow = VoltColors.amber08,
    this.selectedBorder = VoltColors.accentAmber,
  });

  final bool isActive;
  final bool selected;
  final VoidCallback onTap;
  final void Function(Offset globalPosition) onContextMenu;
  final Widget Function(bool hovered) builder;
  final Color accentBorder;
  final Color accentGlow;
  final Color selectedBorder;

  @override
  State<_DesktopCardFrame> createState() => _DesktopCardFrameState();
}

class _DesktopCardFrameState extends State<_DesktopCardFrame> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final borderColor = widget.selected
        ? widget.selectedBorder
        : (widget.isActive
            ? widget.accentBorder
            : (_hovered ? VoltColors.borderStrong : VoltColors.border));
    final bgColor = widget.isActive
        ? (_hovered ? VoltColors.surfaceCardHover : VoltColors.surfaceElevated)
        : (_hovered ? VoltColors.surfaceElevated : VoltColors.surface);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onSecondaryTapDown: (details) =>
            widget.onContextMenu(details.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: borderColor,
              width: widget.selected ? 1.5 : 1.0,
            ),
            boxShadow: widget.isActive || widget.selected
                ? [
                    BoxShadow(
                      color: widget.accentGlow,
                      blurRadius: widget.selected ? 20 : 12,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              hoverColor: Colors.transparent,
              splashColor: VoltColors.surfaceCardHover.withValues(alpha: 0.45),
              highlightColor:
                  VoltColors.surfaceCardHover.withValues(alpha: 0.25),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: widget.builder(_hovered),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopCompactCard extends StatelessWidget {
  const _DesktopCompactCard({
    required this.config,
    required this.state,
    required this.selected,
    required this.onSelect,
    required this.onContextMenu,
    required this.onQuickToggle,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final bool selected;
  final VoidCallback onSelect;
  final void Function(Offset) onContextMenu;
  final VoidCallback onQuickToggle;

  @override
  Widget build(BuildContext context) {
    final isOn = state.isAnyOn;
    final hasPower = state.power.watts > 0.05;
    final statusText = hasPower
        ? '${state.power.watts.toStringAsFixed(1)} W'
        : (isOn ? 'Allumé' : 'Éteint');

    return _DesktopCardFrame(
      isActive: isOn,
      selected: selected,
      onTap: onSelect,
      onContextMenu: onContextMenu,
      builder: (hovered) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color:
                          isOn ? VoltColors.amber16 : VoltColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: isOn
                            ? VoltColors.amber35
                            : VoltColors.borderSubtle,
                      ),
                    ),
                    child: Icon(
                      deviceTypeIcon(config.type),
                      size: 20,
                      color: isOn
                          ? VoltColors.accentAmber
                          : VoltColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ConnectionBadge(
                          state: state.connectionState,
                          latencyMs: state.latencyMs,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _CirclePowerButton(
                    isOn: isOn,
                    tooltip: isOn ? 'Éteindre' : 'Allumer',
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      onQuickToggle();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                config.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: VoltColors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                config.room,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: VoltColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: isOn
                        ? VoltColors.accentAmber
                        : VoltColors.textSecondary,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isOn
                          ? VoltColors.accentAmber
                          : VoltColors.textSecondary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: hovered || selected ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 120),
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      size: 17,
                      color: VoltColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CirclePowerButton extends StatefulWidget {
  const _CirclePowerButton({
    required this.isOn,
    required this.tooltip,
    required this.onTap,
  });

  final bool isOn;
  final String tooltip;
  final VoidCallback onTap;

  @override
  State<_CirclePowerButton> createState() => _CirclePowerButtonState();
}

class _CirclePowerButtonState extends State<_CirclePowerButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.isOn;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: on
                ? VoltColors.accentAmber
                : (_hovered
                    ? VoltColors.surfaceCardHover
                    : VoltColors.surfaceElevated),
            shape: BoxShape.circle,
            border: Border.all(
              color: on
                  ? VoltColors.amber65
                  : (_hovered ? VoltColors.textSecondary : VoltColors.borderStrong),
              width: 1.2,
            ),
            boxShadow: on
                ? const [
                    BoxShadow(
                      color: VoltColors.amber35,
                      blurRadius: 12,
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              customBorder: const CircleBorder(),
              child: Icon(
                Icons.power_settings_new_rounded,
                size: 24,
                color: on ? VoltColors.background : VoltColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
