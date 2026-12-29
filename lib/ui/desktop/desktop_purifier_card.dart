part of 'desktop_device_cards.dart';

const List<(String, String)> _kDesktopPurifierModes = [
  ('auto', 'Auto'),
  ('manual', 'Manuel'),
  ('sleep', 'Nuit'),
];

class _DesktopPurifierCard extends StatelessWidget {
  const _DesktopPurifierCard({
    required this.config,
    required this.state,
    required this.selected,
    required this.onSelect,
    required this.onContextMenu,
    required this.onPower,
    required this.onMode,
    required this.onFanLevel,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final bool selected;
  final VoidCallback onSelect;
  final void Function(Offset) onContextMenu;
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

    return _DesktopCardFrame(
      isActive: isOn,
      selected: selected,
      accentBorder: VoltColors.cyan40,
      accentGlow: VoltColors.cyan08,
      selectedBorder: VoltColors.accentCyan,
      onTap: onSelect,
      onContextMenu: onContextMenu,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              VoltDeviceIconBadge(
                icon: Icons.air_rounded,
                isActive: isOn,
                activeColor: VoltColors.accentCyan,
                activeBg: VoltColors.cyan14,
                activeBorder: VoltColors.cyan28,
              ),
              const SizedBox(width: 11),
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
                    const SizedBox(height: 1),
                    Text(
                      '${config.room} · ${purifierModeLabel(p.mode, fanLevel: p.fanLevel)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ConnectionBadge(
                  state: state.connectionState,
                  latencyMs: state.latencyMs,
                  cloudLabel: 'VeSync',
                ),
              ),
              const SizedBox(width: 10),
              VoltPowerButton(
                size: 48,
                iconSize: 24,
                isOn: isOn,
                tooltip: isOn ? 'Éteindre' : 'Allumer',
                activeColor: VoltColors.accentCyan,
                activeBorder: VoltColors.cyan70,
                activeShadowColor: VoltColors.cyan40,
                onTap: () => onPower(!isOn),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _DesktopPurifierMetricPill(
                label: 'PM2.5 ${p.pm25} µg/m³',
                color: isOn ? VoltColors.accentCyan : VoltColors.textSecondary,
                bg: isOn ? VoltColors.cyan12 : VoltColors.surfaceMuted,
                border: isOn ? VoltColors.cyan28 : VoltColors.border,
              ),
              _DesktopPurifierMetricPill(
                label: quality.label,
                color: quality.color,
                bg: quality.bg,
                border: quality.border,
              ),
              _DesktopPurifierMetricPill(
                label: 'Filtre ${p.filterLife}%',
                color: filterColor,
                bg: VoltColors.surfaceMuted,
                border: VoltColors.border,
              ),
              if (p.timerRemainingSec > 0)
                _DesktopPurifierMetricPill(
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
              for (var i = 0; i < _kDesktopPurifierModes.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _DesktopPurifierControlChip(
                    label: _kDesktopPurifierModes[i].$2,
                    active: isOn && p.mode == _kDesktopPurifierModes[i].$1,
                    activeColor: VoltColors.accentCyan,
                    activeBg: VoltColors.cyan18,
                    activeBorder: VoltColors.cyan40,
                    onTap: () => onMode(_kDesktopPurifierModes[i].$1),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (var lvl = 1; lvl <= 4; lvl++) ...[
                if (lvl > 1) const SizedBox(width: 6),
                Expanded(
                  child: _DesktopPurifierControlChip(
                    label: '$lvl',
                    active: isOn && p.mode == 'manual' && p.fanLevel == lvl,
                    activeColor: VoltColors.accentAmber,
                    activeBg: VoltColors.amber18,
                    activeBorder: VoltColors.amber50,
                    onTap: () => onFanLevel(lvl),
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

class _DesktopPurifierMetricPill extends StatelessWidget {
  const _DesktopPurifierMetricPill({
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
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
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
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _DesktopPurifierControlChip extends StatefulWidget {
  const _DesktopPurifierControlChip({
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
  State<_DesktopPurifierControlChip> createState() =>
      _DesktopPurifierControlChipState();
}

class _DesktopPurifierControlChipState
    extends State<_DesktopPurifierControlChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        constraints: const BoxConstraints(minHeight: 36),
        decoration: BoxDecoration(
          color: widget.active
              ? widget.activeBg
              : (_hovered ? VoltColors.surfaceCardHover : VoltColors.surfaceMuted),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: widget.active
                ? widget.activeBorder
                : (_hovered ? VoltColors.borderStrong : VoltColors.border),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            child: Center(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.active
                      ? widget.activeColor
                      : (_hovered
                          ? VoltColors.textPrimary
                          : VoltColors.textSecondary),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
