import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Expressive moods supported by [OwnMindFace] and [OwnMindThinkingIndicator].
enum OwnMindFaceMood {
  idle,
  thinking,
  loading,
  streaming,
  happy,
  error,
  sleepy,
  curious,
}

/// Visual face family inspired by the OwnMind monochrome reference sheets.
enum OwnMindFacePack {
  /// Rounded pill-framed robot eyes with brows and geometric glyphs.
  capsule,

  /// Frameless minimalist kawaii dot-eyes and expressive mouths.
  minimal,

  /// Smoothly alternates between [capsule] and [minimal] expressions.
  mixed,
}

/// The four monochrome ambient motion motifs paired with thinking states.
enum OwnMindThinkingStyle {
  /// Rotating sphere composed of perspective-curved latitude bands.
  latitudeOrb,

  /// Circle-clipped vertical bars with a sweeping sine wave of bright dots.
  sineBars,

  /// Circle-clipped horizontal scanline bars with staggered sweeping segments.
  matrixSweep,

  /// Circle-clipped vertical pulse bars with a sleek orbiting comet arc.
  orbitPulse,
}

/// Controls whether thinking/loading/status indicators show the animated
/// [OwnMindFace] or the geometric [OwnMindOrbitIcon] — strictly one at a time.
enum OwnMindIndicatorMode {
  face,
  orb,
}

/// Animated monochrome face widget rendered at 60 fps via [CustomPainter].
class OwnMindFace extends StatefulWidget {
  const OwnMindFace({
    super.key,
    this.size = 36,
    this.mood = OwnMindFaceMood.idle,
    this.pack = OwnMindFacePack.capsule,
    this.color,
    this.backgroundColor,
    this.borderColor,
    this.animate = true,
  });

  /// Vertical height of the face. Capsule width scales proportionally (~1.62x);
  /// minimal width scales proportionally (~1.28x).
  final double size;
  final OwnMindFaceMood mood;
  final OwnMindFacePack pack;
  final Color? color;
  final Color? backgroundColor;
  final Color? borderColor;
  final bool animate;

  @override
  State<OwnMindFace> createState() => _OwnMindFaceState();
}

class _OwnMindFaceState extends State<OwnMindFace>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 6400),
    );
    if (widget.animate) {
      _controller.repeat();
    } else {
      _controller.value = 0.22;
    }
  }

  @override
  void didUpdateWidget(covariant OwnMindFace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      if (widget.animate) {
        _controller.repeat();
      } else {
        _controller.stop();
        _controller.value = 0.22;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = widget.color ??
        (isDark ? const Color(0xFFF5F4F0) : const Color(0xFF0A0A0A));
    final bg = widget.backgroundColor ??
        (isDark ? const Color(0xFF14161A) : const Color(0xFFFFFFFF));
    final border = widget.borderColor ??
        (isDark
            ? const Color(0xFFF5F4F0).withValues(alpha: 0.72)
            : const Color(0xFF0A0A0A));

    final aspectWidth = widget.pack == OwnMindFacePack.minimal ? 1.28 : 1.62;
    final width = widget.size * aspectWidth;
    final height = widget.size;

    return SizedBox(
      width: width,
      height: height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _OwnMindFacePainter(
              t: _controller.value,
              mood: widget.mood,
              pack: widget.pack,
              color: ink,
              backgroundColor: bg,
              borderColor: border,
              animate: widget.animate,
            ),
          );
        },
      ),
    );
  }
}

class _OwnMindFacePainter extends CustomPainter {
  const _OwnMindFacePainter({
    required this.t,
    required this.mood,
    required this.pack,
    required this.color,
    required this.backgroundColor,
    required this.borderColor,
    required this.animate,
  });

  final double t;
  final OwnMindFaceMood mood;
  final OwnMindFacePack pack;
  final Color color;
  final Color backgroundColor;
  final Color borderColor;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    if (pack == OwnMindFacePack.mixed) {
      // Smoothly cross-swap between capsule (first half) and minimal (second half).
      final showMinimal = t >= 0.5;
      final localT = ((t % 0.5) * 2.0);
      // Subtle pop transition at boundaries (0.0 -> 0.08 and 0.92 -> 1.0).
      var scale = 1.0;
      if (animate) {
        if (localT < 0.07) {
          scale = 0.86 + 0.14 * Curves.easeOutBack.transform(localT / 0.07);
        } else if (localT > 0.93) {
          scale = 0.86 + 0.14 * Curves.easeIn.transform((1.0 - localT) / 0.07);
        }
      }
      canvas.save();
      canvas.translate(size.width / 2, size.height / 2);
      canvas.scale(scale, scale);
      canvas.translate(-size.width / 2, -size.height / 2);
      if (showMinimal) {
        _paintMinimal(canvas, size, t);
      } else {
        _paintCapsule(canvas, size, t);
      }
      canvas.restore();
      return;
    }

