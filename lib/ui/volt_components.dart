import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';

import '../model/device_models.dart';
import 'theme/volt_theme.dart';

bool get _supportsHaptics =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

void voltHapticImpact() {
  if (_supportsHaptics) HapticFeedback.mediumImpact();
}

void voltHapticSelection() {
  if (_supportsHaptics) HapticFeedback.selectionClick();
}

IconData deviceTypeIcon(DeviceType type) => switch (type) {
      DeviceType.smartPlug => Icons.power_rounded,
      DeviceType.powerStrip => Icons.electrical_services_rounded,
      DeviceType.wallSwitch => Icons.toggle_on_rounded,
      DeviceType.rollerShutter => Icons.blinds_rounded,
      DeviceType.airPurifier => Icons.air_rounded,
    };

IconData roomIcon(String room) {
  final lower = room.toLowerCase();
  if (lower.contains('bureau') ||
      lower.contains('office') ||
      lower.contains('pc')) {
    return Icons.desktop_windows_rounded;
  }
  if (lower.contains('salon') ||
      lower.contains('séjour') ||
      lower.contains('tv')) {
    return Icons.weekend_rounded;
  }
  if (lower.contains('chambre') || lower.contains('bed')) {
    return Icons.bed_rounded;
  }
  if (lower.contains('cuisine') || lower.contains('kitchen')) {
    return Icons.kitchen_rounded;
  }
  if (lower.contains('bain') ||
      lower.contains('sdb') ||
      lower.contains('bath')) {
    return Icons.bathtub_outlined;
  }
  if (lower.contains('garage') || lower.contains('atelier')) {
    return Icons.garage_outlined;
  }
  if (lower.contains('jardin') ||
      lower.contains('terrasse') ||
      lower.contains('balcon')) {
    return Icons.deck_rounded;
  }
  if (lower.contains('entrée') ||
      lower.contains('couloir') ||
      lower.contains('hall')) {
    return Icons.sensor_door_outlined;
  }
  return Icons.home_outlined;
}

String deviceTypeLabel(DeviceType type) => switch (type) {
      DeviceType.smartPlug => 'Prise connectée',
      DeviceType.powerStrip => 'Multiprise',
      DeviceType.wallSwitch => 'Interrupteur',
      DeviceType.rollerShutter => 'Volet roulant',
      DeviceType.airPurifier => 'Purificateur d\'air',
    };

({String label, Color color, Color bg, Color border}) airQualityMeta(
  int level,
) =>
    switch (level.clamp(1, 4)) {
      1 => (
          label: 'Très bonne',
          color: VoltColors.accentEmerald,
          bg: VoltColors.emerald14,
          border: VoltColors.emerald40,
        ),
      2 => (
          label: 'Bonne',
          color: VoltColors.accentCyan,
          bg: VoltColors.cyan14,
          border: VoltColors.cyan40,
        ),
      3 => (
          label: 'Modérée',
          color: VoltColors.accentAmber,
          bg: VoltColors.amber14,
          border: VoltColors.amber35,
        ),
      _ => (
          label: 'Mauvaise',
          color: VoltColors.accentCoral,
          bg: VoltColors.coral14,
          border: VoltColors.coral28,
        ),
    };

String purifierModeLabel(String mode, {int fanLevel = 1}) => switch (mode) {
      'manual' => 'Manuel · Vitesse $fanLevel',
      'sleep' => 'Nuit',
      _ => 'Auto',
    };

String shutterDirectionLabel(ShutterDirection dir) => switch (dir) {
      ShutterDirection.opening => 'Ouverture…',
      ShutterDirection.closing => 'Fermeture…',
      ShutterDirection.idle => 'À l\'arrêt',
    };

String formatCountdown(int totalSeconds) {
  if (totalSeconds <= 0) return 'Off';
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  return '${h.toString().padLeft(2, '0')}:'
      '${m.toString().padLeft(2, '0')}:'
      '${s.toString().padLeft(2, '0')}';
}

