part of 'device_detail_screen.dart';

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
              voltHapticImpact();
              onToggle();
            },
            customBorder: const CircleBorder(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: 152,
              height: 152,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOn ? VoltColors.amber18 : VoltColors.surface,
                border: Border.all(
                  color: isOn ? VoltColors.accentAmber : VoltColors.border,
                  width: 2.5,
                ),
                boxShadow: isOn
                    ? const [
                        BoxShadow(
                          color: VoltColors.amber28,
                          blurRadius: 24,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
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
              color:
                  activeCount > 0 ? VoltColors.borderActive : VoltColors.border,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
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
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              VoltPowerButton(
                size: 52,
                iconSize: 26,
                isOn: activeCount > 0,
                tooltip:
                    activeCount > 0 ? 'Tout éteindre' : 'Tout allumer',
                inactiveFill: VoltColors.background,
                inactiveBorder: VoltColors.border,
                inactiveIconColor: VoltColors.textSecondary,
                onTap: () => onToggleAll(activeCount == 0),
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
                        voltHapticSelection();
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