    if (pack == OwnMindFacePack.minimal) {
      _paintMinimal(canvas, size, t);
    } else {
      _paintCapsule(canvas, size, t);
    }
  }

  /// Natural double-blink envelope returning 1.0 (open) down to 0.08 (closed).
  double _blinkFactor(double phase) {
    if (!animate) return 1.0;
    double dip(double p, double center, double halfWidth) {
      final d = (p - center).abs();
      if (d >= halfWidth) return 1.0;
      final x = d / halfWidth;
      return 0.08 + 0.92 * (x * x);
    }

    final b1 = dip(phase, 0.24, 0.026);
    final b2 = dip(phase, 0.68, 0.024);
    final b3 = dip(phase, 0.74, 0.020);
    return math.min(b1, math.min(b2, b3));
  }

  // ── Capsule Robot Faces (Ref #2: 12 monochrome rounded-pill expressions) ──

  void _paintCapsule(Canvas canvas, Size size, double phase) {
    final h = size.height;
    final w = size.width;
    final strokeW = math.max(1.2, h * 0.042);

    final rect = Rect.fromLTWH(
      strokeW * 0.6,
      strokeW * 0.6,
      w - strokeW * 1.2,
      h - strokeW * 1.2,
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(rect.height * 0.45),
    );

    // Fill + crisp monochrome pill border.
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = backgroundColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..isAntiAlias = true,
    );

    canvas.save();
    canvas.clipRRect(rrect.deflate(strokeW * 0.6));

    final cx = w / 2;
    final cy = h / 2;
    final eyeSpread = w * 0.235;
    final tau = math.pi * 2;
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final linePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, h * 0.095)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    switch (mood) {
      case OwnMindFaceMood.idle:
        // Alternates between chunky rounded squares (#9) with blinking/glances
        // and calm relaxed closed arcs (#1).
        final inRelaxedArc = animate && phase >= 0.80 && phase < 0.94;
        if (inRelaxedArc) {
          final dy = math.sin(phase * tau * 2) * h * 0.018;
          _drawCapsuleArcEye(
            canvas,
            Offset(cx - eyeSpread, cy - h * 0.03 + dy),
            h * 0.26,
            h * 0.11,
            smileUp: false,
            paint: linePaint,
            tilt: 0.16,
          );
          _drawCapsuleArcEye(
            canvas,
            Offset(cx + eyeSpread, cy - h * 0.03 + dy),
            h * 0.26,
            h * 0.11,
            smileUp: false,
            paint: linePaint,
            tilt: -0.16,
          );
        } else {
          final glanceX = animate ? math.sin(phase * tau * 2) * w * 0.045 : 0.0;
          final glanceY = animate ? math.cos(phase * tau) * h * 0.025 : 0.0;
          final blink = _blinkFactor(phase);
          final eyeW = h * 0.23;
          final eyeH = h * 0.30 * blink;
          for (final dir in const [-1.0, 1.0]) {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(
                  center: Offset(cx + dir * eyeSpread + glanceX, cy + glanceY),
                  width: eyeW,
                  height: math.max(strokeW * 1.4, eyeH),
                ),
                Radius.circular(math.min(eyeW, math.max(strokeW * 1.4, eyeH)) * 0.34),
              ),
              fillPaint,
            );
          }
        }
        break;

      case OwnMindFaceMood.thinking:
        // Alternates between #5 skeptical asymmetrical brows and #3 wink-glare.
        final useWink = animate && phase >= 0.50;
        final scanX = animate ? math.sin(phase * tau * 2) * w * 0.055 : 0.0;
        final breathY = animate ? math.sin(phase * tau * 4) * h * 0.018 : 0.0;
        if (!useWink) {
          // Ref #5: Left flat squinting half-block + right taller block + slanted brows.
          final lx = cx - eyeSpread + scanX;
          final rx = cx + eyeSpread + scanX;
          final browPaint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.5, h * 0.072)
            ..strokeCap = StrokeCap.round
            ..isAntiAlias = true;

          // Left half-block eye.
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(lx, cy + h * 0.05 + breathY),
                width: h * 0.24,
                height: h * 0.14,
              ),
              Radius.circular(h * 0.04),
            ),
            fillPaint,
          );
          // Right taller block eye.
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(rx, cy + h * 0.02 + breathY),
                width: h * 0.24,
                height: h * 0.26,
              ),
              Radius.circular(h * 0.05),
            ),
            fillPaint,
          );
          // Asymmetric slanted eyebrows.
          canvas.drawLine(
            Offset(lx - h * 0.20, cy - h * 0.02 + breathY),
            Offset(lx + h * 0.14, cy - h * 0.11 + breathY),
            browPaint,
          );
          canvas.drawLine(
            Offset(rx - h * 0.14, cy - h * 0.13 + breathY),
            Offset(rx + h * 0.21, cy - h * 0.21 + breathY),
            browPaint,
          );
        } else {
          // Ref #3: Left tilted thin pill slit + right chunky rounded square.
          final lx = cx - eyeSpread + scanX;
          final rx = cx + eyeSpread + scanX;
          canvas.save();
          canvas.translate(lx, cy + breathY);
          canvas.rotate(0.28 + (animate ? math.sin(phase * tau * 3) * 0.07 : 0));
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset.zero,
                width: h * 0.30,
                height: h * 0.11,
              ),
              Radius.circular(h * 0.055),
            ),
            fillPaint,
          );
          canvas.restore();
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(rx, cy + breathY),
                width: h * 0.27,
                height: h * 0.28,
              ),
              Radius.circular(h * 0.08),
            ),
            fillPaint,
          );
        }
        break;

      case OwnMindFaceMood.loading:
        // Ref #11: Baymax calm `●──●` with subtle pulse & horizontal sway.
        final sway = animate ? math.sin(phase * tau * 2) * w * 0.032 : 0.0;
        final blink = _blinkFactor(phase);
        final dotR = h * 0.115 * (0.38 + 0.62 * blink);
        final lx = cx - eyeSpread + sway;
        final rx = cx + eyeSpread + sway;
        final bridgePaint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.2, h * 0.045)
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true;
        canvas.drawLine(Offset(lx, cy), Offset(rx, cy), bridgePaint);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(lx, cy),
            width: h * 0.23,
            height: dotR * 2,
          ),
          fillPaint,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(rx, cy),
            width: h * 0.23,
            height: dotR * 2,
          ),
          fillPaint,
        );
        break;

      case OwnMindFaceMood.streaming:
        // Alternates energetic Ref #6 tall pills pulsing in rhythm with Ref #12 `> <`.
        final excitedPhase = animate && phase >= 0.45 && phase < 0.72;
        if (excitedPhase) {
          final bounce = math.sin(phase * tau * 8) * h * 0.025;
          final s = h * 0.16;
          final chevPaint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.6, h * 0.088)
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..isAntiAlias = true;
          // Left `>`
          final lp = Path()
            ..moveTo(cx - eyeSpread - s * 0.65, cy - s * 0.8 + bounce)
            ..lineTo(cx - eyeSpread + s * 0.75, cy + bounce)
            ..lineTo(cx - eyeSpread - s * 0.65, cy + s * 0.8 + bounce);
          // Right `<`
          final rp = Path()
            ..moveTo(cx + eyeSpread + s * 0.65, cy - s * 0.8 + bounce)
            ..lineTo(cx + eyeSpread - s * 0.75, cy + bounce)
            ..lineTo(cx + eyeSpread + s * 0.65, cy + s * 0.8 + bounce);
          canvas.drawPath(lp, chevPaint);
          canvas.drawPath(rp, chevPaint);
        } else {
          // Tall capsule eyes bouncing sequentially as tokens stream.
          final p1 = animate ? math.sin(phase * tau * 8) : 0.0;
          final p2 = animate ? math.sin(phase * tau * 8 + 0.9) : 0.0;
          final lH = h * (0.42 + 0.08 * p1);
          final rH = h * (0.42 + 0.08 * p2);
          final pillW = h * 0.115;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(cx - eyeSpread, cy + p1 * h * 0.022),
                width: pillW,
                height: lH,
              ),
              Radius.circular(pillW * 0.5),
            ),
            fillPaint,
          );
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(cx + eyeSpread, cy + p2 * h * 0.022),
                width: pillW,
                height: rH,
              ),
              Radius.circular(pillW * 0.5),
            ),
            fillPaint,
          );
        }
        break;

      case OwnMindFaceMood.happy:
        // Ref #7: Joyful upward curved arcs `⌒ ⌒` with cheerful bounce.
        final bounce = animate ? -math.sin(phase * tau * 4).abs() * h * 0.045 : 0.0;
        _drawCapsuleArcEye(
          canvas,
          Offset(cx - eyeSpread, cy - h * 0.04 + bounce),
          h * 0.28,
          h * 0.16,
          smileUp: true,
          paint: linePaint,
        );
        _drawCapsuleArcEye(
          canvas,
          Offset(cx + eyeSpread, cy - h * 0.04 + bounce),
          h * 0.28,
          h * 0.16,
          smileUp: true,
          paint: linePaint,
        );
        break;

      case OwnMindFaceMood.error:
        // Ref #10: Bold rounded `X X` crosses with subtle shiver.
        final shake = animate
            ? math.sin(phase * tau * 10) *
                math.max(0.0, math.sin(phase * tau * 2)) *
                w *
                0.032
            : 0.0;
        final arm = h * 0.155;
        final xPaint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.6, h * 0.095)
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true;
        for (final dir in const [-1.0, 1.0]) {
          final ex = cx + dir * eyeSpread + shake;
          canvas.drawLine(
            Offset(ex - arm, cy - arm),
            Offset(ex + arm, cy + arm),
            xPaint,
          );
          canvas.drawLine(
            Offset(ex + arm, cy - arm),
            Offset(ex - arm, cy + arm),
            xPaint,
          );
        }
        break;

      case OwnMindFaceMood.sleepy:
        // Alternates between Ref #8 closed low `u u` arcs and Ref #4 heavy lids.
        final breath = animate ? math.sin(phase * tau * 2) * h * 0.038 : 0.0;
        final heavyLid = animate && phase >= 0.56;
        if (!heavyLid) {
          _drawCapsuleArcEye(
            canvas,
            Offset(cx - eyeSpread, cy + h * 0.08 + breath),
            h * 0.26,
            h * 0.13,
            smileUp: false,
            paint: linePaint,
          );
          _drawCapsuleArcEye(
            canvas,
            Offset(cx + eyeSpread, cy + h * 0.08 + breath),
            h * 0.26,
            h * 0.13,
            smileUp: false,
            paint: linePaint,
          );
        } else {
          // Ref #4: Heavy-lidded rectangular blocks with upward outer lash curl.
          final lashPaint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.4, h * 0.068)
            ..strokeCap = StrokeCap.round
            ..isAntiAlias = true;
          for (final dir in const [-1.0, 1.0]) {
            final ex = cx + dir * eyeSpread;
            final ey = cy + h * 0.05 + breath * 0.6;
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(
                  center: Offset(ex, ey),
                  width: h * 0.24,
                  height: h * 0.16,
                ),
                Radius.circular(h * 0.045),
              ),
              fillPaint,
            );
            final lash = Path()
              ..moveTo(ex - dir * h * 0.11, ey - h * 0.08)
              ..quadraticBezierTo(
                ex + dir * h * 0.08,
                ey - h * 0.05,
                ex + dir * h * 0.22,
                ey - h * 0.20,
              );
            canvas.drawPath(lash, lashPaint);
          }
        }
        break;

      case OwnMindFaceMood.curious:
        // Ref #2: Vertical pill eyes with raised arched eyebrows tilting gently.
        final tilt = animate ? math.sin(phase * tau * 2) * h * 0.045 : 0.0;
        final blink = _blinkFactor(phase);
        final lookX = animate ? math.sin(phase * tau) * w * 0.04 : 0.0;
        final pillW = h * 0.115;
        final pillH = h * 0.34 * blink;
        final browPaint = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.4, h * 0.065)
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true;
        for (final dir in const [-1.0, 1.0]) {
          final ex = cx + dir * eyeSpread + lookX;
          final ey = cy + h * 0.08;
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset(ex, ey),
                width: pillW,
                height: math.max(strokeW * 1.4, pillH),
              ),
              Radius.circular(pillW * 0.5),
            ),
            fillPaint,
          );
          final browRaise = dir < 0 ? tilt : -tilt * 0.6;
          final brow = Path()
            ..moveTo(ex - h * 0.11, ey - h * 0.31 - browRaise)
            ..quadraticBezierTo(
              ex,
              ey - h * 0.42 - browRaise,
              ex + h * 0.11,
              ey - h * 0.31 - browRaise,
            );
          canvas.drawPath(brow, browPaint);
        }
        break;
    }

    canvas.restore();
  }

  void _drawCapsuleArcEye(
    Canvas canvas,
    Offset center,
    double spanW,
    double arcH, {
    required bool smileUp,
    required Paint paint,
    double tilt = 0.0,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (tilt != 0.0) canvas.rotate(tilt);
    final path = Path()
      ..moveTo(-spanW / 2, smileUp ? arcH * 0.4 : -arcH * 0.4)
      ..quadraticBezierTo(
        0,
        smileUp ? -arcH * 1.2 : arcH * 1.2,
        spanW / 2,
        smileUp ? arcH * 0.4 : -arcH * 0.4,
      );
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  // ── Minimal Kawaii Dot-Eye & Mouth Faces (Ref #3) ─────────────────────────

  void _paintMinimal(Canvas canvas, Size size, double phase) {
    final h = size.height;
    final w = size.width;
    final cx = w / 2;
    final cy = h / 2;
    final tau = math.pi * 2;
    final strokeW = math.max(1.5, h * 0.072);
    final eyeSpread = w * 0.30;
    final eyeY = cy - h * 0.10;
    final mouthY = cy + h * 0.12;
    final dotR = math.max(1.6, h * 0.078);

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    void drawDotEyes(double blink, double dx, double dy) {
      for (final dir in const [-1.0, 1.0]) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx + dir * eyeSpread + dx, eyeY + dy),
            width: dotR * 2,
            height: math.max(strokeW * 0.8, dotR * 2 * blink),
          ),
          fillPaint,
        );
      }
    }

    switch (mood) {
      case OwnMindFaceMood.idle:
        final dx = animate ? math.sin(phase * tau * 2) * w * 0.032 : 0.0;
        drawDotEyes(_blinkFactor(phase), dx, 0);
        final smile = Path()
          ..moveTo(cx - h * 0.14 + dx * 0.6, mouthY - h * 0.03)
          ..quadraticBezierTo(
            cx + dx * 0.6,
            mouthY + h * 0.16,
            cx + h * 0.14 + dx * 0.6,
            mouthY - h * 0.03,
          );
        canvas.drawPath(smile, strokePaint);
        break;

      case OwnMindFaceMood.thinking:
        // Dot eyes glancing side-to-side + animated wavy kawaii mouth `～`.
        final dx = animate ? math.sin(phase * tau * 2) * w * 0.05 : 0.0;
        drawDotEyes(_blinkFactor(phase), dx, -h * 0.02);
        final waveShift = animate ? phase * tau * 4 : 0.0;
        final wave = Path();
        const steps = 16;
        final span = h * 0.38;
        for (var i = 0; i <= steps; i++) {
          final frac = i / steps;
          final x = cx - span / 2 + frac * span;
          final y = mouthY +
              math.sin(frac * math.pi * 2.5 + waveShift) * h * 0.055;
          if (i == 0) {
            wave.moveTo(x, y);
          } else {
            wave.lineTo(x, y);
          }
        }
        canvas.drawPath(wave, strokePaint);
        break;

      case OwnMindFaceMood.loading:
        // Soft dot eyes + breathing oval `o` mouth.
        final breath = animate ? 0.72 + 0.28 * math.sin(phase * tau * 4) : 1.0;
        final dx = animate ? math.sin(phase * tau * 2) * w * 0.028 : 0.0;
        drawDotEyes(_blinkFactor(phase), dx, 0);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx + dx * 0.5, mouthY + h * 0.04),
            width: h * 0.18,
            height: h * 0.22 * breath,
          ),
          strokePaint,
        );
        break;

      case OwnMindFaceMood.streaming:
        // Lively speaking `D` mouth oscillating syllable rhythm.
        final talk =
            animate ? (0.45 + 0.55 * math.sin(phase * tau * 9).abs()) : 0.85;
        final bob = animate ? math.sin(phase * tau * 4.5) * h * 0.025 : 0.0;
        drawDotEyes(1.0, 0, bob);
        final mw = h * 0.32;
        final mh = h * 0.26 * talk;
        final mouthRect = Rect.fromLTWH(cx - mw / 2, mouthY - h * 0.06 + bob, mw, mh);
        final mouthPath = Path()
          ..moveTo(mouthRect.left, mouthRect.top)
          ..lineTo(mouthRect.right, mouthRect.top)
          ..arcToPoint(
            Offset(mouthRect.left, mouthRect.top),
            radius: Radius.elliptical(mw / 2, math.max(1.0, mh)),
          )
          ..close();
        canvas.drawPath(mouthPath, fillPaint);
        // Cute inner tongue highlight cut if tall enough.
        if (mh > h * 0.11) {
          canvas.drawArc(
            Rect.fromCenter(
              center: Offset(cx, mouthRect.bottom - mh * 0.12),
              width: mw * 0.55,
              height: mh * 0.45,
            ),
            math.pi,
            math.pi,
            false,
            Paint()
              ..color = backgroundColor
              ..style = PaintingStyle.fill
              ..isAntiAlias = true,
          );
        }
        break;

      case OwnMindFaceMood.happy:
        // Joyful arched eyes `⌒ ⌒` + cute cat mouth `ω`.
        final bounce = animate ? -math.sin(phase * tau * 4).abs() * h * 0.04 : 0.0;
        for (final dir in const [-1.0, 1.0]) {
          final ex = cx + dir * eyeSpread;
          final arc = Path()
            ..moveTo(ex - h * 0.11, eyeY + h * 0.04 + bounce)
            ..quadraticBezierTo(
              ex,
              eyeY - h * 0.14 + bounce,
              ex + h * 0.11,
              eyeY + h * 0.04 + bounce,
            );
          canvas.drawPath(arc, strokePaint);
        }
        final wMouth = Path()
          ..moveTo(cx - h * 0.16, mouthY - h * 0.03 + bounce)
          ..quadraticBezierTo(
            cx - h * 0.08,
            mouthY + h * 0.13 + bounce,
            cx,
            mouthY - h * 0.01 + bounce,
          )
          ..quadraticBezierTo(
            cx + h * 0.08,
            mouthY + h * 0.13 + bounce,
            cx + h * 0.16,
            mouthY - h * 0.03 + bounce,
          );
        canvas.drawPath(wMouth, strokePaint);
        break;

      case OwnMindFaceMood.error:
        // Crossed/sad eyes + downturned frown `︵`.
        final shake = animate
            ? math.sin(phase * tau * 10) *
                math.max(0.0, math.sin(phase * tau * 2)) *
                w *
                0.028
            : 0.0;
        final arm = h * 0.085;
        for (final dir in const [-1.0, 1.0]) {
          final ex = cx + dir * eyeSpread + shake;
          canvas.drawLine(
            Offset(ex - arm, eyeY - arm),
            Offset(ex + arm, eyeY + arm),
            strokePaint,
          );
          canvas.drawLine(
            Offset(ex + arm, eyeY - arm),
            Offset(ex - arm, eyeY + arm),
            strokePaint,
          );
        }
        final frown = Path()
          ..moveTo(cx - h * 0.18 + shake, mouthY + h * 0.10)
          ..quadraticBezierTo(
            cx + shake,
            mouthY - h * 0.12,
            cx + h * 0.18 + shake,
            mouthY + h * 0.10,
          );
        canvas.drawPath(frown, strokePaint);
        break;

      case OwnMindFaceMood.sleepy:
        // Closed `∪ ∪` eyes + slow breathing sleepy `o` mouth.
        final breath = animate ? math.sin(phase * tau * 2) : 0.0;
        final dy = breath * h * 0.03;
        for (final dir in const [-1.0, 1.0]) {
          final ex = cx + dir * eyeSpread;
          final u = Path()
            ..moveTo(ex - h * 0.12, eyeY - h * 0.05 + dy)
            ..quadraticBezierTo(
              ex,
              eyeY + h * 0.14 + dy,
              ex + h * 0.12,
              eyeY - h * 0.05 + dy,
            );
          canvas.drawPath(u, strokePaint);
        }
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx, mouthY + h * 0.05 + dy * 0.8),
            width: h * 0.13,
            height: h * (0.14 + 0.06 * breath.abs()),
          ),
          strokePaint,
        );
        break;

      case OwnMindFaceMood.curious:
        // Subtle head tilt + wide dot eyes + offset tiny `o` mouth.
        final tilt = animate ? math.sin(phase * tau * 2) * 0.09 : 0.06;
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(tilt);
        canvas.translate(-cx, -cy);
        drawDotEyes(_blinkFactor(phase), 0, -h * 0.02);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(cx + h * 0.08, mouthY + h * 0.04),
            width: h * 0.15,
            height: h * 0.18,
          ),
          strokePaint,
        );
        canvas.restore();
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _OwnMindFacePainter oldDelegate) {
    return oldDelegate.t != t ||
        oldDelegate.mood != mood ||
        oldDelegate.pack != pack ||
        oldDelegate.color != color ||
        oldDelegate.backgroundColor != backgroundColor ||
        oldDelegate.borderColor != borderColor ||
        oldDelegate.animate != animate;
  }
}

