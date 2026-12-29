import 'dart:async';

import 'package:flutter/material.dart';

import '../../model/device_models.dart';
import '../../viewmodel/main_viewmodel.dart';
import '../home_dialogs.dart';
import '../theme/volt_theme.dart';
import '../volt_components.dart';

part 'desktop_inspector_controls.dart';
part 'desktop_inspector_purifier.dart';

class DesktopInspectorPanel extends StatelessWidget {
  const DesktopInspectorPanel({
    super.key,
    required this.viewModel,
    required this.deviceId,
    required this.onClose,
    required this.onEdit,
    required this.onDelete,
  });

  final MainViewModel viewModel;
  final String deviceId;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  static const double width = 356;

  @override
  Widget build(BuildContext context) {
    final config = viewModel.findDevice(deviceId);
    if (config == null) return const SizedBox.shrink();

    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: VoltColors.sidebar,
        border: Border(
          left: BorderSide(color: VoltColors.borderSubtle),
        ),
      ),
      child: ValueListenableBuilder<DeviceRuntimeState>(
        valueListenable: viewModel.deviceStateNotifier(deviceId),
        builder: (context, state, _) {
          final isShutter = config.type == DeviceType.rollerShutter;
          final isPurifier = config.type == DeviceType.airPurifier;
          final isMulti = config.type == DeviceType.powerStrip ||
              (config.type == DeviceType.wallSwitch &&
                  config.channels.length >= 2);
          final isCyanAccent = isShutter || isPurifier;
          final isActive = isShutter
              ? (state.shutterMoving != ShutterDirection.idle ||
                  state.shutterPosition > 0)
              : state.isAnyOn;
          final accentColor =
              isCyanAccent ? VoltColors.accentCyan : VoltColors.accentAmber;
          final accentBg =
              isCyanAccent ? VoltColors.cyan14 : VoltColors.amber14;
          final accentBorder =
              isCyanAccent ? VoltColors.cyan40 : VoltColors.amber35;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        VoltDeviceIconBadge(
                          icon: deviceTypeIcon(config.type),
                          isActive: isActive,
                          size: 36,
                          iconSize: 19,
                          borderRadius: 10,
                          activeColor: accentColor,
                          activeBg: accentBg,
                          activeBorder: accentBorder,
                          inactiveBg: VoltColors.surface,
                          inactiveBorder: VoltColors.border,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                config.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: VoltColors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${config.room} · ${deviceTypeLabel(config.type)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: VoltColors.textSecondary,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _InspectorIconBtn(
                          icon: Icons.close_rounded,
                          tooltip: 'Fermer l\'inspecteur (Échap)',
                          onTap: onClose,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        ConnectionBadge(
                          state: state.connectionState,
                          latencyMs: state.latencyMs,
                          cloudLabel: config.isVeSync ? 'VeSync' : 'Cloud',
                        ),
                        const Spacer(),
                        _InspectorIconBtn(
                          icon: Icons.refresh_rounded,
                          tooltip: 'Actualiser l\'état',
                          onTap: () => viewModel.refreshDevice(deviceId),
                        ),
                        const SizedBox(width: 4),
                        _InspectorIconBtn(
                          icon: Icons.edit_outlined,
                          tooltip: 'Modifier l\'appareil (Ctrl+E)',
                          onTap: onEdit,
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6),
                          child: SizedBox(
                            width: 1,
                            height: 16,
                            child: ColoredBox(color: VoltColors.border),
                          ),
                        ),
                        _InspectorIconBtn(
                          icon: Icons.delete_outline_rounded,
                          tooltip: 'Supprimer l\'appareil (Suppr)',
                          color: VoltColors.accentCoral,
                          onTap: onDelete,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: VoltColors.borderSubtle),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                  children: [
                    if (state.errorMessage != null &&
                        state.errorMessage!.isNotEmpty) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: VoltColors.coral12,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: VoltColors.coral28),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              size: 16,
                              color: VoltColors.accentCoral,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                state.errorMessage!,
                                style: const TextStyle(
                                  color: VoltColors.accentCoral,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (isShutter)
                      _InspectorShutterBody(
                        config: config,
                        state: state,
                        onAction: (act) =>
                            viewModel.controlShutter(deviceId, act),
                        onSetPosition: (pct) =>
                            viewModel.setShutterPosition(deviceId, pct),
                      )
                    else if (isPurifier)
                      _InspectorPurifierBody(
                        config: config,
                        state: state,
                        onPower: (on) =>
                            viewModel.setPurifierPower(deviceId, on),
                        onMode: (mode) =>
                            viewModel.setPurifierMode(deviceId, mode),
                        onFanLevel: (lvl) =>
                            viewModel.setPurifierFanLevel(deviceId, lvl),
                        onDisplay: (on) =>
                            viewModel.setPurifierDisplay(deviceId, on),
                        onChildLock: (locked) =>
                            viewModel.setPurifierChildLock(deviceId, locked),
                        onAutoPreference: (type, roomSize) =>
                            viewModel.setPurifierAutoPreference(
                          deviceId,
                          type,
                          roomSize,
                        ),
                        onTimer: (sec) =>
                            viewModel.setPurifierTimer(deviceId, sec),
                        onClearTimer: () =>
                            viewModel.clearPurifierTimer(deviceId),
                        onResetFilter: () =>
                            viewModel.resetPurifierFilter(deviceId),
                      )
                    else if (isMulti)
                      _InspectorMultiChannelBody(
                        config: config,
                        state: state,
                        onToggleChannel: (dp) =>
                            viewModel.toggleChannel(deviceId, dp),
                        onToggleAll: (on) =>
                            viewModel.toggleAllChannels(deviceId, on),
                        onRenameChannel: (ch) => showRenameChannelDialog(
                          context: context,
                          channel: ch,
                          onSave: (name) =>
                              viewModel.renameChannel(deviceId, ch.dpId, name),
                        ),
                      )
                    else
                      _InspectorSmartPlugBody(
                        config: config,
                        state: state,
                        onToggle: () => viewModel.toggleChannel(
                          deviceId,
                          config.primaryDpId,
                        ),
                        onSetCountdown: (sec) =>
                            viewModel.setCountdown(deviceId, sec),
                      ),
                    const SizedBox(height: 16),
                    _InspectorTechCard(
                      config: config,
                      onCopy: (label, value) =>
                          viewModel.platform.copyToClipboard(label, value),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _InspectorSectionTitle extends StatelessWidget {
  const _InspectorSectionTitle(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          text,
          style: const TextStyle(
            color: VoltColors.textSecondary,
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.9,
          ),
        ),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}

const List<(String, int)> _kCountdownPresets = [
  ('15m', 900),
  ('30m', 1800),
  ('1h', 3600),
  ('2h', 7200),
  ('Off', 0),
];

class _InspectorPowerCard extends StatelessWidget {
  const _InspectorPowerCard({
    required this.isOn,
    required this.eyebrow,
    required this.headline,
    required this.tooltip,
    required this.onToggle,
    this.headlineSize = 22,
    this.accentColor = VoltColors.accentAmber,
    this.accentBorder = VoltColors.amber35,
    this.accentGlow = VoltColors.amber08,
    this.powerBorder = VoltColors.amber65,
    this.powerShadow = VoltColors.amber35,
  });

  final bool isOn;
  final String eyebrow;
  final String headline;
  final String tooltip;
  final VoidCallback onToggle;
  final double headlineSize;
  final Color accentColor;
  final Color accentBorder;
  final Color accentGlow;
  final Color powerBorder;
  final Color powerShadow;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isOn ? VoltColors.surfaceElevated : VoltColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOn ? accentBorder : VoltColors.border,
        ),
        boxShadow: isOn
            ? [
                BoxShadow(
                  color: accentGlow,
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  eyebrow,
                  style: TextStyle(
                    color: isOn ? accentColor : VoltColors.textSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  headline,
                  style: TextStyle(
                    color: VoltColors.textPrimary,
                    fontSize: headlineSize,
                    fontWeight: FontWeight.w700,
                    letterSpacing: headlineSize >= 20 ? -0.5 : -0.2,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          VoltPowerButton(
            size: 46,
            iconSize: 22,
            isOn: isOn,
            tooltip: tooltip,
            activeColor: accentColor,
            activeBorder: powerBorder,
            activeShadowColor: powerShadow,
            onTap: onToggle,
          ),
        ],
      ),
    );
  }
}

class _InspectorSmartPlugBody extends StatelessWidget {
  const _InspectorSmartPlugBody({
    required this.config,
    required this.state,
    required this.onToggle,
    required this.onSetCountdown,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final VoidCallback onToggle;
  final void Function(int seconds) onSetCountdown;

  @override
  Widget build(BuildContext context) {
    final isOn = state.isAnyOn;
    final countdownSec = state.countdownSeconds[1] ?? 0;
    final hasHistory = state.power.historyWatts.length >= 2;
    final hasPower = state.power.watts > 0.05;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InspectorPowerCard(
          isOn: isOn,
          eyebrow: isOn ? 'ALIMENTATION ACTIVE' : 'ÉTEINT',
          headline: hasPower
              ? '${state.power.watts.toStringAsFixed(1)} W'
              : (isOn ? 'Allumé' : 'Veille'),
          tooltip: isOn ? 'Éteindre' : 'Allumer',
          onToggle: onToggle,
        ),
        const SizedBox(height: 16),
        const _InspectorSectionTitle('TÉLÉMÉTRIE'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _CompactMetricCard(
                label: 'Puissance',
                value: '${state.power.watts.toStringAsFixed(1)} W',
                color: VoltColors.accentAmber,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CompactMetricCard(
                label: 'Tension',
                value: '${state.power.voltage.toStringAsFixed(0)} V',
                color: VoltColors.accentCyan,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CompactMetricCard(
                label: 'Courant',
                value: '${state.power.currentMa} mA',
                color: VoltColors.accentEmerald,
              ),
            ),
          ],
        ),
        if (hasHistory) ...[
          const SizedBox(height: 16),
          const _InspectorSectionTitle('CONSOMMATION EN DIRECT'),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            decoration: BoxDecoration(
              color: VoltColors.surfaceMuted,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: VoltColors.border),
            ),
            child: WattageSparkline(
              points: state.power.historyWatts,
              height: 68,
            ),
          ),
        ],
        const SizedBox(height: 16),
        _InspectorSectionTitle(
          'MINUTERIE D\'ARRÊT',
          trailing: Text(
            formatCountdown(countdownSec),
            style: TextStyle(
              color: countdownSec > 0
                  ? VoltColors.accentAmber
                  : VoltColors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: VoltColors.surfaceMuted,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: VoltColors.border),
          ),
          child: Row(
            children: [
              for (final preset in _kCountdownPresets)
                Expanded(
                  child: _PresetPillButton(
                    label: preset.$1,
                    active: preset.$2 == 0
                        ? countdownSec == 0
                        : (countdownSec > 0 &&
                            (countdownSec - preset.$2).abs() <= 60),
                    onTap: () => onSetCountdown(preset.$2),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InspectorMultiChannelBody extends StatelessWidget {
  const _InspectorMultiChannelBody({
    required this.config,
    required this.state,
    required this.onToggleChannel,
    required this.onToggleAll,
    required this.onRenameChannel,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final void Function(int dpId) onToggleChannel;
  final void Function(bool turnOn) onToggleAll;
  final void Function(ChannelConfig ch) onRenameChannel;

  @override
  Widget build(BuildContext context) {
    final activeCount = config.channels
        .where((c) => state.channelStates[c.dpId] ?? false)
        .length;
    final unit = config.type == DeviceType.powerStrip ? 'prises' : 'canaux';
    final isAnyOn = activeCount > 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InspectorPowerCard(
          isOn: isAnyOn,
          eyebrow: isAnyOn ? 'ALIMENTATION ACTIVE' : 'TOUT ÉTEINT',
          headline: '$activeCount / ${config.channels.length} $unit actives',
          headlineSize: 16,
          tooltip: isAnyOn ? 'Tout éteindre' : 'Tout allumer',
          onToggle: () => onToggleAll(!isAnyOn),
        ),
        const SizedBox(height: 16),
        _InspectorSectionTitle(
          config.type == DeviceType.powerStrip ? 'PRISES' : 'CANAUX',
        ),
        const SizedBox(height: 8),
        for (final ch in config.channels) ...[
          _InspectorChannelRow(
            channel: ch,
            isOn: state.channelStates[ch.dpId] ?? false,
            onToggle: () => onToggleChannel(ch.dpId),
            onRename: () => onRenameChannel(ch),
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

