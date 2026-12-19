import 'package:flutter/material.dart' hide ConnectionState;

import '../model/device_models.dart';
import 'theme/volt_theme.dart';

IconData deviceTypeIcon(DeviceType type) {
  switch (type) {
    case DeviceType.smartPlug:
      return Icons.power_rounded;
    case DeviceType.powerStrip:
      return Icons.electrical_services_rounded;
    case DeviceType.wallSwitch:
      return Icons.toggle_on_rounded;
    case DeviceType.rollerShutter:
      return Icons.blinds_rounded;
  }
}

IconData roomIcon(String room) {
  final lower = room.toLowerCase();
  if (lower.contains('bureau') || lower.contains('office') || lower.contains('pc')) {
    return Icons.desktop_windows_rounded;
  }
  if (lower.contains('salon') || lower.contains('séjour') || lower.contains('tv')) {
    return Icons.weekend_rounded;
  }
  if (lower.contains('chambre') || lower.contains('bed')) {
    return Icons.bed_rounded;
  }
  if (lower.contains('cuisine') || lower.contains('kitchen')) {
    return Icons.kitchen_rounded;
  }
  if (lower.contains('bain') || lower.contains('sdb') || lower.contains('bath')) {
    return Icons.bathtub_outlined;
  }
  if (lower.contains('garage') || lower.contains('atelier')) {
    return Icons.garage_outlined;
  }
  if (lower.contains('jardin') || lower.contains('terrasse') || lower.contains('balcon')) {
    return Icons.deck_rounded;
  }
  if (lower.contains('entrée') || lower.contains('couloir') || lower.contains('hall')) {
    return Icons.sensor_door_outlined;
  }
  return Icons.home_outlined;
}

String deviceTypeLabel(DeviceType type) {
  switch (type) {
    case DeviceType.smartPlug:
      return 'Prise connectée';
    case DeviceType.powerStrip:
      return 'Multiprise';
    case DeviceType.wallSwitch:
      return 'Interrupteur';
    case DeviceType.rollerShutter:
      return 'Volet roulant';
  }
}

String shutterDirectionLabel(ShutterDirection dir) {
  switch (dir) {
    case ShutterDirection.opening:
      return 'Ouverture…';
    case ShutterDirection.closing:
      return 'Fermeture…';
    case ShutterDirection.idle:
      return 'À l\'arrêt';
  }
}

String formatCountdown(int totalSeconds) {
  if (totalSeconds <= 0) return 'Off';
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

class ConnectionBadge extends StatelessWidget {
  const ConnectionBadge({
    super.key,
    required this.state,
    this.latencyMs,
  });

  final ConnectionState state;
  final int? latencyMs;

  @override
  Widget build(BuildContext context) {
    final (String label, Color color, Color bg) = switch (state) {
      ConnectionState.connected => (
          latencyMs != null ? 'LAN ${latencyMs}ms' : 'LAN',
          VoltColors.accentEmerald,
          VoltColors.emerald14,
        ),
      ConnectionState.cloud => (
          latencyMs != null ? 'Cloud ${latencyMs}ms' : 'Cloud',
          VoltColors.accentCyan,
          VoltColors.cyan14,
        ),
      ConnectionState.connecting => (
          'Connexion…',
          VoltColors.accentAmber,
          VoltColors.amber14,
        ),
      ConnectionState.offline => (
          'Hors ligne',
          VoltColors.textSecondary,
          VoltColors.surfaceElevated,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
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
    final maxVal = (rawMax * 1.1) < (minVal + 1.0) ? (minVal + 1.0) : rawMax * 1.1;
    final span = maxVal - minVal;
    final stepX = size.width / (points.length - 1);

    final linePath = Path();
    final fillPath = Path();
    for (var i = 0; i < points.length; i++) {
      final x = i * stepX;
      final y = size.height - ((points[i] - minVal) / span * size.height);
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
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [VoltColors.amber28, Colors.transparent],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = VoltColors.accentAmber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);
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

  @override
  void paint(Canvas canvas, Size size) {
    const inset = 8.0;
    final outerRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(16),
    );
    canvas.drawRRect(outerRect, Paint()..color = VoltColors.windowFrame);

    final innerRect = Rect.fromLTWH(
      inset,
      inset,
      size.width - inset * 2,
      size.height - inset * 2,
    );
    final innerRRect =
        RRect.fromRectAndRadius(innerRect, const Radius.circular(10));
    canvas.drawRRect(
      innerRRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [VoltColors.windowSkyTop, VoltColors.windowFrame],
        ).createShader(innerRect),
    );

    final closedRatio = (1.0 - openRatio).clamp(0.0, 1.0);
    final bottomLimit = inset + innerRect.height * closedRatio;
    final slatHeight = innerRect.height / _slatCount;
    final maxSlatDrawH = slatHeight - 3.0;
    final slatPaint = Paint()..color = VoltColors.shutterSlat;

    for (var i = 0; i < _slatCount; i++) {
      final top = inset + i * slatHeight;
      if (top >= bottomLimit) break;
      final h = (bottomLimit - top).clamp(0.0, maxSlatDrawH);
      if (h > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(10, top, size.width - 20, h),
            const Radius.circular(3),
          ),
          slatPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_ShutterWindowPainter oldDelegate) =>
      oldDelegate.openRatio != openRatio;
}
