import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Monochrome OwnMind brand mark: a bold vertical-oval ring "O" with a rounded
/// tapered speech-pointer beak at the upper-left (~10:30 o'clock) and a crisp
/// offset shadow behind its right/bottom edge.
///
/// Automatically adapts foreground, shadow, and inner colors to the ambient
/// [Theme] brightness when explicit colors are omitted.
class OwnMindLogo extends StatelessWidget {
  const OwnMindLogo({
    super.key,
    this.size = 40,
    this.color,
    this.shadowColor,
    this.innerColor,
    this.showShadow = true,
  });

  final double size;
  final Color? color;
  final Color? shadowColor;
  final Color? innerColor;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolvedColor =
        color ?? (isDark ? const Color(0xFFF5F4F0) : const Color(0xFF0A0A0A));
    final resolvedShadow = shadowColor ??
        (isDark
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFFE6E5E1));

    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: OwnMindLogoPainter(
          color: resolvedColor,
          shadowColor: resolvedShadow,
          innerColor: innerColor,
          showShadow: showShadow,
        ),
      ),
    );
  }
}

/// Animated OwnMind brand mark featuring an elastic scale-in entrance, subtle
/// beak pop, and a gentle breathing pulse on scale and offset shadow.
class OwnMindAnimatedLogo extends StatefulWidget {
  const OwnMindAnimatedLogo({
    super.key,
    this.size = 96,
    this.duration = const Duration(milliseconds: 900),
    this.color,
    this.shadowColor,
    this.innerColor,
    this.showShadow = true,
    this.pulse = true,
  });

  final double size;
  final Duration duration;
  final Color? color;
  final Color? shadowColor;
  final Color? innerColor;
  final bool showShadow;
  final bool pulse;

  @override
  State<OwnMindAnimatedLogo> createState() => _OwnMindAnimatedLogoState();
}

