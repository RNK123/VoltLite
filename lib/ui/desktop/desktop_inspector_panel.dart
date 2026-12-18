import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../model/device_models.dart';
import '../../viewmodel/main_viewmodel.dart';
import '../home_dialogs.dart';
import '../theme/volt_theme.dart';
import '../volt_components.dart';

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

class _InspectorShutterBody extends StatefulWidget {
  const _InspectorShutterBody({
    required this.config,
    required this.state,
    required this.onAction,
    required this.onSetPosition,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final void Function(String action) onAction;
  final void Function(int percent) onSetPosition;

  @override
  State<_InspectorShutterBody> createState() => _InspectorShutterBodyState();
}

class _InspectorShutterBodyState extends State<_InspectorShutterBody> {
  double? _dragPos;

  @override
  Widget build(BuildContext context) {
    final pct =
        _dragPos?.round() ?? widget.state.shutterPosition.clamp(0, 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            children: [
              ShutterWindowCanvas(
                openRatio: pct / 100.0,
                width: 142,
                height: 148,
              ),
              const SizedBox(height: 12),
              Text(
                widget.config.shutterSupportsPosition
                    ? '$pct % ouvert'
                    : shutterDirectionLabel(widget.state.shutterMoving),
                style: const TextStyle(
                  color: VoltColors.accentCyan,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (widget.config.shutterSupportsPosition) ...[
                const SizedBox(height: 2),
                Text(
                  shutterDirectionLabel(widget.state.shutterMoving),
                  style: const TextStyle(
                    color: VoltColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: VoltColors.surfaceMuted,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: VoltColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: _ShutterSegmentBtn(
                  icon: Icons.keyboard_arrow_up_rounded,
                  label: 'Ouvrir',
                  active:
                      widget.state.shutterMoving == ShutterDirection.opening,
                  onTap: () => widget.onAction('open'),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _ShutterSegmentBtn(
                  icon: Icons.stop_rounded,
                  label: 'Stop',
                  active: false,
                  onTap: () => widget.onAction('stop'),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _ShutterSegmentBtn(
                  icon: Icons.keyboard_arrow_down_rounded,
                  label: 'Fermer',
                  active:
                      widget.state.shutterMoving == ShutterDirection.closing,
                  onTap: () => widget.onAction('close'),
                ),
              ),
            ],
          ),
        ),
        if (widget.config.shutterSupportsPosition) ...[
          const SizedBox(height: 16),
          _InspectorSectionTitle(
            'POSITION CIBLE',
            trailing: Text(
              '$pct %',
              style: const TextStyle(
                color: VoltColors.accentCyan,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
            decoration: BoxDecoration(
              color: VoltColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: VoltColors.border),
            ),
            child: Column(
              children: [
                Slider(
                  value: pct.toDouble(),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  onChanged: (v) => setState(() => _dragPos = v),
                  onChangeEnd: (v) {
                    setState(() => _dragPos = null);
                    widget.onSetPosition(v.round());
                  },
                ),
                Row(
                  children: [
                    for (final p in const [0, 25, 50, 75, 100])
                      Expanded(
                        child: _PresetPillButton(
                          label: '$p%',
                          active: pct == p,
                          accentColor: VoltColors.accentCyan,
                          accentBg: VoltColors.cyan18,
                          onTap: () => widget.onSetPosition(p),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ShutterSegmentBtn extends StatefulWidget {
  const _ShutterSegmentBtn({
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
  State<_ShutterSegmentBtn> createState() => _ShutterSegmentBtnState();
}

class _ShutterSegmentBtnState extends State<_ShutterSegmentBtn> {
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
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: widget.active
                ? VoltColors.cyan18
                : (_hovered ? VoltColors.surfaceElevated : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: widget.active ? VoltColors.cyan40 : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                widget.icon,
                size: 16,
                color: widget.active
                    ? VoltColors.accentCyan
                    : VoltColors.textPrimary,
              ),
              const SizedBox(width: 4),
              Text(
                widget.label,
                style: TextStyle(
                  color: widget.active
                      ? VoltColors.accentCyan
                      : VoltColors.textPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactMetricCard extends StatelessWidget {
  const _CompactMetricCard({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: VoltColors.surface,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: VoltColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: VoltColors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: VoltColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PresetPillButton extends StatefulWidget {
  const _PresetPillButton({
    required this.label,
    required this.active,
    required this.onTap,
    this.accentColor = VoltColors.accentAmber,
    this.accentBg = VoltColors.amber18,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final Color accentColor;
  final Color accentBg;

  @override
  State<_PresetPillButton> createState() => _PresetPillButtonState();
}

class _PresetPillButtonState extends State<_PresetPillButton> {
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
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(vertical: 6),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: widget.active
                ? widget.accentBg
                : (_hovered ? VoltColors.surfaceElevated : Colors.transparent),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Text(
            widget.label,
            style: TextStyle(
              color: widget.active
                  ? widget.accentColor
                  : (_hovered
                      ? VoltColors.textPrimary
                      : VoltColors.textSecondary),
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _InspectorTechCard extends StatefulWidget {
  const _InspectorTechCard({
    required this.config,
    required this.onCopy,
  });

  final DeviceConfig config;
  final Future<void> Function(String label, String text) onCopy;

  @override
  State<_InspectorTechCard> createState() => _InspectorTechCardState();
}

class _InspectorTechCardState extends State<_InspectorTechCard> {
  String? _copiedKey;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy(String key, String value) async {
    if (value.isEmpty) return;
    await widget.onCopy(key, value);
    if (!mounted) return;
    setState(() => _copiedKey = key);
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copiedKey = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ip = widget.config.ip;
    final devId = widget.config.deviceId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _InspectorSectionTitle('DIAGNOSTIC RÉSEAU'),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: VoltColors.surfaceMuted,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: VoltColors.borderSubtle),
          ),
          child: Column(
            children: [
              _TechRow(
                label: 'IP locale',
                value: ip.isEmpty ? 'Non résolue' : ip,
                copied: _copiedKey == 'ip',
                onCopy: ip.isEmpty ? null : () => _copy('ip', ip),
              ),
              const Divider(height: 14, color: VoltColors.borderSubtle),
              _TechRow(
                label: 'Protocole',
                value: 'Tuya v${widget.config.protocolVersion.code}',
              ),
              const Divider(height: 14, color: VoltColors.borderSubtle),
              _TechRow(
                label: 'Device ID',
                value: devId.isEmpty ? '—' : devId,
                copied: _copiedKey == 'id',
                onCopy: devId.isEmpty ? null : () => _copy('id', devId),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TechRow extends StatelessWidget {
  const _TechRow({
    required this.label,
    required this.value,
    this.copied = false,
    this.onCopy,
  });

  final String label;
  final String value;
  final bool copied;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: const TextStyle(
            color: VoltColors.textMuted,
            fontSize: 11.5,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: VoltColors.textSecondary,
              fontSize: 11.5,
              fontFamily: 'DejaVu Sans Mono',
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (onCopy != null) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: copied ? 'Copié !' : 'Copier',
            child: InkWell(
              onTap: onCopy,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Icon(
                  copied ? Icons.check_rounded : Icons.copy_rounded,
                  size: 13,
                  color: copied
                      ? VoltColors.accentEmerald
                      : VoltColors.textMuted,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _InspectorIconBtn extends StatefulWidget {
  const _InspectorIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
    this.size = 17,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color? color;
  final double size;

  @override
  State<_InspectorIconBtn> createState() => _InspectorIconBtnState();
}

class _InspectorIconBtnState extends State<_InspectorIconBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final baseColor = widget.color ?? VoltColors.textSecondary;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: _hovered
                  ? (widget.color != null
                      ? VoltColors.coral14
                      : VoltColors.surfaceElevated)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _hovered ? VoltColors.border : Colors.transparent,
              ),
            ),
            child: Icon(
              widget.icon,
              size: widget.size,
              color: _hovered
                  ? (widget.color ?? VoltColors.textPrimary)
                  : baseColor,
            ),
          ),
        ),
      ),
    );
  }
}
