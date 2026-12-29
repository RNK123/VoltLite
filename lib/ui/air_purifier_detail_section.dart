part of 'device_detail_screen.dart';

const List<(String, String)> _kPurifierModes = [
  ('auto', 'Auto'),
  ('manual', 'Manuel'),
  ('sleep', 'Nuit'),
];

const List<(String, String)> _kPurifierAutoPrefs = [
  ('default', 'Standard'),
  ('efficient', 'Efficace'),
  ('quiet', 'Silencieux'),
];

const List<(String, int)> _kPurifierTimerPresets = [
  ('30 min', 1800),
  ('1 h', 3600),
  ('2 h', 7200),
  ('4 h', 14400),
  ('8 h', 28800),
];

class _AirPurifierDetailSection extends StatelessWidget {
  const _AirPurifierDetailSection({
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
    final modelLabel = config.vesyncDeviceType.isNotEmpty
        ? config.vesyncDeviceType
        : (config.vesyncConfigModule.isNotEmpty
            ? config.vesyncConfigModule
            : 'VeSync');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Hero card: unified Power button + PM2.5 + quality gauge
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isOn ? VoltColors.cyan40 : VoltColors.border,
            ),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  VoltPowerButton(
                    size: 74,
                    iconSize: 34,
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
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              '${p.pm25}',
                              style: TextStyle(
                                color: isOn
                                    ? VoltColors.textPrimary
                                    : VoltColors.textSecondary,
                                fontSize: 32,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(width: 5),
                            const Text(
                              'µg/m³',
                              style: TextStyle(
                                color: VoltColors.textSecondary,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: quality.bg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: quality.border),
                          ),
                          child: Text(
                            quality.label,
                            style: TextStyle(
                              color: quality.color,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          isOn
                              ? 'Mode : ${purifierModeLabel(p.mode, fanLevel: p.fanLevel)}'
                              : 'Éteint',
                          style: const TextStyle(
                            color: VoltColors.textSecondary,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              AirQualityGauge(airQuality: p.airQuality, height: 9),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _MetricTile(
                label: 'PM2.5',
                value: '${p.pm25} µg/m³',
                color: isOn ? VoltColors.accentCyan : VoltColors.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _MetricTile(
                label: 'Qualité',
                value: quality.label,
                color: quality.color,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _MetricTile(
                label: 'Filtre',
                value: '${p.filterLife} %',
                color: filterColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        // Mode & fan speed controls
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
                'Mode & Vitesse',
                style: TextStyle(
                  color: VoltColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var i = 0; i < _kPurifierModes.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _PurifierChoiceTile(
                        label: _kPurifierModes[i].$2,
                        active: isOn && p.mode == _kPurifierModes[i].$1,
                        activeColor: VoltColors.accentCyan,
                        activeBg: VoltColors.cyan18,
                        activeBorder: VoltColors.cyan40,
                        onTap: () {
                          voltHapticSelection();
                          onMode(_kPurifierModes[i].$1);
                        },
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var lvl = 1; lvl <= 4; lvl++) ...[
                    if (lvl > 1) const SizedBox(width: 8),
                    Expanded(
                      child: _PurifierChoiceTile(
                        label: '$lvl',
                        active: isOn && p.mode == 'manual' && p.fanLevel == lvl,
                        activeColor: VoltColors.accentAmber,
                        activeBg: VoltColors.amber18,
                        activeBorder: VoltColors.amber50,
                        onTap: () {
                          voltHapticSelection();
                          onFanLevel(lvl);
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Auto preference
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
                'Préférence Auto',
                style: TextStyle(
                  color: VoltColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 0; i < _kPurifierAutoPrefs.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: _PurifierChoiceTile(
                        label: _kPurifierAutoPrefs[i].$2,
                        active: p.autoPreferenceType == _kPurifierAutoPrefs[i].$1,
                        activeColor: VoltColors.accentAmber,
                        activeBg: VoltColors.amber18,
                        activeBorder: VoltColors.amber50,
                        onTap: () {
                          voltHapticSelection();
                          onAutoPreference(
                            _kPurifierAutoPrefs[i].$1,
                            p.autoRoomSize,
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Display LEDs & Child lock switches
        Material(
          color: VoltColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: VoltColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: p.display,
                  onChanged: (v) {
                    voltHapticSelection();
                    onDisplay(v);
                  },
                  title: const Text(
                    'Écran / LEDs',
                    style: TextStyle(
                      color: VoltColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14.5,
                    ),
                  ),
                  subtitle: Text(
                    p.display ? 'Affichage allumé' : 'Affichage éteint',
                    style: const TextStyle(
                      color: VoltColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
                const Divider(height: 1, color: VoltColors.borderSubtle),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: p.childLock,
                  onChanged: (v) {
                    voltHapticSelection();
                    onChildLock(v);
                  },
                  title: const Text(
                    'Verrouillage enfant',
                    style: TextStyle(
                      color: VoltColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 14.5,
                    ),
                  ),
                  subtitle: Text(
                    p.childLock ? 'Commandes verrouillées' : 'Déverrouillé',
                    style: const TextStyle(
                      color: VoltColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        // Timer presets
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
                children: [
                  const Expanded(
                    child: Text(
                      'Minuteur d\'arrêt',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: VoltColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatCountdown(p.timerRemainingSec),
                    style: const TextStyle(
                      color: VoltColors.accentCyan,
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
                  for (final preset in _kPurifierTimerPresets)
                    OutlinedButton(
                      onPressed: () => onTimer(preset.$2),
                      child: Text(preset.$1),
                    ),
                  OutlinedButton(
                    onPressed: onClearTimer,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: VoltColors.accentCoral,
                      side: const BorderSide(color: VoltColors.coral28),
                    ),
                    child: const Text('Off'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Filter health & reset
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: VoltColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: VoltColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Durée de vie du filtre',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: VoltColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${p.filterLife} %',
                    style: TextStyle(
                      color: filterColor,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: (p.filterLife / 100.0).clamp(0.0, 1.0),
                  minHeight: 7,
                  backgroundColor: VoltColors.background,
                  valueColor: AlwaysStoppedAnimation<Color>(filterColor),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => _confirmResetFilter(context),
                child: const Text('Réinitialiser le filtre'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Container(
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
                'VeSync • $modelLabel • Région ${config.vesyncRegion}',
                style: const TextStyle(
                  color: VoltColors.textSecondary,
                  fontSize: 12.5,
                ),
              ),
              if (config.vesyncCid.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'CID : ${config.vesyncCid}',
                  style: const TextStyle(
                    color: VoltColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _PurifierChoiceTile extends StatelessWidget {
  const _PurifierChoiceTile({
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
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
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
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
