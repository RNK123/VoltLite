import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/device_models.dart';
import 'theme/volt_theme.dart';
import 'volt_components.dart';

bool isWideBentoDevice(DeviceConfig device) =>
    device.type == DeviceType.powerStrip ||
    device.type == DeviceType.rollerShutter ||
    (device.type == DeviceType.wallSwitch && device.channels.length >= 2);

class DeviceBentoSlot extends StatelessWidget {
  const DeviceBentoSlot({
    super.key,
    required this.device,
    required this.stateListenable,
    required this.onOpenDevice,
    required this.onToggleChannel,
    required this.onToggleAllChannels,
    required this.onControlShutter,
    required this.onRequestRenameChannel,
  });

  final DeviceConfig device;
  final ValueListenable<DeviceRuntimeState> stateListenable;
  final void Function(String deviceId) onOpenDevice;
  final void Function(String deviceId, int dpId) onToggleChannel;
  final void Function(String deviceId, bool turnOn) onToggleAllChannels;
  final void Function(String deviceId, String action) onControlShutter;
  final void Function(String deviceId, ChannelConfig ch) onRequestRenameChannel;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<DeviceRuntimeState>(
      valueListenable: stateListenable,
      builder: (context, state, _) {
        if (device.type == DeviceType.powerStrip ||
            (device.type == DeviceType.wallSwitch &&
                device.channels.length >= 2)) {
          return _PowerStripBentoCard(
            config: device,
            state: state,
            onOpen: () => onOpenDevice(device.id),
            onToggleChannel: (dpId) {
              HapticFeedback.selectionClick();
              onToggleChannel(device.id, dpId);
            },
            onToggleAll: (turnOn) {
              HapticFeedback.mediumImpact();
              onToggleAllChannels(device.id, turnOn);
            },
            onRenameChannel: (ch) {
              HapticFeedback.mediumImpact();
              onRequestRenameChannel(device.id, ch);
            },
          );
        }

        if (device.type == DeviceType.rollerShutter) {
          return _RollerShutterBentoCard(
            config: device,
            state: state,
            onOpen: () => onOpenDevice(device.id),
            onAction: (action) => onControlShutter(device.id, action),
          );
        }

        return _CompactDeviceBentoCard(
          config: device,
          state: state,
          onOpen: () => onOpenDevice(device.id),
          onQuickToggle: () {
            HapticFeedback.mediumImpact();
            onToggleChannel(device.id, device.primaryDpId);
          },
        );
      },
    );
  }
}

class _BentoCardShell extends StatelessWidget {
  const _BentoCardShell({
    required this.isActive,
    required this.onTap,
    required this.child,
    this.activeBorderColor = VoltColors.borderActive,
  });

