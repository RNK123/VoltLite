import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model/device_models.dart';
import '../viewmodel/main_viewmodel.dart';
import 'home_dialogs.dart';
import 'theme/volt_theme.dart';
import 'volt_components.dart';

class DeviceDetailScreen extends StatelessWidget {
  const DeviceDetailScreen({
    super.key,
    required this.viewModel,
    required this.deviceId,
    required this.onBack,
    required this.onEdit,
  });

  final MainViewModel viewModel;
  final String deviceId;
  final VoidCallback onBack;
  final VoidCallback onEdit;

  Future<void> _confirmDelete(BuildContext context, DeviceConfig config) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Supprimer l\'appareil ?',
          style: TextStyle(color: VoltColors.textPrimary),
        ),
        content: Text(
          '« ${config.name} » sera retiré de VoltLite.',
          style: const TextStyle(color: VoltColors.textSecondary),
        ),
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
      viewModel.deleteDevice(deviceId);
      onBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: VoltColors.background,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: viewModel,
          builder: (context, _) {
            final config = viewModel.findDevice(deviceId);
            if (config == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) => onBack());
              return const SizedBox.shrink();
            }

            return ValueListenableBuilder<DeviceRuntimeState>(
              valueListenable: viewModel.deviceStateNotifier(deviceId),
              builder: (context, state, _) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Retour',
                          onPressed: onBack,
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                config.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      '${config.room} • ${deviceTypeLabel(config.type)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(fontSize: 12.5),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ConnectionBadge(
                                    state: state.connectionState,
                                    latencyMs: state.latencyMs,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Actualiser',
                          onPressed: () => viewModel.refreshDevice(deviceId),
                          icon: const Icon(Icons.refresh_rounded),
                        ),
                        IconButton(
                          tooltip: 'Modifier',
                          onPressed: onEdit,
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        IconButton(
                          tooltip: 'Supprimer',
                          onPressed: () => _confirmDelete(context, config),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: VoltColors.accentCoral,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (state.errorMessage != null &&
                      state.errorMessage!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: VoltColors.coral12,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: VoltColors.coral28),
                        ),
                        child: Text(
                          state.errorMessage!,
                          style: const TextStyle(
                            color: VoltColors.accentCoral,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: switch (config.type) {
                            DeviceType.rollerShutter => _ShutterDetailSection(
                                config: config,
                                state: state,
                                onAction: (act) =>
                                    viewModel.controlShutter(deviceId, act),
                                onSetPosition: (pct) =>
                                    viewModel.setShutterPosition(deviceId, pct),
                              ),
                            DeviceType.powerStrip => _MultiChannelDetailSection(
                                config: config,
                                state: state,
                                onToggleChannel: (dp) =>
                                    viewModel.toggleChannel(deviceId, dp),
                                onToggleAll: (on) =>
                                    viewModel.toggleAllChannels(deviceId, on),
                                onRenameChannel: (ch) => showRenameChannelDialog(
                                  context: context,
                                  channel: ch,
                                  onSave: (name) => viewModel.renameChannel(
                                    deviceId,
                                    ch.dpId,
                                    name,
                                  ),
                                ),
                              ),
                            DeviceType.wallSwitch when config.channels.length >= 2 =>
                              _MultiChannelDetailSection(
                                config: config,
                                state: state,
                                onToggleChannel: (dp) =>
                                    viewModel.toggleChannel(deviceId, dp),
                                onToggleAll: (on) =>
                                    viewModel.toggleAllChannels(deviceId, on),
                                onRenameChannel: (ch) => showRenameChannelDialog(
                                  context: context,
                                  channel: ch,
                                  onSave: (name) => viewModel.renameChannel(
                                    deviceId,
                                    ch.dpId,
                                    name,
                                  ),
                                ),
                              ),
                            _ => _SmartPlugDetailSection(
                                config: config,
                                state: state,
                                onToggle: () => viewModel.toggleChannel(
                                  deviceId,
                                  config.primaryDpId,
                                ),
                                onSetCountdown: (sec) =>
                                    viewModel.setCountdown(deviceId, sec),
                              ),
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _SmartPlugDetailSection extends StatelessWidget {
  const _SmartPlugDetailSection({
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: InkWell(
            onTap: () {
              HapticFeedback.mediumImpact();
              onToggle();
            },
            customBorder: const CircleBorder(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 152,
              height: 152,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOn ? VoltColors.amber18 : VoltColors.surface,
                border: Border.all(
                  color: isOn ? VoltColors.accentAmber : VoltColors.border,
                  width: 2.5,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.power_settings_new_rounded,
                    size: 46,
                    color:
                        isOn ? VoltColors.accentAmber : VoltColors.textSecondary,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isOn ? 'ALLUMÉ' : 'ÉTEINT',
                    style: TextStyle(
                      color: isOn
                          ? VoltColors.accentAmber
                          : VoltColors.textSecondary,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: _MetricTile(
                label: 'Puissance',
                value: '${state.power.watts.toStringAsFixed(1)} W',
                color: VoltColors.accentAmber,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _MetricTile(
                label: 'Tension',
                value: '${state.power.voltage.toStringAsFixed(0)} V',
                color: VoltColors.accentCyan,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _MetricTile(
                label: 'Courant',
                value: '${state.power.currentMa} mA',
                color: VoltColors.accentEmerald,
              ),
            ),
          ],
        ),
        if (state.power.historyWatts.length >= 2) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: VoltColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: VoltColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Consommation en direct',
                  style: TextStyle(
                    color: VoltColors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                WattageSparkline(points: state.power.historyWatts),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Minuterie d\'arrêt',
                    style: TextStyle(
                      color: VoltColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    formatCountdown(countdownSec),
                    style: const TextStyle(
                      color: VoltColors.accentAmber,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in const [
                    ('15m', 900),
                    ('30m', 1800),
                    ('1h', 3600),
                    ('2h', 7200),
                    ('Off', 0),
                  ])
                    OutlinedButton(
                      onPressed: () => onSetCountdown(preset.$2),
                      child: Text(preset.$1),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _TechnicalInfoCard(config: config),
      ],
    );
  }
}

class _MultiChannelDetailSection extends StatelessWidget {
  const _MultiChannelDetailSection({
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
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: activeCount > 0 ? VoltColors.borderActive : VoltColors.border,
            ),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activeCount > 0
                        ? 'Alimentation active'
                        : 'Toutes les sorties sont éteintes',
                    style: const TextStyle(
                      color: VoltColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$activeCount / ${config.channels.length} $unit',
                    style: const TextStyle(
                      color: VoltColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => onToggleAll(false),
                    child: const Text('Tout éteindre'),
                  ),
                  FilledButton(
                    onPressed: () => onToggleAll(true),
                    child: const Text('Tout allumer'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        for (final ch in config.channels)
          Builder(
            builder: (_) {
              final on = state.channelStates[ch.dpId] ?? false;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: on ? VoltColors.surfaceElevated : VoltColors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: on ? VoltColors.amber50 : VoltColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ch.name,
                            style: const TextStyle(
                              color: VoltColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            'Canal DP ${ch.dpId} • ${on ? 'Allumé' : 'Éteint'}',
                            style: const TextStyle(
                              color: VoltColors.textSecondary,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Renommer ${ch.name}',
                      onPressed: () => onRenameChannel(ch),
                      icon: const Icon(Icons.edit_rounded, size: 19),
                    ),
                    Switch(
                      value: on,
                      activeThumbColor: VoltColors.accentAmber,
                      onChanged: (_) {
                        HapticFeedback.selectionClick();
                        onToggleChannel(ch.dpId);
                      },
                    ),
                  ],
                ),
              );
            },
          ),
        const SizedBox(height: 6),
        _TechnicalInfoCard(config: config),
      ],
    );
  }
}

class _ShutterDetailSection extends StatefulWidget {
  const _ShutterDetailSection({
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
  State<_ShutterDetailSection> createState() => _ShutterDetailSectionState();
}

class _ShutterDetailSectionState extends State<_ShutterDetailSection> {
  double? _dragPos;

  @override
  Widget build(BuildContext context) {
    final pct = _dragPos?.round() ?? widget.state.shutterPosition.clamp(0, 100);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Column(
            children: [
              ShutterWindowCanvas(openRatio: pct / 100.0),
              const SizedBox(height: 12),
              Text(
                widget.config.shutterSupportsPosition
                    ? '$pct % ouvert • ${shutterDirectionLabel(widget.state.shutterMoving)}'
                    : shutterDirectionLabel(widget.state.shutterMoving),
                style: const TextStyle(
                  color: VoltColors.accentCyan,
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: VoltColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: _DetailShutterButton(
                  icon: Icons.keyboard_arrow_up_rounded,
                  label: 'Ouvrir',
                  emphasized: true,
                  active: widget.state.shutterMoving == ShutterDirection.opening,
                  onTap: () => widget.onAction('open'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _DetailShutterButton(
                  icon: Icons.stop_rounded,
                  label: 'Stop',
                  emphasized: false,
                  active: false,
                  onTap: () => widget.onAction('stop'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _DetailShutterButton(
                  icon: Icons.keyboard_arrow_down_rounded,
                  label: 'Fermer',
                  emphasized: true,
                  active: widget.state.shutterMoving == ShutterDirection.closing,
                  onTap: () => widget.onAction('close'),
                ),
              ),
            ],
          ),
        ),
        if (widget.config.shutterSupportsPosition) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: VoltColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: VoltColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Position cible : $pct %',
                  style: const TextStyle(
                    color: VoltColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Slider(
                  value: pct.toDouble(),
                  min: 0,
                  max: 100,
                  divisions: 20,
                  activeColor: VoltColors.accentCyan,
                  onChanged: (v) => setState(() => _dragPos = v),
                  onChangeEnd: (v) {
                    setState(() => _dragPos = null);
                    widget.onSetPosition(v.round());
                  },
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final p in const [0, 25, 50, 75, 100])
                      OutlinedButton(
                        onPressed: () => widget.onSetPosition(p),
                        child: Text('$p %'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        _TechnicalInfoCard(config: widget.config),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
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
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: VoltColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: VoltColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              color: VoltColors.textSecondary,
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontSize: 17,
              fontWeight: FontWeight.bold,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _TechnicalInfoCard extends StatelessWidget {
  const _TechnicalInfoCard({required this.config});
  final DeviceConfig config;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: VoltColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: VoltColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'IP locale : ${config.ip.isEmpty ? 'Non résolue' : config.ip}  •  Protocole ${config.protocolVersion.code}',
            style: const TextStyle(
              color: VoltColors.textSecondary,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Device ID : ${config.deviceId}',
            style: const TextStyle(
              color: VoltColors.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailShutterButton extends StatelessWidget {
  const _DetailShutterButton({
    required this.icon,
    required this.label,
    required this.emphasized,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool emphasized;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = active || emphasized ? VoltColors.cyan18 : VoltColors.background;
    final fg = active || emphasized
        ? VoltColors.accentCyan
        : VoltColors.textPrimary;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 58),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active
                  ? VoltColors.accentCyan
                  : (emphasized ? VoltColors.cyan40 : VoltColors.border),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: fg),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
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
