part of 'desktop_device_cards.dart';

class _DesktopMultiChannelCard extends StatelessWidget {
  const _DesktopMultiChannelCard({
    required this.config,
    required this.state,
    required this.selected,
    required this.onSelect,
    this.onHover,
    this.onToggleLock,
    this.onToggleChannelLock,
    required this.onContextMenu,
    required this.onToggleChannel,
    required this.onToggleAll,
    required this.onRenameChannel,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback? onHover;
  final VoidCallback? onToggleLock;
  final void Function(int dpId, bool locked)? onToggleChannelLock;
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
      locked: config.locked,
      onTap: onSelect,
      onHover: onHover,
      onContextMenu: onContextMenu,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              VoltDeviceIconBadge(
                icon: deviceTypeIcon(config.type),
                isActive: isAnyOn,
                size: 34,
                iconSize: 18,
              ),
              const SizedBox(width: 9),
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
                    const SizedBox(height: 1),
                    Text(
                      '${config.room} · $activeCount/${config.channels.length} $unit actives',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: VoltColors.textSecondary,
                        fontSize: 12,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ConnectionBadge(
                  state: state.connectionState,
                  latencyMs: state.latencyMs,
                ),
              ),
              const SizedBox(width: 6),
              _CardLockButton(locked: config.locked, onTap: onToggleLock),
              const SizedBox(width: 6),
              VoltPowerButton(
                size: 40,
                iconSize: 20,
                isOn: isAnyOn,
                tooltip: isAnyOn ? 'Tout éteindre' : 'Tout allumer',
                onTap: () => onToggleAll(!isAnyOn),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _OutletGrid(
            channels: config.channels,
            deviceLocked: config.locked,
            channelStates: state.channelStates,
            onToggleChannel: onToggleChannel,
            onToggleChannelLock: onToggleChannelLock,
            onRenameChannel: onRenameChannel,
          ),
        ],
      ),
    );
  }
}

class _OutletGrid extends StatelessWidget {
  const _OutletGrid({
    required this.channels,
    required this.deviceLocked,
    required this.channelStates,
    required this.onToggleChannel,
    this.onToggleChannelLock,
    required this.onRenameChannel,
  });

  final List<ChannelConfig> channels;
  final bool deviceLocked;
  final Map<int, bool> channelStates;
  final void Function(int dpId) onToggleChannel;
  final void Function(int dpId, bool locked)? onToggleChannelLock;
  final void Function(ChannelConfig ch) onRenameChannel;