/// Standalone animated monochrome geometric icon reproducing the 4 reference
/// thinking motifs (`latitudeOrb`, `sineBars`, `matrixSweep`, `orbitPulse`).
class OwnMindOrbitIcon extends StatefulWidget {
  const OwnMindOrbitIcon({
    super.key,
    required this.style,
    this.size = 28,
    this.color,
    this.animate = true,
  });

  final OwnMindThinkingStyle style;
  final double size;
  final Color? color;
  final bool animate;

  @override
  State<OwnMindOrbitIcon> createState() => _OwnMindOrbitIconState();
}

class _OwnMindOrbitIconState extends State<OwnMindOrbitIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    if (widget.animate) {
      _controller.repeat();
    } else {
      _controller.value = 0.25;
    }
  }

  @override
  void didUpdateWidget(covariant OwnMindOrbitIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animate != oldWidget.animate) {
      if (widget.animate) {
        _controller.repeat();
      } else {
        _controller.stop();
        _controller.value = 0.25;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = widget.color ??
        (isDark ? const Color(0xFFF5F4F0) : const Color(0xFF0A0A0A));

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _OwnMindOrbitPainter(
              style: widget.style,
              t: _controller.value,
              color: ink,
            ),
          );
        },
      ),
    );
  }
}

class _OwnMindOrbitPainter extends CustomPainter {
  const _OwnMindOrbitPainter({
    required this.style,
    required this.t,
    required this.color,
  });

