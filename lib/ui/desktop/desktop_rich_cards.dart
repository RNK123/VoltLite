part of 'desktop_device_cards.dart';

class _DesktopMultiChannelCard extends StatelessWidget {
  const _DesktopMultiChannelCard({
    required this.config,
    required this.state,
    required this.selected,
    required this.onSelect,
    required this.onContextMenu,
    required this.onToggleChannel,
    required this.onToggleAll,
    required this.onRenameChannel,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final bool selected;
  final VoidCallback onSelect;
  final void Function(Offset) onContextMenu;
  final void Function(int dpId) onToggleChannel;
  final void Function(bool turnOn) onToggleAll;
  final void Function(ChannelConfig ch) onRenameChannel;

  @override
  Widget build(BuildContext context) {
    final isAnyOn = state.isAnyOn;
    final activeCount = config.channels
        .where((ch) => state.channelStates[ch.dpId] ?? false)
        .length;
    final unit = config.type == DeviceType.powerStrip ? 'prises' : 'canaux';

    return _DesktopCardFrame(
      isActive: isAnyOn,
      selected: selected,
      onTap: onSelect,
      onContextMenu: onContextMenu,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color:
                      isAnyOn ? VoltColors.amber16 : VoltColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color:
                        isAnyOn ? VoltColors.amber35 : VoltColors.borderSubtle,
                  ),
                ),
                child: Icon(
                  deviceTypeIcon(config.type),
                  size: 19,
                  color: isAnyOn
                      ? VoltColors.accentAmber
                      : VoltColors.textSecondary,
                ),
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
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${config.room} · $activeCount/${config.channels.length} $unit actives',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textMuted,
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConnectionBadge(
                state: state.connectionState,
                latencyMs: state.latencyMs,
              ),
              const SizedBox(width: 8),
              _MasterTogglePill(
                isAnyOn: isAnyOn,
                onTap: () {
                  HapticFeedback.mediumImpact();
                  onToggleAll(!isAnyOn);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final count = config.channels.length;
              final cols = count <= 2
                  ? 2
                  : (constraints.maxWidth >= 460
                      ? (count == 4 ? 2 : 3)
                      : 2);
              const gap = 8.0;
              final tileWidth = (constraints.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final ch in config.channels)
                    SizedBox(
                      width: tileWidth,
                      child: _DesktopOutletTile(
                        channel: ch,
                        isOn: state.channelStates[ch.dpId] ?? false,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onToggleChannel(ch.dpId);
                        },
                        onRename: () => onRenameChannel(ch),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MasterTogglePill extends StatefulWidget {
  const _MasterTogglePill({
    required this.isAnyOn,
    required this.onTap,
  });

  final bool isAnyOn;
  final VoidCallback onTap;

  @override
  State<_MasterTogglePill> createState() => _MasterTogglePillState();
}

class _MasterTogglePillState extends State<_MasterTogglePill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.isAnyOn;
    return Tooltip(
      message: on ? 'Tout éteindre' : 'Tout allumer',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: on
                  ? VoltColors.amber16
                  : (_hovered
                      ? VoltColors.surfaceCardHover
                      : VoltColors.surfaceMuted),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: on
                    ? VoltColors.amber50
                    : (_hovered ? VoltColors.borderStrong : VoltColors.border),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.power_settings_new_rounded,
                  size: 14,
                  color: on ? VoltColors.accentAmber : VoltColors.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  on ? 'Tout off' : 'Tout on',
                  style: TextStyle(
                    color: on ? VoltColors.accentAmber : VoltColors.textPrimary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesktopOutletTile extends StatefulWidget {
  const _DesktopOutletTile({
    required this.channel,
    required this.isOn,
    required this.onTap,
    required this.onRename,
  });

  final ChannelConfig channel;
  final bool isOn;
  final VoidCallback onTap;
  final VoidCallback onRename;

  @override
  State<_DesktopOutletTile> createState() => _DesktopOutletTileState();
}

class _DesktopOutletTileState extends State<_DesktopOutletTile> {
  bool _hovered = false;

  Future<void> _showOutletMenu(BuildContext context, Offset globalPos) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        globalPos & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'toggle',
          height: 34,
          child: _ContextMenuItemRow(
            icon: Icons.power_settings_new_rounded,
            label: widget.isOn ? 'Éteindre' : 'Allumer',
          ),
        ),
        const PopupMenuItem(
          value: 'rename',
          height: 34,
          child: _ContextMenuItemRow(
            icon: Icons.edit_rounded,
            label: 'Renommer la prise',
          ),
        ),
      ],
    );
    if (choice == 'toggle') {
      widget.onTap();
    } else if (choice == 'rename') {
      widget.onRename();
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.isOn;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapDown: (d) => _showOutletMenu(context, d.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: on
                ? (_hovered ? VoltColors.amber18 : VoltColors.amber12)
                : (_hovered
                    ? VoltColors.surfaceCardHover
                    : VoltColors.surfaceMuted),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: on
                  ? VoltColors.amber50
                  : (_hovered ? VoltColors.borderStrong : VoltColors.border),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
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
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.channel.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: on
                        ? VoltColors.textPrimary
                        : VoltColors.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              if (_hovered)
                Tooltip(
                  message: 'Renommer',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onRename,
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(
                        Icons.edit_rounded,
                        size: 13,
                        color: VoltColors.textSecondary,
                      ),
                    ),
                  ),
                )
              else
                Text(
                  on ? 'ON' : 'OFF',
                  style: TextStyle(
                    color: on ? VoltColors.accentAmber : VoltColors.textMuted,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.4,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopShutterCard extends StatefulWidget {
  const _DesktopShutterCard({
    required this.config,
    required this.state,
    required this.selected,
    required this.onSelect,
    required this.onContextMenu,
    required this.onAction,
    required this.onSetPosition,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final bool selected;
  final VoidCallback onSelect;
  final void Function(Offset) onContextMenu;
  final void Function(String action) onAction;
  final void Function(int percent) onSetPosition;

  @override
  State<_DesktopShutterCard> createState() => _DesktopShutterCardState();
}

class _DesktopShutterCardState extends State<_DesktopShutterCard> {
  double? _dragPos;

  @override
  Widget build(BuildContext context) {
    final moving = widget.state.shutterMoving != ShutterDirection.idle;
    final pct =
        _dragPos?.round() ?? widget.state.shutterPosition.clamp(0, 100);

    return _DesktopCardFrame(
      isActive: moving || pct > 0,
      selected: widget.selected,
      accentBorder: VoltColors.cyan40,
      accentGlow: VoltColors.cyan08,
      selectedBorder: VoltColors.accentCyan,
      onTap: widget.onSelect,
      onContextMenu: widget.onContextMenu,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: VoltColors.cyan14,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: VoltColors.cyan28),
                ),
                child: const Icon(
                  Icons.blinds_rounded,
                  size: 19,
                  color: VoltColors.accentCyan,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.config.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${widget.config.room} · ${shutterDirectionLabel(widget.state.shutterMoving)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textMuted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConnectionBadge(
                state: widget.state.connectionState,
                latencyMs: widget.state.latencyMs,
              ),
              if (widget.config.shutterSupportsPosition) ...[
                const SizedBox(width: 10),
                Text(
                  '$pct %',
                  style: const TextStyle(
                    color: VoltColors.accentCyan,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          if (widget.config.shutterSupportsPosition) ...[
            const SizedBox(height: 6),
            SliderTheme(
              data: Theme.of(context).sliderTheme.copyWith(
                    trackHeight: 4,
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 12),
                  ),
              child: Slider(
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
            ),
          ] else
            const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: VoltColors.surfaceMuted,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: VoltColors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _CardShutterBtn(
                    icon: Icons.keyboard_arrow_up_rounded,
                    label: 'Ouvrir',
                    active:
                        widget.state.shutterMoving == ShutterDirection.opening,
                    onTap: () => widget.onAction('open'),
                  ),
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: _CardShutterBtn(
                    icon: Icons.stop_rounded,
                    label: 'Stop',
                    active: false,
                    onTap: () => widget.onAction('stop'),
                  ),
                ),
                const SizedBox(width: 3),
                Expanded(
                  child: _CardShutterBtn(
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
        ],
      ),
    );
  }
}

class _CardShutterBtn extends StatefulWidget {
  const _CardShutterBtn({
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
  State<_CardShutterBtn> createState() => _CardShutterBtnState();
}

class _CardShutterBtnState extends State<_CardShutterBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: widget.active
                ? VoltColors.cyan18
                : (_hovered ? VoltColors.surfaceElevated : Colors.transparent),
            borderRadius: BorderRadius.circular(7),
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
