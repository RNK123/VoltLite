part of 'device_bento_cards.dart';

const List<(String, String)> _kBentoPurifierModes = [
  ('auto', 'Auto'),
  ('manual', 'Manuel'),
  ('sleep', 'Nuit'),
];

class _AirPurifierBentoCard extends StatelessWidget {
  const _AirPurifierBentoCard({
    required this.config,
    required this.state,
    required this.onOpen,
    required this.onPower,
    required this.onMode,
    required this.onFanLevel,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final VoidCallback onOpen;
  final void Function(bool enabled) onPower;
  final void Function(String mode) onMode;
  final void Function(int level) onFanLevel;

  @override
  Widget build(BuildContext context) {
    final p = state.purifier;
    final isOn = p.enabled;
    final quality = airQualityMeta(p.airQuality);
    final filterColor = p.filterLife <= 10
        ? VoltColors.accentCoral
        : (p.filterLife <= 30
            ? VoltColors.accentAmber
            : VoltColors.textSecondary);

    return _BentoCardShell(
      isActive: isOn,
      activeBorderColor: VoltColors.cyan40,
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              VoltDeviceIconBadge(
                icon: Icons.air_rounded,
                isActive: isOn,
                size: 40,
                iconSize: 21,
                borderRadius: 12,
                activeColor: VoltColors.accentCyan,
                activeBg: VoltColors.cyan14,
                activeBorder: VoltColors.cyan28,
                inactiveBg: VoltColors.bg70,
                inactiveBorder: Colors.transparent,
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
                    const SizedBox(height: 2),
                    Text(
                      '${config.room} • ${purifierModeLabel(p.mode, fanLevel: p.fanLevel)}',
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
              const SizedBox(width: 10),
              VoltPowerButton(
                size: 46,
                iconSize: 23,
                isOn: isOn,
                tooltip: isOn ? 'Éteindre' : 'Allumer',
                activeColor: VoltColors.accentCyan,
                activeBorder: VoltColors.cyan70,
                activeShadowColor: VoltColors.cyan40,
                inactiveFill: VoltColors.background,
                inactiveBorder: VoltColors.border,
                inactiveIconColor: VoltColors.textSecondary,
                onTap: () => onPower(!isOn),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConnectionBadge(
                state: state.connectionState,
                latencyMs: state.latencyMs,
                cloudLabel: 'VeSync',
              ),
              _PurifierInfoPill(
                label: 'PM2.5 ${p.pm25} µg/m³',
                color: isOn ? VoltColors.accentCyan : VoltColors.textSecondary,
                bg: isOn ? VoltColors.cyan12 : VoltColors.background,
                border: isOn ? VoltColors.cyan28 : VoltColors.border,
              ),
              _PurifierInfoPill(
                label: quality.label,
                color: quality.color,
                bg: quality.bg,
                border: quality.border,
              ),
              _PurifierInfoPill(
                label: 'Filtre ${p.filterLife}%',
                color: filterColor,
                bg: VoltColors.background,
                border: VoltColors.border,
              ),
              if (p.timerRemainingSec > 0)
                _PurifierInfoPill(
                  label: formatCountdown(p.timerRemainingSec),
                  color: VoltColors.accentCyan,
                  bg: VoltColors.cyan12,
                  border: VoltColors.cyan28,
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              for (var i = 0; i < _kBentoPurifierModes.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _PurifierQuickChip(
                    label: _kBentoPurifierModes[i].$2,
                    active: isOn && p.mode == _kBentoPurifierModes[i].$1,
                    activeColor: VoltColors.accentCyan,
                    activeBg: VoltColors.cyan18,
                    activeBorder: VoltColors.cyan40,
                    onTap: () => onMode(_kBentoPurifierModes[i].$1),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var level = 1; level <= 4; level++) ...[
                if (level > 1) const SizedBox(width: 6),
                Expanded(
                  child: _PurifierQuickChip(
                    label: '$level',
                    active: isOn && p.mode == 'manual' && p.fanLevel == level,
                    activeColor: VoltColors.accentAmber,
                    activeBg: VoltColors.amber18,
                    activeBorder: VoltColors.amber50,
                    onTap: () => onFanLevel(level),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _PurifierInfoPill extends StatelessWidget {
  const _PurifierInfoPill({
    required this.label,
    required this.color,
    required this.bg,
    required this.border,
  });

  final String label;
  final Color color;
  final Color bg;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.75),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _PurifierQuickChip extends StatelessWidget {
  const _PurifierQuickChip({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.activeBg,
    required this.activeBorder,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final Color activeBg;
  final Color activeBorder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? activeBg : VoltColors.background,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          constraints: const BoxConstraints(minHeight: 38),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: active ? activeBorder : VoltColors.border,
            ),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: active ? activeColor : VoltColors.textSecondary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
