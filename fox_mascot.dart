import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Animated geometric Fox Mascot for Bebineem.
///
/// Renders crisp vector geometry on both Windows and Android without external
/// raster assets, featuring subtle ear motion, periodic eye blinks, and an
/// optional Discord-style orbiting glow ring during startup & updates.
class FoxMascot extends StatefulWidget {
  final double size;
  final bool animate;
  final bool showOrbitRing;

  const FoxMascot({
    super.key,
    this.size = 96,
    this.animate = true,
    this.showOrbitRing = false,
  });

  @override
  State<FoxMascot> createState() => _FoxMascotState();
}

class _FoxMascotState extends State<FoxMascot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );
    if (widget.animate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant FoxMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.animate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value;
        final floatY = widget.animate ? math.sin(t * 2 * math.pi) * 4.0 : 0.0;
        final earWiggle =
            widget.animate ? math.sin(t * 4 * math.pi) * 0.04 : 0.0;
        // Brief natural blink near the end of each cycle.
        final isBlinking = widget.animate && (t > 0.88 && t < 0.93);

        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.showOrbitRing)
                Transform.rotate(
                  angle: t * 2 * math.pi,
                  child: CustomPaint(
                    size: Size.square(widget.size),
                    painter: _OrbitRingPainter(),
                  ),
                ),
              Transform.translate(
                offset: Offset(0, floatY),
                child: CustomPaint(
                  size: Size.square(
                    widget.showOrbitRing ? widget.size * 0.72 : widget.size,
                  ),
                  painter: _FoxHeadPainter(
                    earWiggle: earWiggle,
                    isBlinking: isBlinking,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.032
      ..strokeCap = StrokeCap.round
      ..shader = const SweepGradient(
        colors: [
          Color(0x00FF6B2B),
          AppTheme.primary,
          AppTheme.primarySoft,
          Color(0x00FF9F43),
        ],
      ).createShader(rect);

    canvas.drawArc(
      rect.deflate(size.width * 0.04),
      0,
      math.pi * 1.45,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _FoxHeadPainter extends CustomPainter {
  final double earWiggle;
  final bool isBlinking;

  _FoxHeadPainter({
    required this.earWiggle,
    required this.isBlinking,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final orangePaint = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFFFF7A33), Color(0xFFE84C1E)],
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
      ).createShader(Offset.zero & size);

    final darkEarPaint = Paint()..color = const Color(0xFF2B1B1E);
    final creamPaint = Paint()..color = const Color(0xFFFFF5EB);
    final nosePaint = Paint()..color = const Color(0xFF171923);

    // Left ear
    final leftEar = Path()
      ..moveTo(w * 0.16, h * 0.44)
      ..lineTo(w * (0.12 - earWiggle), h * 0.10)
      ..lineTo(w * 0.42, h * 0.28)
      ..close();
    canvas.drawPath(leftEar, orangePaint);

    final leftInnerEar = Path()
      ..moveTo(w * 0.21, h * 0.37)
      ..lineTo(w * (0.18 - earWiggle * 0.7), h * 0.18)
      ..lineTo(w * 0.35, h * 0.29)
      ..close();
    canvas.drawPath(leftInnerEar, darkEarPaint);

    // Right ear
    final rightEar = Path()
      ..moveTo(w * 0.84, h * 0.44)
      ..lineTo(w * (0.88 + earWiggle), h * 0.10)
      ..lineTo(w * 0.58, h * 0.28)
      ..close();
    canvas.drawPath(rightEar, orangePaint);

    final rightInnerEar = Path()
      ..moveTo(w * 0.79, h * 0.37)
      ..lineTo(w * (0.82 + earWiggle * 0.7), h * 0.18)
      ..lineTo(w * 0.65, h * 0.29)
      ..close();
    canvas.drawPath(rightInnerEar, darkEarPaint);

    // Main geometric fox face
    final head = Path()
      ..moveTo(w * 0.14, h * 0.46)
      ..quadraticBezierTo(w * 0.50, h * 0.18, w * 0.86, h * 0.46)
      ..lineTo(w * 0.82, h * 0.68)
      ..lineTo(w * 0.50, h * 0.90)
      ..lineTo(w * 0.18, h * 0.68)
      ..close();
    canvas.drawPath(head, orangePaint);

    // White/cream cheeks
    final leftCheek = Path()
      ..moveTo(w * 0.18, h * 0.68)
      ..lineTo(w * 0.36, h * 0.60)
      ..lineTo(w * 0.50, h * 0.90)
      ..close();
    canvas.drawPath(leftCheek, creamPaint);

    final rightCheek = Path()
      ..moveTo(w * 0.82, h * 0.68)
      ..lineTo(w * 0.64, h * 0.60)
      ..lineTo(w * 0.50, h * 0.90)
      ..close();
    canvas.drawPath(rightCheek, creamPaint);

    // Eyes
    if (isBlinking) {
      final blinkPaint = Paint()
        ..color = nosePaint.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.045
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(w * 0.30, h * 0.55),
        Offset(w * 0.40, h * 0.55),
        blinkPaint,
      );
      canvas.drawLine(
        Offset(w * 0.60, h * 0.55),
        Offset(w * 0.70, h * 0.55),
        blinkPaint,
      );
    } else {
      final eyeRadius = w * 0.052;
      canvas.drawCircle(Offset(w * 0.35, h * 0.54), eyeRadius, nosePaint);
      canvas.drawCircle(Offset(w * 0.65, h * 0.54), eyeRadius, nosePaint);

      // Cute eye shine
      final shinePaint = Paint()..color = Colors.white;
      canvas.drawCircle(
        Offset(w * 0.365, h * 0.525),
        eyeRadius * 0.34,
        shinePaint,
      );
      canvas.drawCircle(
        Offset(w * 0.665, h * 0.525),
        eyeRadius * 0.34,
        shinePaint,
      );
    }

    // Nose triangle
    final nose = Path()
      ..moveTo(w * 0.44, h * 0.77)
      ..lineTo(w * 0.56, h * 0.77)
      ..lineTo(w * 0.50, h * 0.85)
      ..close();
    canvas.drawPath(nose, nosePaint);
  }

  @override
  bool shouldRepaint(covariant _FoxHeadPainter oldDelegate) {
    return oldDelegate.earWiggle != earWiggle ||
        oldDelegate.isBlinking != isBlinking;
  }
}