  final OwnMindThinkingStyle style;
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    if (s <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final radius = s * 0.46;

    switch (style) {
      case OwnMindThinkingStyle.latitudeOrb:
        _paintLatitudeOrb(canvas, center, radius);
        break;
      case OwnMindThinkingStyle.sineBars:
        _paintSineBars(canvas, center, radius);
        break;
      case OwnMindThinkingStyle.matrixSweep:
        _paintMatrixSweep(canvas, center, radius);
        break;
      case OwnMindThinkingStyle.orbitPulse:
        _paintOrbitPulse(canvas, center, radius);
        break;
    }
  }

  /// Variant 1: 3D spinning orb made of curved horizontal latitude bands.
  void _paintLatitudeOrb(Canvas canvas, Offset center, double radius) {
    final circlePath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    canvas.save();
    canvas.clipPath(circlePath);

    // Faint inner globe sheen.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = color.withValues(alpha: 0.14)
        ..style = PaintingStyle.fill,
    );

    const bandCount = 6;
    for (var i = 0; i < bandCount; i++) {
      // Latitude cycles smoothly from south pole (-pi/2) to north pole (+pi/2).
      final u = (i / bandCount + t) % 1.0;
      final lat = (u - 0.5) * math.pi;
      final yOffset = math.sin(lat) * radius * 1.02;
      final depth = math.cos(lat).clamp(0.0, 1.0);
      final bandThickness = radius * (0.06 + 0.14 * depth);
      final curveBow = radius * 0.36 * math.sin(lat);
      final halfSpan = radius * 1.15;

      // Upper & lower curved edges create authentic spherical band perspective.
      final path = Path()
        ..moveTo(center.dx - halfSpan, center.dy + yOffset - bandThickness / 2)
        ..quadraticBezierTo(
          center.dx,
          center.dy + yOffset - bandThickness / 2 + curveBow,
          center.dx + halfSpan,
          center.dy + yOffset - bandThickness / 2,
        )
        ..lineTo(center.dx + halfSpan, center.dy + yOffset + bandThickness / 2)
        ..quadraticBezierTo(
          center.dx,
          center.dy + yOffset + bandThickness / 2 + curveBow,
          center.dx - halfSpan,
          center.dy + yOffset + bandThickness / 2,
        )
        ..close();

      // Bright near the equator / front, fading smoothly toward poles.
      final alpha = (0.28 + 0.72 * math.pow(depth, 0.75)).clamp(0.0, 1.0);
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: alpha)
          ..style = PaintingStyle.fill
          ..isAntiAlias = true,
      );
    }

    canvas.restore();
  }

  /// Variant 2: Circle-clipped vertical bars with a sweeping sine wave of dots.
  void _paintSineBars(Canvas canvas, Offset center, double radius) {
    final circlePath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    canvas.save();
    canvas.clipPath(circlePath);

    const barCount = 11;
    final barGap = (radius * 2) / barCount;
    final barW = math.max(1.0, barGap * 0.36);

    final basePaint = Paint()
      ..color = color.withValues(alpha: 0.24)
      ..strokeWidth = barW
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < barCount; i++) {
      final frac = (i + 0.5) / barCount;
      final x = center.dx - radius + frac * radius * 2;
      canvas.drawLine(
        Offset(x, center.dy - radius),
        Offset(x, center.dy + radius),
        basePaint,
      );
    }

    // Travelling sine wave of bright monochrome dots across the bars.
    final tau = math.pi * 2;
    final sweepCenter = (t * 1.45 - 0.22); // sweeps cleanly left -> right
    for (var i = 0; i < barCount; i++) {
      final frac = (i + 0.5) / barCount;
      final x = center.dx - radius + frac * radius * 2;
      final dist = (frac - sweepCenter).abs();
      final glow = (1.0 - dist / 0.36).clamp(0.0, 1.0);
      final envelope = Curves.easeInOut.transform(glow);

      if (envelope > 0.04) {
        final waveY = math.sin(frac * tau * 1.5 - t * tau * 2) * radius * 0.48;
        final dotR = math.max(1.2, barGap * (0.36 + 0.16 * envelope));
        canvas.drawCircle(
          Offset(x, center.dy + waveY),
          dotR,
          Paint()
            ..color = color.withValues(alpha: (0.30 + 0.70 * envelope).clamp(0.0, 1.0))
            ..isAntiAlias = true,
        );
      }
    }

    canvas.restore();
  }

  /// Variant 3: Circle-clipped horizontal scanlines with staggered data sweeps.
  void _paintMatrixSweep(Canvas canvas, Offset center, double radius) {
    final circlePath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: radius));
    canvas.save();
    canvas.clipPath(circlePath);

    const rowCount = 11;
    final rowGap = (radius * 2) / rowCount;
    final strokeW = math.max(1.0, rowGap * 0.44);

    final basePaint = Paint()
      ..color = color.withValues(alpha: 0.20)
      ..strokeWidth = strokeW
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < rowCount; i++) {
      final frac = (i + 0.5) / rowCount;
      final y = center.dy - radius + frac * radius * 2;
      canvas.drawLine(
        Offset(center.dx - radius, y),
        Offset(center.dx + radius, y),
        basePaint,
      );

      // Deterministic staggered sweep phase & segment length per row.
      final seed = (i * 0.37) % 1.0;
      final phase = (t + seed) % 1.0;
      // Show active segments on alternating/rolling rows like the reference scan.
      final activePulse = math.sin(phase * math.pi);
      if (activePulse > 0.18) {
        final segLen = radius * (0.38 + 0.48 * ((i * 3) % 5) / 4.0);
        final headX = center.dx - radius * 1.2 + phase * radius * 2.4;
        final xStart = headX - segLen;
        final xEnd = headX;
        canvas.drawLine(
          Offset(xStart, y),
          Offset(xEnd, y),
          Paint()
            ..color = color.withValues(alpha: (0.28 + 0.72 * activePulse).clamp(0.0, 1.0))
            ..strokeWidth = strokeW
            ..strokeCap = StrokeCap.round
            ..isAntiAlias = true,
        );
      }
    }

    canvas.restore();
  }

  /// Variant 4: Circle-clipped vertical bars with equalizer sparks + orbit arc.
  void _paintOrbitPulse(Canvas canvas, Offset center, double radius) {
    final tau = math.pi * 2;
    final innerR = radius * 0.88;
    final circlePath = Path()
      ..addOval(Rect.fromCircle(center: center, radius: innerR));

    canvas.save();
    canvas.clipPath(circlePath);

    const barCount = 9;
    final barGap = (innerR * 2) / barCount;
    final barW = math.max(1.0, barGap * 0.38);

    final basePaint = Paint()
      ..color = color.withValues(alpha: 0.22)
      ..strokeWidth = barW
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < barCount; i++) {
      final frac = (i + 0.5) / barCount;
      final x = center.dx - innerR + frac * innerR * 2;
      canvas.drawLine(
        Offset(x, center.dy - innerR),
        Offset(x, center.dy + innerR),
        basePaint,
      );

      // Equalizer spark capsules clustering gently around left/center columns.
      final wave = math.sin(t * tau * 2 + i * 0.85);
      final activity = (wave * 0.5 + 0.5);
      if (activity > 0.38) {
        final segH = innerR * (0.22 + 0.52 * activity);
        final yShift = math.cos(t * tau + i * 1.3) * innerR * 0.28;
        canvas.drawLine(
          Offset(x, center.dy + yShift - segH / 2),
          Offset(x, center.dy + yShift + segH / 2),
          Paint()
            ..color = color.withValues(alpha: (0.35 + 0.65 * activity).clamp(0.0, 1.0))
            ..strokeWidth = barW * 1.25
            ..strokeCap = StrokeCap.round
            ..isAntiAlias = true,
        );
      }
    }

    canvas.restore();

    // Thin crisp comet arc orbiting outside the bar disc.
    final orbitPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.4, radius * 0.095)
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final startAngle = t * tau - math.pi / 2;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.96),
      startAngle,
      math.pi * 0.42,
      false,
      orbitPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _OwnMindOrbitPainter oldDelegate) {
    return oldDelegate.style != style ||
        oldDelegate.t != t ||
        oldDelegate.color != color;
  }
}