class VoltDeviceIconBadge extends StatelessWidget {
  const VoltDeviceIconBadge({
    super.key,
    required this.icon,
    required this.isActive,
    this.size = 38,
    this.iconSize = 20,
    this.borderRadius = 11,
    this.activeColor = VoltColors.accentAmber,
    this.activeBg = VoltColors.amber16,
    this.activeBorder = VoltColors.amber35,
    this.inactiveBg = VoltColors.surfaceMuted,
    this.inactiveBorder = VoltColors.borderSubtle,
  });

  final IconData icon;
  final bool isActive;
  final double size;
  final double iconSize;
  final double borderRadius;
  final Color activeColor;
  final Color activeBg;
  final Color activeBorder;
  final Color inactiveBg;
  final Color inactiveBorder;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: isActive ? activeBg : inactiveBg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: isActive ? activeBorder : inactiveBorder,
        ),
      ),
      child: Icon(
        icon,
        size: iconSize,
        color: isActive ? activeColor : VoltColors.textSecondary,
      ),
    );
  }
}

class VoltPowerButton extends StatefulWidget {
  const VoltPowerButton({
    super.key,
    required this.isOn,
    required this.tooltip,
    required this.onTap,
    this.size = 46,
    this.iconSize = 22,
    this.activeColor = VoltColors.accentAmber,
    this.activeBorder = VoltColors.amber65,
    this.activeShadowColor = VoltColors.amber35,
    this.inactiveFill = VoltColors.surfaceElevated,
    this.inactiveBorder = VoltColors.borderStrong,
    this.inactiveIconColor = VoltColors.textPrimary,
  });

  final bool isOn;
  final String tooltip;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color activeColor;
  final Color activeBorder;
  final Color activeShadowColor;
  final Color inactiveFill;
  final Color inactiveBorder;
  final Color inactiveIconColor;

  @override
  State<VoltPowerButton> createState() => _VoltPowerButtonState();
}

