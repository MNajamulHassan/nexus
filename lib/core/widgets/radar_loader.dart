import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// The C+ radar-pin logo with a live sweep, used wherever a game is loading.
/// Drawn from `assets/brand/logo_c_plus.svg` (160×160 units); with reduced
/// motion it shows the static logo.
class RadarLoader extends StatefulWidget {
  const RadarLoader({super.key, this.size = 112});

  final double size;

  @override
  State<RadarLoader> createState() => _RadarLoaderState();
}

class _RadarLoaderState extends State<RadarLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      label: 'Loading',
      child: SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = still ? null : _controller.value;
            // Two soft breaths per sweep turn.
            final scale = t == null
                ? 1.0
                : 1 + 0.03 * math.sin(t * 4 * math.pi);
            return Transform.scale(
              scale: scale,
              child: CustomPaint(painter: RadarLogoPainter(sweep: t)),
            );
          },
        ),
      ),
    );
  }
}

/// Paints the logo. [sweep] is the turn progress 0..1, or null for the
/// static logo pose (leading edge at -40°, as in the SVG).
class RadarLogoPainter extends CustomPainter {
  RadarLogoPainter({this.sweep});

  final double? sweep;

  static const _ink = NexusTheme.textPrimary;
  static const _mint = Color(0xFF2BC4A4);
  static const _center = Offset(80, 64);
  static const _wedge = 80 * math.pi / 180;
  static const _restAngle = -40 * math.pi / 180;

  // Blips as (polar angle, radius, dot radius); the first is the logo's own.
  static const _blips = [
    (-50 * math.pi / 180, 27.0, 6.0),
    (150 * math.pi / 180, 23.0, 4.0),
    (65 * math.pi / 180, 31.0, 3.5),
  ];

  static Path _pin() => Path()
    ..moveTo(80, 130)
    ..cubicTo(66, 108, 40, 92, 40, 64)
    ..arcToPoint(
      const Offset(120, 64),
      radius: const Radius.circular(40),
      largeArc: true,
    )
    ..cubicTo(120, 92, 94, 108, 80, 130)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 160, size.height / 160);
    final lead = sweep == null ? _restAngle : _restAngle + sweep! * 2 * math.pi;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..color = _ink;

    // Tile.
    final tile = RRect.fromLTRBR(
      1.5,
      1.5,
      158.5,
      158.5,
      const Radius.circular(32),
    );
    canvas.drawRRect(tile, Paint()..color = NexusTheme.brand);
    canvas.drawRRect(tile, stroke..strokeWidth = 3);

    // Pin body.
    final pin = _pin();
    canvas.drawPath(pin, Paint()..color = _mint);

    // Grid and rings.
    final grid = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = _ink.withValues(alpha: 0.45);
    canvas.drawLine(const Offset(40, 64), const Offset(120, 64), grid);
    canvas.drawLine(const Offset(80, 24), const Offset(80, 104), grid);
    stroke.strokeWidth = 2.5;
    canvas.drawCircle(_center, 30, stroke);
    canvas.drawCircle(_center, 17, stroke);

    // Sweep wedge, clipped to the pin's circle.
    canvas.save();
    canvas.clipPath(
      Path()..addOval(Rect.fromCircle(center: _center, radius: 40)),
    );
    canvas.translate(_center.dx, _center.dy);
    canvas.rotate(lead - _wedge);
    final r = Rect.fromCircle(center: Offset.zero, radius: 42);
    canvas.drawPath(
      Path()
        ..moveTo(0, 0)
        ..arcTo(r, 0, _wedge, false)
        ..close(),
      Paint()
        ..shader = SweepGradient(
          endAngle: _wedge,
          colors: [
            Colors.white.withValues(alpha: 0),
            Colors.white.withValues(alpha: 0.6),
          ],
        ).createShader(r),
    );
    canvas.restore();
    final tip = _center + Offset(math.cos(lead), math.sin(lead)) * 40;
    canvas.drawLine(
      _center,
      tip,
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    // Blips: lit when the sweep passes, gone by the time its trail fades.
    for (final (angle, dist, dot) in _blips) {
      final since = (lead - angle) % (2 * math.pi);
      final a = (1 - since / _wedge).clamp(0.0, 1.0);
      if (a == 0) continue;
      final p = _center + Offset(math.cos(angle), math.sin(angle)) * dist;
      canvas.drawCircle(
        p,
        dot,
        Paint()..color = NexusTheme.hider.withValues(alpha: a),
      );
      canvas.drawCircle(
        p,
        dot,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = _ink.withValues(alpha: a),
      );
    }

    // Pin outline on top, then the pointer.
    canvas.drawPath(pin, stroke..strokeWidth = 4);
    canvas.save();
    canvas.translate(_center.dx, _center.dy);
    canvas.rotate(40 * math.pi / 180);
    final arrow = Path()
      ..moveTo(0, -13)
      ..lineTo(10, 10)
      ..lineTo(0, 5)
      ..lineTo(-10, 10)
      ..close();
    canvas.drawPath(arrow, Paint()..color = NexusTheme.brand);
    canvas.drawPath(arrow, stroke..strokeWidth = 3);
    canvas.restore();
  }

  @override
  bool shouldRepaint(RadarLogoPainter old) => old.sweep != sweep;
}