/// Compact monochrome status visual that displays strictly ONE motif —
/// either [OwnMindFace] or [OwnMindOrbitIcon] — based on [mode].
class OwnMindStatusIcon extends StatelessWidget {
  const OwnMindStatusIcon({
    super.key,
    required this.mode,
    this.style = OwnMindThinkingStyle.matrixSweep,
    this.mood = OwnMindFaceMood.idle,
    this.facePack = OwnMindFacePack.capsule,
    this.size = 20,
    this.color,
    this.backgroundColor,
    this.borderColor,
    this.animate = true,
  });

  final OwnMindIndicatorMode mode;
  final OwnMindThinkingStyle style;
  final OwnMindFaceMood mood;
  final OwnMindFacePack facePack;
  final double size;
  final Color? color;
  final Color? backgroundColor;
  final Color? borderColor;
  final bool animate;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final shouldAnimate = animate && !reducedMotion;
    if (mode == OwnMindIndicatorMode.orb) {
      return OwnMindOrbitIcon(
        style: style,
        size: size,
        color: color,
        animate: shouldAnimate,
      );
    }
    return OwnMindFace(
      size: size,
      mood: mood,
      pack: facePack,
      color: color,
      backgroundColor: backgroundColor,
      borderColor: borderColor,
      animate: shouldAnimate,
    );
  }
}

