part of 'desktop_inspector_panel.dart';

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
                    color: VoltColors.textSecondary,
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
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: widget.active
              ? VoltColors.cyan18
              : (_hovered ? VoltColors.surfaceElevated : Colors.transparent),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: widget.active ? VoltColors.cyan40 : Colors.transparent,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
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
                    color: VoltColors.textSecondary,
                    fontSize: 11.5,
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
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: widget.active
              ? widget.accentBg
              : (_hovered ? VoltColors.surfaceElevated : Colors.transparent),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Center(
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
            color: VoltColors.textSecondary,
            fontSize: 12,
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
              color: VoltColors.textPrimary,
              fontSize: 12,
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
                  size: 13.5,
                  color: copied
                      ? VoltColors.accentEmerald
                      : VoltColors.textSecondary,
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
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: widget.onTap,
              hoverColor: Colors.transparent,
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
      ),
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
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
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
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onToggle,
            hoverColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: on
                          ? VoltColors.accentAmber
                          : VoltColors.textSecondary,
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
                            color: VoltColors.textSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IgnorePointer(
                    ignoring: !_hovered,
                    child: AnimatedOpacity(
                      opacity: _hovered ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 110),
                      child: _InspectorIconBtn(
                        icon: Icons.edit_rounded,
                        tooltip: 'Renommer ${widget.channel.name}',
                        size: 15,
                        onTap: widget.onRename,
                      ),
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
                    alignment:
                        on ? Alignment.centerRight : Alignment.centerLeft,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: on
                            ? VoltColors.background
                            : VoltColors.textPrimary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