  final bool isActive;
  final VoidCallback onTap;
  final Widget child;
  final Color activeBorderColor;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      decoration: BoxDecoration(
        color: isActive ? VoltColors.surfaceElevated : VoltColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive ? activeBorderColor : VoltColors.border,
          width: 1,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          hoverColor: VoltColors.surfaceCardHover.withValues(alpha: 0.35),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _CompactDeviceBentoCard extends StatelessWidget {
  const _CompactDeviceBentoCard({
    required this.config,
    required this.state,
    required this.onOpen,
    required this.onQuickToggle,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final VoidCallback onOpen;
  final VoidCallback onQuickToggle;

  @override
  Widget build(BuildContext context) {
    final isOn = state.isAnyOn;
    final hasPower = state.power.watts > 0.05;
    final statusText = hasPower
        ? '${state.power.watts.toStringAsFixed(1)} W'
        : (isOn ? 'Allumé' : 'Éteint');

    return _BentoCardShell(
      isActive: isOn,
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isOn ? VoltColors.amber18 : VoltColors.bg70,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  deviceTypeIcon(config.type),
                  size: 21,
                  color: isOn ? VoltColors.accentAmber : VoltColors.textSecondary,
                ),
              ),
              InkWell(
                onTap: onQuickToggle,
                customBorder: const CircleBorder(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: isOn ? VoltColors.accentAmber : VoltColors.background,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: isOn ? VoltColors.amber65 : VoltColors.border,
                    ),
                  ),
                  child: Icon(
                    Icons.power_settings_new_rounded,
                    size: 20,
                    color: isOn ? VoltColors.background : VoltColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            config.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 2),
          Text(
            config.room,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isOn
                        ? VoltColors.accentAmber
                        : VoltColors.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ConnectionBadge(
                state: state.connectionState,
                latencyMs: state.latencyMs,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PowerStripBentoCard extends StatelessWidget {
  const _PowerStripBentoCard({
    required this.config,
    required this.state,
    required this.onOpen,
    required this.onToggleChannel,
    required this.onToggleAll,
    required this.onRenameChannel,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final VoidCallback onOpen;
  final void Function(int dpId) onToggleChannel;
  final void Function(bool turnOn) onToggleAll;
  final void Function(ChannelConfig ch) onRenameChannel;

  @override
  Widget build(BuildContext context) {
    final isAnyOn = state.isAnyOn;
    final activeCount = config.channels
        .where((ch) => state.channelStates[ch.dpId] ?? false)
        .length;
    final unit = config.type == DeviceType.powerStrip
        ? 'prises actives'
        : 'canaux actifs';

    return _BentoCardShell(
      isActive: isAnyOn,
      activeBorderColor: VoltColors.borderActive,
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isAnyOn ? VoltColors.amber18 : VoltColors.bg70,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  deviceTypeIcon(config.type),
                  size: 21,
                  color:
                      isAnyOn ? VoltColors.accentAmber : VoltColors.textSecondary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      config.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      '${config.room} • $activeCount/${config.channels.length} $unit',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConnectionBadge(
                state: state.connectionState,
                latencyMs: state.latencyMs,
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: isAnyOn ? 'Tout éteindre' : 'Tout allumer',
                child: Semantics(
                  button: true,
                  label: isAnyOn ? 'Tout éteindre' : 'Tout allumer',
                  child: InkWell(
                    onTap: () => onToggleAll(!isAnyOn),
                    customBorder: const CircleBorder(),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color:
                            isAnyOn ? VoltColors.accentAmber : VoltColors.background,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isAnyOn ? VoltColors.amber65 : VoltColors.border,
                        ),
                      ),
                      child: Icon(
                        Icons.power_settings_new_rounded,
                        size: 20,
                        color: isAnyOn
                            ? VoltColors.background
                            : VoltColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final ch in config.channels)
                _OutletChip(
                  channel: ch,
                  isOn: state.channelStates[ch.dpId] ?? false,
                  onTap: () => onToggleChannel(ch.dpId),
                  onRename: () => onRenameChannel(ch),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OutletChip extends StatelessWidget {
  const _OutletChip({
    required this.channel,
    required this.isOn,
    required this.onTap,
    required this.onRename,
  });

  final ChannelConfig channel;
  final bool isOn;
  final VoidCallback onTap;
  final VoidCallback onRename;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: isOn ? VoltColors.amber16 : VoltColors.background,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        onLongPress: onRename,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isOn ? VoltColors.amber50 : VoltColors.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color:
                      isOn ? VoltColors.accentAmber : VoltColors.textSecondary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                channel.name,
                style: TextStyle(
                  color:
                      isOn ? VoltColors.textPrimary : VoltColors.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: onRename,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: const Icon(
                    Icons.edit_rounded,
                    size: 13,
                    color: VoltColors.textSecondary,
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

class _RollerShutterBentoCard extends StatelessWidget {
  const _RollerShutterBentoCard({
    required this.config,
    required this.state,
    required this.onOpen,
    required this.onAction,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final VoidCallback onOpen;
  final void Function(String action) onAction;

  @override
  Widget build(BuildContext context) {
    final moving = state.shutterMoving != ShutterDirection.idle;
    final pct = state.shutterPosition.clamp(0, 100);

    return _BentoCardShell(
      isActive: moving || pct > 0,
      activeBorderColor: VoltColors.cyan40,
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: VoltColors.cyan14,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.blinds_rounded,
                  size: 21,
                  color: VoltColors.accentCyan,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      config.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      config.shutterSupportsPosition
                          ? '${config.room} • Ouvert à $pct % • ${shutterDirectionLabel(state.shutterMoving)}'
                          : '${config.room} • ${shutterDirectionLabel(state.shutterMoving)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConnectionBadge(
                state: state.connectionState,
                latencyMs: state.latencyMs,
              ),
            ],
          ),
          if (config.shutterSupportsPosition) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: pct / 100.0,
                minHeight: 6,
                backgroundColor: VoltColors.background,
                valueColor:
                    const AlwaysStoppedAnimation<Color>(VoltColors.accentCyan),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _ShutterActionButton(
                  icon: Icons.keyboard_arrow_up_rounded,
                  label: 'Ouvrir',
                  active: state.shutterMoving == ShutterDirection.opening,
                  onTap: () => onAction('open'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ShutterActionButton(
                  icon: Icons.stop_rounded,
                  label: 'Stop',
                  active: false,
                  onTap: () => onAction('stop'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ShutterActionButton(
                  icon: Icons.keyboard_arrow_down_rounded,
                  label: 'Fermer',
                  active: state.shutterMoving == ShutterDirection.closing,
                  onTap: () => onAction('close'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShutterActionButton extends StatelessWidget {
  const _ShutterActionButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: active ? VoltColors.cyan18 : VoltColors.background,
        foregroundColor:
            active ? VoltColors.accentCyan : VoltColors.textPrimary,
        side: BorderSide(
          color: active ? VoltColors.accentCyan : VoltColors.border,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 12.5)),
    );
  }
}