/// Sleek monochrome inline thinking indicator displaying strictly ONE visual
/// motif — either [OwnMindFace] or [OwnMindOrbitIcon] depending on [mode] —
/// paired with a subtly shimmering status label.
class OwnMindThinkingIndicator extends StatefulWidget {
  const OwnMindThinkingIndicator({
    super.key,
    required this.label,
    this.mode = OwnMindIndicatorMode.face,
    this.style = OwnMindThinkingStyle.matrixSweep,
    this.mood = OwnMindFaceMood.thinking,
    this.facePack = OwnMindFacePack.capsule,
    this.size = 28,
    this.textStyle,
    this.color,
    this.subtitle,
  });

  final String label;
  final OwnMindIndicatorMode mode;
  final OwnMindThinkingStyle style;
  final OwnMindFaceMood mood;
  final OwnMindFacePack facePack;
  final double size;
  final TextStyle? textStyle;
  final Color? color;
  final String? subtitle;

  @override
  State<OwnMindThinkingIndicator> createState() =>
      _OwnMindThinkingIndicatorState();
}

class _OwnMindThinkingIndicatorState extends State<OwnMindThinkingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final ink = widget.color ??
        (isDark ? const Color(0xFFF5F4F0) : const Color(0xFF0A0A0A));
    final muted = isDark
        ? const Color(0xFFA0A3A9)
        : const Color(0xFF6B6A66);

    final baseTextStyle = widget.textStyle ??
        TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.1,
          color: ink,
        );

    final labelWidget = Text(
      widget.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: baseTextStyle,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (widget.mode == OwnMindIndicatorMode.orb)
          OwnMindOrbitIcon(
            style: widget.style,
            size: widget.size * 0.92,
            color: ink,
            animate: !reducedMotion,
          )
        else
          OwnMindFace(
            size: widget.size * 0.90,
            mood: widget.mood,
            pack: widget.facePack,
            color: ink,
            animate: !reducedMotion,
          ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (reducedMotion)
                labelWidget
              else
                AnimatedBuilder(
                  animation: _shimmerController,
                  builder: (context, child) {
                    final pos = _shimmerController.value * 2.0 - 0.5;
                    return ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (bounds) {
                        return LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            ink.withValues(alpha: 0.58),
                            ink,
                            ink.withValues(alpha: 0.58),
                          ],
                          stops: [
                            (pos - 0.35).clamp(0.0, 1.0),
                            pos.clamp(0.0, 1.0),
                            (pos + 0.35).clamp(0.0, 1.0),
                          ],
                        ).createShader(bounds);
                      },
                      child: child,
                    );
                  },
                  child: labelWidget,
                ),
              if (widget.subtitle != null && widget.subtitle!.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  widget.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: muted,
                    letterSpacing: 0.0,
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