class _OwnMindAnimatedLogoState extends State<OwnMindAnimatedLogo>
    with TickerProviderStateMixin {
  late final AnimationController _entryController;
  late final AnimationController _pulseController;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _opacityAnim;
  late final Animation<double> _beakAnim;
  late final Animation<double> _shadowAnim;

  @override
  void initState() {
    super.initState();
    _entryController = AnimationController(
      vsync: this,
      duration: widget.duration,
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );

    _scaleAnim = Tween<double>(begin: 0.58, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(0.0, 0.85, curve: Curves.easeOutBack),
      ),
    );
    _opacityAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(0.0, 0.45, curve: Curves.easeOutCubic),
      ),
    );
    _beakAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(0.28, 1.0, curve: Curves.elasticOut),
      ),
    );
    _shadowAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(0.22, 0.90, curve: Curves.easeOutCubic),
      ),
    );

    _entryController.forward();
    if (widget.pulse) {
      _pulseController.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant OwnMindAnimatedLogo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration != oldWidget.duration) {
      _entryController.duration = widget.duration;
    }
    if (widget.pulse != oldWidget.pulse) {
      if (widget.pulse) {
        _pulseController.repeat(reverse: true);
      } else {
        _pulseController.stop();
        _pulseController.value = 0.0;
      }
    }
  }

  @override
  void dispose() {
    _entryController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolvedColor = widget.color ??
        (isDark ? const Color(0xFFF5F4F0) : const Color(0xFF0A0A0A));
    final resolvedShadow = widget.shadowColor ??
        (isDark
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFFE6E5E1));

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: Listenable.merge([_entryController, _pulseController]),
        builder: (context, _) {
          final breath = widget.pulse
              ? Curves.easeInOutSine.transform(_pulseController.value)
              : 0.0;
          final scale = _scaleAnim.value * (1.0 + breath * 0.028);
          final shadowScale = _shadowAnim.value * (1.0 + breath * 0.24);
          final beakProgress = _beakAnim.value;

          return Opacity(
            opacity: _opacityAnim.value.clamp(0.0, 1.0),
            child: Transform.scale(
              scale: scale,
              child: CustomPaint(
                painter: OwnMindLogoPainter(
                  color: resolvedColor,
                  shadowColor: resolvedShadow,
                  innerColor: widget.innerColor,
                  showShadow: widget.showShadow,
                  beakExtension: beakProgress,
                  shadowOffsetFactor: shadowScale,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Custom vector painter for the OwnMind ring-and-beak monogram.
class OwnMindLogoPainter extends CustomPainter {
  const OwnMindLogoPainter({
    required this.color,
    required this.shadowColor,
    this.innerColor,
    this.showShadow = true,
    this.beakExtension = 1.0,
    this.shadowOffsetFactor = 1.0,
  });

  final Color color;
  final Color shadowColor;
  final Color? innerColor;
  final bool showShadow;

  /// Controls how far the upper-left beak extends (`0.0` retracted, `1.0` full,
  /// slightly > `1.0` for elastic overshoot).
  final double beakExtension;

  /// Multiplies the offset distance of the flat shadow behind the ring.
  final double shadowOffsetFactor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    if (s <= 0) return;

    // Normalized to outer ring width `w`.
    final w = s * 0.65;
    final cx = size.width * (showShadow ? 0.505 : 0.545);
    final cy = size.height * (showShadow ? 0.495 : 0.51);

    final rxOut = 0.500 * w;
    final ryOut = 0.555 * w;
    final rxIn = 0.228 * w;
    final ryIn = 0.283 * w;

    final outerRect = Rect.fromCenter(
      center: Offset(cx, cy),
      width: rxOut * 2,
      height: ryOut * 2,
    );
    final innerRect = Rect.fromCenter(
      center: Offset(cx, cy),
      width: rxIn * 2,
      height: ryIn * 2,
    );

    final outerOval = Path()..addOval(outerRect);
    final innerOval = Path()..addOval(innerRect);

    // Build rounded tapered speech-pointer beak at ~10:30 o'clock.
    final beakBase = Offset(cx - 0.240 * w, cy - 0.265 * w);
    final fullTip = Offset(cx - 0.635 * w, cy - 0.500 * w);
    final beakTip = Offset.lerp(beakBase, fullTip, beakExtension)!;
    final rBase = 0.128 * w;
    final rTip = 0.062 * w;
    final beakPath = _buildTaperedCapsule(beakBase, rBase, beakTip, rTip);

    // Draw crisp offset shadow strictly outside the foreground silhouette so
    // the ring center remains cleanly transparent on any surface.
    if (showShadow && shadowOffsetFactor > 0.001) {
      final sdx = 0.150 * w * shadowOffsetFactor;
      final sdy = 0.065 * w * shadowOffsetFactor;
      final shadowOval = Path()..addOval(outerRect.shift(Offset(sdx, sdy)));
      final shadowCrescent = Path.combine(
        PathOperation.difference,
        shadowOval,
        outerOval,
      );
      canvas.drawPath(
        shadowCrescent,
        Paint()
          ..color = shadowColor
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }

    // Optional solid counter fill inside the "O".
    if (innerColor != null) {
      canvas.drawPath(
        innerOval,
        Paint()
          ..color = innerColor!
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }

    // Foreground ring union beak minus inner hole.
    final fgOuter = beakExtension > 0.01
        ? Path.combine(PathOperation.union, outerOval, beakPath)
        : outerOval;
    final fgRing = Path.combine(PathOperation.difference, fgOuter, innerOval);

    canvas.drawPath(
      fgRing,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
  }

  /// Constructs a smooth tapered capsule connecting two circles with exact
  /// external tangents.
  Path _buildTaperedCapsule(
    Offset base,
    double rBase,
    Offset tip,
    double rTip,
  ) {
    final dx = tip.dx - base.dx;
    final dy = tip.dy - base.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist <= (rBase - rTip).abs() + 0.001) {
      return Path()..addOval(Rect.fromCircle(center: base, radius: rBase));
    }

    final ux = dx / dist;
    final uy = dy / dist;
    // Perpendicular unit vector.
    final nx = -uy;
    final ny = ux;

    final sinA = ((rBase - rTip) / dist).clamp(-1.0, 1.0);
    final cosA = math.sqrt(math.max(0.0, 1.0 - sinA * sinA));

    // Outward tangent normal vectors on each side.
    final n1x = cosA * nx + sinA * ux;
    final n1y = cosA * ny + sinA * uy;
    final n2x = -cosA * nx + sinA * ux;
    final n2y = -cosA * ny + sinA * uy;

    final b1 = Offset(base.dx + rBase * n1x, base.dy + rBase * n1y);
    final t1 = Offset(tip.dx + rTip * n1x, tip.dy + rTip * n1y);
    final b2 = Offset(base.dx + rBase * n2x, base.dy + rBase * n2y);

    final tipAngle1 = math.atan2(n1y, n1x);
    final tipAngle2 = math.atan2(n2y, n2x);
    final tipSweep = _positiveCCWSweep(tipAngle1, tipAngle2, forward: false);

    final baseAngle1 = math.atan2(n2y, n2x);
    final baseAngle2 = math.atan2(n1y, n1x);
    final baseSweep = _positiveCCWSweep(baseAngle1, baseAngle2, forward: false);

    return Path()
      ..moveTo(b1.dx, b1.dy)
      ..lineTo(t1.dx, t1.dy)
      ..arcTo(
        Rect.fromCircle(center: tip, radius: rTip),
        tipAngle1,
        tipSweep,
        false,
      )
      ..lineTo(b2.dx, b2.dy)
      ..arcTo(
        Rect.fromCircle(center: base, radius: rBase),
        baseAngle1,
        baseSweep,
        false,
      )
      ..close();
  }

  /// Computes the arc sweep angle around the exterior side of the capsule cap.
  double _positiveCCWSweep(double start, double end, {required bool forward}) {
    var diff = end - start;
    if (forward) {
      while (diff <= 0) {
        diff += math.pi * 2;
      }
      return diff;
    } else {
      while (diff >= 0) {
        diff -= math.pi * 2;
      }
      return diff;
    }
  }

  @override
  bool shouldRepaint(covariant OwnMindLogoPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.shadowColor != shadowColor ||
        oldDelegate.innerColor != innerColor ||
        oldDelegate.showShadow != showShadow ||
        oldDelegate.beakExtension != beakExtension ||
        oldDelegate.shadowOffsetFactor != shadowOffsetFactor;
  }
}