class _VoltPowerButtonState extends State<VoltPowerButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final on = widget.isOn;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        toggled: on,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              color: on
                  ? widget.activeColor
                  : (_hovered
                      ? VoltColors.surfaceCardHover
                      : widget.inactiveFill),
              shape: BoxShape.circle,
              border: Border.all(
                color: on
                    ? widget.activeBorder
                    : (_hovered
                        ? VoltColors.textSecondary
                        : widget.inactiveBorder),
                width: 1.2,
              ),
              boxShadow: on
                  ? [
                      BoxShadow(
                        color: widget.activeShadowColor,
                        blurRadius: 12,
                      ),
                    ]
                  : null,
            ),
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  voltHapticImpact();
                  widget.onTap();
                },
                customBorder: const CircleBorder(),
                child: Icon(
                  Icons.power_settings_new_rounded,
                  size: widget.iconSize,
                  color: on ? VoltColors.background : widget.inactiveIconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VoltShutterSegmentButton extends StatefulWidget {
  const VoltShutterSegmentButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<VoltShutterSegmentButton> createState() =>
      _VoltShutterSegmentButtonState();
}

class _VoltShutterSegmentButtonState extends State<VoltShutterSegmentButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final radius = widget.compact ? 8.0 : 10.0;
    final fg = widget.active ? VoltColors.accentCyan : VoltColors.textPrimary;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        constraints: BoxConstraints(minHeight: widget.compact ? 36 : 46),
        decoration: BoxDecoration(
          color: widget.active
              ? VoltColors.cyan18
              : (_hovered ? VoltColors.surfaceElevated : Colors.transparent),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: widget.active ? VoltColors.cyan40 : Colors.transparent,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            hoverColor: Colors.transparent,
            child: Padding(
              padding: widget.compact
                  ? const EdgeInsets.symmetric(horizontal: 6, vertical: 9)
                  : const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(widget.icon, size: widget.compact ? 16 : 20, color: fg),
                  SizedBox(width: widget.compact ? 4 : 5),
                  Flexible(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: widget.compact ? 12 : 13.5,
                        fontWeight: FontWeight.w600,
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

class ConnectionBadge extends StatelessWidget {
  const ConnectionBadge({
    super.key,
    required this.state,
    this.latencyMs,
    this.cloudLabel = 'Cloud',
  });

  final ConnectionState state;
  final int? latencyMs;
  final String cloudLabel;

  @override
  Widget build(BuildContext context) {
    final (String label, Color color, Color bg, Color border) = switch (state) {
      ConnectionState.connected => (
          latencyMs != null ? 'LAN ${latencyMs}ms' : 'LAN',
          VoltColors.accentEmerald,
          VoltColors.emerald14,
          VoltColors.emerald28,
        ),
      ConnectionState.cloud => (
          latencyMs != null ? '$cloudLabel ${latencyMs}ms' : cloudLabel,
          VoltColors.accentCyan,
          VoltColors.cyan14,
          VoltColors.cyan28,
        ),
      ConnectionState.connecting => (
          cloudLabel == 'Cloud' ? 'Connexion…' : '$cloudLabel …',
          VoltColors.accentAmber,
          VoltColors.amber14,
          VoltColors.amber28,
        ),
      ConnectionState.offline => (
          cloudLabel == 'Cloud' ? 'Hors ligne' : '$cloudLabel hors ligne',
          VoltColors.textSecondary,
          VoltColors.surfaceElevated,
          VoltColors.border,
        ),
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class WattageSparkline extends StatelessWidget {
  const WattageSparkline({
    super.key,
    required this.points,
    this.height = 72,
  });

  final List<double> points;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(painter: _SparklinePainter(points)),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter(this.points);
  final List<double> points;

  static const _fillGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [VoltColors.amber28, Colors.transparent],
  );
  static final _strokePaint = Paint()
    ..color = VoltColors.accentAmber
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.4
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  static final _dotGlowPaint = Paint()..color = VoltColors.amber35;
  static final _dotCorePaint = Paint()..color = VoltColors.accentAmber;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    var rawMin = points.first;
    var rawMax = points.first;
    for (final v in points) {
      if (v < rawMin) rawMin = v;
      if (v > rawMax) rawMax = v;
    }
    final minVal = rawMin * 0.9;
    final maxVal =
        (rawMax * 1.1) < (minVal + 1.0) ? (minVal + 1.0) : rawMax * 1.1;
    final span = maxVal - minVal;
    final stepX = size.width / (points.length - 1);

    final linePath = Path();
    final fillPath = Path();
    var lastX = 0.0;
    var lastY = size.height;
    for (var i = 0; i < points.length; i++) {
      final x = i * stepX;
      final y = size.height - ((points[i] - minVal) / span * size.height);
      lastX = x;
      lastY = y;
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath
          ..moveTo(x, size.height)
          ..lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath
      ..lineTo(size.width, size.height)
      ..close();

    final fillPaint = Paint()
      ..shader = _fillGradient.createShader(Offset.zero & size);
    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(linePath, _strokePaint);

    // Highlight latest telemetry point.
    final tip = Offset(lastX.clamp(4.0, size.width - 4.0), lastY.clamp(4.0, size.height - 4.0));
    canvas.drawCircle(tip, 5.5, _dotGlowPaint);
    canvas.drawCircle(tip, 2.8, _dotCorePaint);
  }

  @override
  bool shouldRepaint(_SparklinePainter oldDelegate) =>
      oldDelegate.points != points;
}

class ShutterWindowCanvas extends StatelessWidget {
  const ShutterWindowCanvas({
    super.key,
    required this.openRatio,
    this.width = 160,
    this.height = 172,
  });

  final double openRatio;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: openRatio.clamp(0.0, 1.0)),
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      builder: (_, animatedRatio, __) => SizedBox(
        width: width,
        height: height,
        child: RepaintBoundary(
          child: CustomPaint(painter: _ShutterWindowPainter(animatedRatio)),
        ),
      ),
    );
  }
}

class _ShutterWindowPainter extends CustomPainter {
  _ShutterWindowPainter(this.openRatio);
  final double openRatio;

  static const int _slatCount = 8;
  static const double _inset = 8.0;
  static const double _slatGap = 3.0;
  static const _skyGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [VoltColors.windowSkyTop, VoltColors.windowFrame],
  );
  static final _framePaint = Paint()..color = VoltColors.windowFrame;
  static final _frameBorderPaint = Paint()
    ..color = VoltColors.borderStrong
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;
  static final _slatPaint = Paint()..color = VoltColors.shutterSlat;
  static final _slatHighlightPaint = Paint()
    ..color = VoltColors.shutterSlatHighlight
    ..strokeWidth = 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    final outerRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(16),
    );
    canvas.drawRRect(outerRect, _framePaint);
    canvas.drawRRect(outerRect.deflate(0.6), _frameBorderPaint);

    final innerRect = Rect.fromLTWH(
      _inset,
      _inset,
      size.width - _inset * 2,
      size.height - _inset * 2,
    );
    final innerRRect =
        RRect.fromRectAndRadius(innerRect, const Radius.circular(10));
    canvas.drawRRect(
      innerRRect,
      Paint()..shader = _skyGradient.createShader(innerRect),
    );

    final closedRatio = (1.0 - openRatio).clamp(0.0, 1.0);
    final bottomLimit = _inset + innerRect.height * closedRatio;
    final slatHeight = innerRect.height / _slatCount;
    final maxSlatDrawH = slatHeight - _slatGap;

    for (var i = 0; i < _slatCount; i++) {
      final top = _inset + i * slatHeight;
      if (top >= bottomLimit) break;
      final h = (bottomLimit - top).clamp(0.0, maxSlatDrawH);
      if (h > 0) {
        final slatRect = Rect.fromLTWH(10, top, size.width - 20, h);
        canvas.drawRRect(
          RRect.fromRectAndRadius(slatRect, const Radius.circular(3)),
          _slatPaint,
        );
        if (h > 4) {
          canvas.drawLine(
            Offset(slatRect.left + 3, slatRect.top + 1.2),
            Offset(slatRect.right - 3, slatRect.top + 1.2),
            _slatHighlightPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_ShutterWindowPainter oldDelegate) =>
      oldDelegate.openRatio != openRatio;
}

class AirQualityGauge extends StatelessWidget {
  const AirQualityGauge({
    super.key,
    required this.airQuality,
    this.height = 8,
  });

  final int airQuality;
  final double height;

  @override
  Widget build(BuildContext context) {
    final target = ((airQuality.clamp(1, 4) - 1) / 3.0);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: target),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      builder: (_, ratio, __) => SizedBox(
        height: height,
        width: double.infinity,
        child: RepaintBoundary(
          child: CustomPaint(painter: _AirQualityGaugePainter(ratio)),
        ),
      ),
    );
  }
}

class _AirQualityGaugePainter extends CustomPainter {
  _AirQualityGaugePainter(this.fraction);
  final double fraction;

  static const _gradient = LinearGradient(
    colors: [
      VoltColors.accentEmerald,
      VoltColors.accentCyan,
      VoltColors.accentAmber,
      VoltColors.accentCoral,
    ],
  );
  static final _outerDotPaint = Paint()..color = VoltColors.textPrimary;
  static final _innerDotPaint = Paint()..color = VoltColors.background;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.height / 2;
    final barRect = Offset.zero & size;
    final barPaint = Paint()
      ..shader = _gradient.createShader(barRect)
      ..colorFilter = const ColorFilter.mode(
        Color(0xB3FFFFFF),
        BlendMode.modulate,
      );
    canvas.drawRRect(
      RRect.fromRectAndRadius(barRect, Radius.circular(r)),
      barPaint,
    );
    final cx = (size.width * fraction.clamp(0.0, 1.0))
        .clamp(r, (size.width - r).clamp(r, size.width));
    final center = Offset(cx, r);
    canvas.drawCircle(center, size.height * 0.72, _outerDotPaint);
    canvas.drawCircle(center, size.height * 0.38, _innerDotPaint);
  }

  @override
  bool shouldRepaint(_AirQualityGaugePainter oldDelegate) =>
      oldDelegate.fraction != fraction;
}