  @override
  Widget build(BuildContext context) {
    if (channels.isEmpty) return const SizedBox.shrink();
    final cols = channels.length == 3 || channels.length >= 5 ? 3 : 2;
    const gap = 8.0;
    final rows = <Widget>[];
    for (var i = 0; i < channels.length; i += cols) {
      rows.add(
        Row(
          children: [
            for (var c = 0; c < cols; c++) ...[
              if (c > 0) const SizedBox(width: gap),
              Expanded(
                child: (i + c) < channels.length
                    ? _DesktopOutletTile(
                        channel: channels[i + c],
                        effectiveLocked: deviceLocked || channels[i + c].locked,
                        isOn: channelStates[channels[i + c].dpId] ?? false,
                        onTap: () {
                          voltHapticSelection();
                          onToggleChannel(channels[i + c].dpId);
                        },
                        onToggleLock: onToggleChannelLock == null
                            ? null
                            : () => onToggleChannelLock!(
                                  channels[i + c].dpId,
                                  !channels[i + c].locked,
                                ),
                        onRename: () => onRenameChannel(channels[i + c]),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      );
      if (i + cols < channels.length) {
        rows.add(const SizedBox(height: gap));
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }
}

class _DesktopOutletTile extends StatefulWidget {
  const _DesktopOutletTile({
    required this.channel,
    required this.effectiveLocked,
    required this.isOn,
    required this.onTap,
    this.onToggleLock,
    required this.onRename,
  });

  final ChannelConfig channel;
  final bool effectiveLocked;
  final bool isOn;
  final VoidCallback onTap;
  final VoidCallback? onToggleLock;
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
      color: VoltColors.surfaceElevated,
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
        if (widget.onToggleLock != null)
          PopupMenuItem(
            value: 'lock',
            height: 34,
            child: _ContextMenuItemRow(
              icon: widget.channel.locked
                  ? Icons.lock_open_rounded
                  : Icons.lock_rounded,
              label: widget.channel.locked
                  ? 'Déverrouiller la prise'
                  : 'Verrouiller la prise',
              color: widget.channel.locked ? VoltColors.accentAmber : null,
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
    if (!mounted) return;
    if (choice == 'toggle') {
      widget.onTap();
    } else if (choice == 'lock') {
      widget.onToggleLock?.call();
    } else if (choice == 'rename') {
      widget.onRename();
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.isOn;
    final locked = widget.effectiveLocked;
    return Tooltip(
      message: locked
          ? 'Verrouillé — clic droit pour déverrouiller ou renommer'
          : 'Clic droit pour verrouiller ou renommer (appui long : renommer)',
      waitDuration: const Duration(milliseconds: 900),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapDown: (d) => _showOutletMenu(context, d.globalPosition),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            constraints: const BoxConstraints(minHeight: 42),
            decoration: BoxDecoration(
              color: on
                  ? (_hovered ? VoltColors.amber18 : VoltColors.amber12)
                  : (_hovered
                      ? VoltColors.surfaceCardHover
                      : VoltColors.surfaceMuted),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: on
                    ? VoltColors.amber50
                    : (locked
                        ? VoltColors.amber35
                        : (_hovered
                            ? VoltColors.borderStrong
                            : VoltColors.border)),
              ),
            ),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: widget.onTap,
                onLongPress: () {
                  voltHapticImpact();
                  widget.onRename();
                },
                hoverColor: Colors.transparent,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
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
                      const SizedBox(width: 8),
                      if (locked) ...[
                        const Icon(
                          Icons.lock_rounded,
                          size: 12.5,
                          color: VoltColors.accentAmber,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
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
                      ),
                      const SizedBox(width: 6),
                      Text(
                        on ? 'ON' : 'OFF',
                        style: TextStyle(
                          color: on
                              ? VoltColors.accentAmber
                              : VoltColors.textSecondary,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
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

class _DesktopShutterCard extends StatefulWidget {
  const _DesktopShutterCard({
    required this.config,
    required this.state,
    required this.selected,
    required this.onSelect,
    this.onHover,
    this.onToggleLock,
    required this.onContextMenu,
    required this.onAction,
    required this.onSetPosition,
  });

  final DeviceConfig config;
  final DeviceRuntimeState state;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback? onHover;
  final VoidCallback? onToggleLock;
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
      locked: widget.config.locked,
      accentBorder: VoltColors.cyan40,
      accentGlow: VoltColors.cyan08,
      selectedBorder: VoltColors.accentCyan,
      onTap: widget.onSelect,
      onHover: widget.onHover,
      onContextMenu: widget.onContextMenu,
      builder: (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const VoltDeviceIconBadge(
                icon: Icons.blinds_rounded,
                isActive: true,
                size: 34,
                iconSize: 18,
                activeColor: VoltColors.accentCyan,
                activeBg: VoltColors.cyan14,
                activeBorder: VoltColors.cyan28,
              ),
              const SizedBox(width: 9),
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
                    const SizedBox(height: 1),
                    Text(
                      '${widget.config.room} · ${shutterDirectionLabel(widget.state.shutterMoving)}',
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
              const SizedBox(width: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: ConnectionBadge(
                  state: widget.state.connectionState,
                  latencyMs: widget.state.latencyMs,
                ),
              ),
              const SizedBox(width: 6),
              _CardLockButton(
                locked: widget.config.locked,
                onTap: widget.onToggleLock,
              ),
              if (widget.config.shutterSupportsPosition) ...[
                const SizedBox(width: 8),
                Text(
                  '$pct %',
                  style: const TextStyle(
                    color: VoltColors.accentCyan,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.config.shutterSupportsPosition) ...[
                const SizedBox(height: 4),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: SliderTheme(
                    data: Theme.of(context).sliderTheme.copyWith(
                          trackHeight: 4,
                          overlayShape:
                              const RoundSliderOverlayShape(overlayRadius: 11),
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
                ),
              ] else
                const SizedBox(height: 10),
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
                      child: VoltShutterSegmentButton(
                        icon: Icons.keyboard_arrow_up_rounded,
                        label: 'Ouvrir',
                        compact: true,
                        active: widget.state.shutterMoving ==
                            ShutterDirection.opening,
                        onTap: () => widget.onAction('open'),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: VoltShutterSegmentButton(
                        icon: Icons.stop_rounded,
                        label: 'Stop',
                        compact: true,
                        active: false,
                        onTap: () => widget.onAction('stop'),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: VoltShutterSegmentButton(
                        icon: Icons.keyboard_arrow_down_rounded,
                        label: 'Fermer',
                        compact: true,
                        active: widget.state.shutterMoving ==
                            ShutterDirection.closing,
                        onTap: () => widget.onAction('close'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
