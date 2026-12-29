part of 'desktop_inspector_panel.dart';

const List<(String, String)> _kInspectorPurifierModes = [
  ('auto', 'Auto'),
  ('manual', 'Manuel'),
  ('sleep', 'Nuit'),
];

const List<(String, String)> _kInspectorAutoPrefs = [
  ('default', 'Standard'),
  ('efficient', 'Efficace'),
  ('quiet', 'Silencieux'),
];

const List<(String, int)> _kInspectorPurifierTimers = [
  ('30m', 1800),
  ('1h', 3600),
  ('2h', 7200),
  ('4h', 14400),
  ('8h', 28800),
  ('Off', 0),
];

class _InspectorPurifierBody extends StatelessWidget {
  const _InspectorPurifierBody({
    required this.config,
    required this.state,
    required this.onPower,
    required this.onMode,
    required this.onFanLevel,
    required this.onDisplay,
    required this.onChildLock,
    required this.onAutoPreference,
    required this.onTimer,
    required this.onClearTimer,
    required this.onResetFilter,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final void Function(bool enabled) onPower;
  final void Function(String mode) onMode;
  final void Function(int level) onFanLevel;
  final void Function(bool display) onDisplay;
  final void Function(bool locked) onChildLock;
  final void Function(String type, int roomSize) onAutoPreference;
  final void Function(int seconds) onTimer;
  final VoidCallback onClearTimer;
  final VoidCallback onResetFilter;

  Future<void> _confirmResetFilter(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Réinitialiser le filtre ?',
          style: TextStyle(color: VoltColors.textPrimary),
        ),
        content: const Text(
          'Le compteur de durée de vie du filtre sera remis à 100 %.',
          style: TextStyle(color: VoltColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Réinitialiser'),
          ),
        ],
      ),
    );
    if (confirmed == true) onResetFilter();
  }

  @override
  Widget build(BuildContext context) {
    final p = state.purifier;
    final isOn = p.enabled;
    final quality = airQualityMeta(p.airQuality);
    final filterColor = p.filterLife <= 10
        ? VoltColors.accentCoral
        : (p.filterLife <= 30
            ? VoltColors.accentAmber
            : VoltColors.accentEmerald);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InspectorPowerCard(
          isOn: isOn,
          eyebrow: isOn
              ? purifierModeLabel(p.mode, fanLevel: p.fanLevel).toUpperCase()
              : 'ÉTEINT',
          headline: '${p.pm25} µg/m³',
          tooltip: isOn ? 'Éteindre' : 'Allumer',
          accentColor: VoltColors.accentCyan,
          accentBorder: VoltColors.cyan40,
          accentGlow: VoltColors.cyan08,
          powerBorder: VoltColors.cyan70,
          powerShadow: VoltColors.cyan40,
          onToggle: () => onPower(!isOn),
        ),
        const SizedBox(height: 10),
        AirQualityGauge(airQuality: p.airQuality, height: 8),
        const SizedBox(height: 16),
        const _InspectorSectionTitle('QUALITÉ DE L\'AIR'),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _CompactMetricCard(
                label: 'PM2.5',
                value: '${p.pm25}',
                color: VoltColors.accentCyan,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CompactMetricCard(
                label: 'Qualité',
                value: quality.label,
                color: quality.color,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _CompactMetricCard(
                label: 'Filtre',
                value: '${p.filterLife}%',
                color: filterColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const _InspectorSectionTitle('MODE & VENTILATION'),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: VoltColors.surfaceMuted,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  for (final m in _kInspectorPurifierModes)
                    Expanded(
                      child: _PresetPillButton(
                        label: m.$2,
                        active: isOn && p.mode == m.$1,
                        accentColor: VoltColors.accentCyan,
                        accentBg: VoltColors.cyan18,
                        onTap: () => onMode(m.$1),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (var lvl = 1; lvl <= 4; lvl++)
                    Expanded(
                      child: _PresetPillButton(
                        label: 'V$lvl',
                        active: isOn && p.mode == 'manual' && p.fanLevel == lvl,
                        accentColor: VoltColors.accentAmber,
                        accentBg: VoltColors.amber18,
                        onTap: () => onFanLevel(lvl),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _InspectorSectionTitle('PRÉFÉRENCE AUTO'),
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
              for (final pref in _kInspectorAutoPrefs)
                Expanded(
                  child: _PresetPillButton(
                    label: pref.$2,
                    active: p.autoPreferenceType == pref.$1,
                    onTap: () => onAutoPreference(pref.$1, p.autoRoomSize),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const _InspectorSectionTitle('OPTIONS'),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Écran / LEDs',
                      style: TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Switch(
                    value: p.display,
                    onChanged: onDisplay,
                  ),
                ],
              ),
              const Divider(height: 4, color: VoltColors.borderSubtle),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Verrouillage enfant',
                      style: TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Switch(
                    value: p.childLock,
                    onChanged: onChildLock,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _InspectorSectionTitle(
          'MINUTEUR D\'ARRÊT',
          trailing: Text(
            formatCountdown(p.timerRemainingSec),
            style: TextStyle(
              color: p.timerRemainingSec > 0
                  ? VoltColors.accentCyan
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
              for (final preset in _kInspectorPurifierTimers)
                Expanded(
                  child: _PresetPillButton(
                    label: preset.$1,
                    active: preset.$2 == 0
                        ? p.timerRemainingSec == 0
                        : (p.timerRemainingSec > 0 &&
                            p.timerTotalSec == preset.$2),
                    accentColor: VoltColors.accentCyan,
                    accentBg: VoltColors.cyan18,
                    onTap: () => preset.$2 == 0
                        ? onClearTimer()
                        : onTimer(preset.$2),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _InspectorSectionTitle(
          'FILTRE',
          trailing: Text(
            '${p.filterLife} %',
            style: TextStyle(
              color: filterColor,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: (p.filterLife / 100.0).clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: VoltColors.background,
                  valueColor: AlwaysStoppedAnimation<Color>(filterColor),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () => _confirmResetFilter(context),
                child: const Text('Réinitialiser le filtre'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
