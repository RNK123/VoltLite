import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../model/device_models.dart';
import '../../viewmodel/main_viewmodel.dart';
import '../home_dialogs.dart';
import '../theme/volt_theme.dart';
import '../volt_components.dart';

part 'desktop_inspector_controls.dart';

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
          final isMulti = config.type == DeviceType.powerStrip ||
              (config.type == DeviceType.wallSwitch &&
                  config.channels.length >= 2);
          final isActive = isShutter
              ? (state.shutterMoving != ShutterDirection.idle ||
                  state.shutterPosition > 0)
              : state.isAnyOn;
          final accentColor =
              isShutter ? VoltColors.accentCyan : VoltColors.accentAmber;
          final accentBg = isShutter ? VoltColors.cyan14 : VoltColors.amber14;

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
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: isActive ? accentBg : VoltColors.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isActive
                                  ? accentColor.withValues(alpha: 0.45)
                                  : VoltColors.border,
                            ),
                          ),
                          child: Icon(
                            deviceTypeIcon(config.type),
                            size: 19,
                            color: isActive
                                ? accentColor
                                : VoltColors.textSecondary,
                          ),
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
                          tooltip: 'Modifier l\'appareil',
                          onTap: onEdit,
                        ),
                        const SizedBox(width: 4),
                        _InspectorIconBtn(
                          icon: Icons.delete_outline_rounded,
                          tooltip: 'Supprimer l\'appareil',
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
            color: VoltColors.textMuted,
            fontSize: 10.5,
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
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isOn ? VoltColors.surfaceElevated : VoltColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isOn ? VoltColors.amber35 : VoltColors.border,
            ),
            boxShadow: isOn
                ? const [
                    BoxShadow(
                      color: VoltColors.amber08,
                      blurRadius: 16,
                      offset: Offset(0, 4),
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
                      isOn ? 'ALIMENTATION ACTIVE' : 'ÉTEINT',
                      style: TextStyle(
                        color: isOn
                            ? VoltColors.accentAmber
                            : VoltColors.textMuted,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hasPower
                          ? '${state.power.watts.toStringAsFixed(1)} W'
                          : (isOn ? 'Allumé' : 'Veille'),
                      style: const TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    onToggle();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: isOn
                          ? VoltColors.accentAmber
                          : VoltColors.surfaceMuted,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isOn
                            ? VoltColors.amber65
                            : VoltColors.borderStrong,
                      ),
                      boxShadow: isOn
                          ? const [
                              BoxShadow(
                                color: VoltColors.amber28,
                                blurRadius: 14,
                              ),
                            ]
                          : null,
                    ),
                    child: Icon(
                      Icons.power_settings_new_rounded,
                      size: 22,
                      color: isOn
                          ? VoltColors.background
                          : VoltColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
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
                  : VoltColors.textMuted,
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
              for (final preset in const [
                ('15m', 900),
                ('30m', 1800),
                ('1h', 3600),
                ('2h', 7200),
                ('Off', 0),
              ])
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color:
                  activeCount > 0 ? VoltColors.amber35 : VoltColors.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '$activeCount / ${config.channels.length} $unit actives',
                    style: const TextStyle(
                      color: VoltColors.textPrimary,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  if (activeCount > 0)
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: VoltColors.accentAmber,
                        shape: BoxShape.circle,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => onToggleAll(false),
                      child: const Text('Tout éteindre'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => onToggleAll(true),
                      child: const Text('Tout allumer'),
                    ),
                  ),
                ],
              ),
            ],
          ),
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

class _InspectorChannelRow extends StatefulWidget {
  const _InspectorChannelRow({
    required this.channel,
    required this.isOn,
    required this.onToggle,
    required this.onRename,
  });

  final ChannelConfig channel;
  final bool isOn;
  final VoidCallback onToggle;
  final VoidCallback onRename;

  @override
  State<_InspectorChannelRow> createState() => _InspectorChannelRowState();
}

class _InspectorChannelRowState extends State<_InspectorChannelRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.isOn;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onToggle,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: on
                ? VoltColors.surfaceElevated
                : (_hovered ? VoltColors.surfaceCardHover : VoltColors.surface),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: on
                  ? VoltColors.amber50
                  : (_hovered ? VoltColors.borderStrong : VoltColors.border),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: on ? VoltColors.accentAmber : VoltColors.textMuted,
                  shape: BoxShape.circle,
                  boxShadow: on
                      ? const [
                          BoxShadow(
                            color: VoltColors.amber50,
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: on
                            ? VoltColors.textPrimary
                            : VoltColors.textSecondary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'DP ${widget.channel.dpId} · ${on ? 'Allumé' : 'Éteint'}',
                      style: const TextStyle(
                        color: VoltColors.textMuted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedOpacity(
                opacity: _hovered ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 110),
                child: _InspectorIconBtn(
                  icon: Icons.edit_rounded,
                  tooltip: 'Renommer ${widget.channel.name}',
                  size: 15,
                  onTap: widget.onRename,
                ),
              ),
              const SizedBox(width: 6),
              AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 36,
                height: 20,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: on ? VoltColors.accentAmber : VoltColors.border,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: on ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: on ? VoltColors.background : VoltColors.textPrimary,
                    shape: BoxShape.circle,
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

