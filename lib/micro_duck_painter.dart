import 'dart:math' as math;
import 'package:flutter/material.dart';

enum DuckActionState {
  idle,
  walking,
  grabbed,
  airborne,
  happy,
  backflip,
  sleep,
}

/// 3D-shaded MicroDuck robot painter inspired by ai-desktop-mate's 12-DoF rig.
class MicroDuckPainter extends CustomPainter {
  MicroDuckPainter({
    required this.time,
    required this.actionState,
    required this.facingRight,
    required this.tiltAngle,
    required this.flipAngle,
    required this.squashY,
    required this.velY,
    required this.blinkAmount,
    required this.accentOrange,
    required this.eyeRingColor,
  });

  final double time;
  final DuckActionState actionState;
  final bool facingRight;
  final double tiltAngle;
  final double flipAngle;
  final double squashY;
  final double velY;
  final double blinkAmount; // 0.0 = open, 1.0 = closed
  final Color accentOrange;
  final Color eyeRingColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;

    // Ground shadow when on floor
    if (actionState == DuckActionState.idle ||
        actionState == DuckActionState.walking ||
        actionState == DuckActionState.happy ||
        actionState == DuckActionState.sleep) {
      final shadowW = actionState == DuckActionState.sleep ? w * 0.62 : w * 0.56;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, h * 0.93),
          width: shadowW,
          height: h * 0.065,
        ),
        Paint()..color = const Color(0x36000000),
      );
    }

    canvas.save();

    final unit = math.min(w / 160.0, h / 220.0);
    final anchorY = h * 0.92;
    canvas.translate(cx, anchorY);

    // Backflip rotates around torso center for realistic acrobatics
    if (flipAngle.abs() > 0.001) {
      final flipPivotY = -95.0 * unit;
      canvas.translate(0, flipPivotY);
      canvas.rotate(facingRight ? -flipAngle : flipAngle);
      canvas.translate(0, -flipPivotY);
    } else {
      canvas.rotate(tiltAngle.clamp(-0.65, 0.65));
    }

    // Horizontal flip when facing left + elastic squash/stretch
    final dir = facingRight ? 1.0 : -1.0;
    final clampedSquash = squashY.clamp(0.74, 1.3);
    final sx = (1.0 / math.sqrt(clampedSquash)) * dir;
    canvas.scale(sx * unit, clampedSquash * unit);

    // Vertical bob / crouch
    final bob = switch (actionState) {
      DuckActionState.walking => -math.sin(time * 14).abs() * 5.0,
      DuckActionState.happy => -math.sin(time * 12).abs() * 9.0,
      DuckActionState.sleep => 16.0 + math.sin(time * 1.8) * 2.0,
      DuckActionState.idle => math.sin(time * 2.4) * 2.0,
      _ => 0.0,
    };

    // Articulated leg & knee angles (inspired by microduckAnimation.ts)
    double leftLegAngle = 0;
    double rightLegAngle = 0;
    double leftKneeBend = 0;
    double rightKneeBend = 0;

    switch (actionState) {
      case DuckActionState.walking:
        final step = math.sin(time * 11.5);
        leftLegAngle = step * 0.38;
        rightLegAngle = -step * 0.38;
        leftKneeBend = math.max(0.0, -step) * 0.28;
        rightKneeBend = math.max(0.0, step) * 0.28;
      case DuckActionState.grabbed:
        // Frantic kicking in mid-air!
        final kick = math.sin(time * 20.0);
        leftLegAngle = 0.18 + kick * 0.52;
        rightLegAngle = 0.18 - kick * 0.52;
        leftKneeBend = 0.35 + math.max(0.0, kick) * 0.38;
        rightKneeBend = 0.35 + math.max(0.0, -kick) * 0.38;
      case DuckActionState.airborne:
        // Dynamic pose based on real vertical velocity velY
        final vyNorm = (velY / 700.0).clamp(-1.0, 1.0);
        if (vyNorm < 0) {
          // Rising up: legs tucked back neatly
          leftLegAngle = -0.25 + vyNorm * 0.18;
          rightLegAngle = -0.12 + vyNorm * 0.18;
          leftKneeBend = 0.42;
          rightKneeBend = 0.42;
        } else {
          // Falling down: legs spread & slightly fluttering
          final flail = math.sin(time * 15.0) * 0.16;
          leftLegAngle = 0.28 + flail;
          rightLegAngle = -0.22 - flail;
          leftKneeBend = 0.12;
          rightKneeBend = 0.12;
        }
      case DuckActionState.backflip:
        leftLegAngle = -0.45;
        rightLegAngle = -0.45;
        leftKneeBend = 0.72;
        rightKneeBend = 0.72;
      case DuckActionState.sleep:
        leftLegAngle = -0.22;
        rightLegAngle = 0.22;
        leftKneeBend = 0.42;
        rightKneeBend = -0.42;
      case DuckActionState.happy:
        leftLegAngle = -0.14;
        rightLegAngle = 0.14;
      case DuckActionState.idle:
        break;
    }

    // Wing flap angles (frantic flutter when grabbed or falling!)
    final double wingFlap;
    switch (actionState) {
      case DuckActionState.grabbed:
        wingFlap = 0.85 + math.sin(time * 26.0) * 0.42;
      case DuckActionState.airborne:
        wingFlap = 0.55 + math.sin(time * 18.0) * 0.28;
      case DuckActionState.backflip:
      case DuckActionState.happy:
        wingFlap = 0.65 + math.sin(time * 14.0) * 0.22;
      case DuckActionState.walking:
        wingFlap = 0.16 + math.sin(time * 11.5) * 0.14;
      case DuckActionState.sleep:
        wingFlap = 0.04;
      case DuckActionState.idle:
        wingFlap = 0.1 + math.sin(time * 2.4) * 0.04;
    }

    // Tail wag angle
    final tailWag = actionState == DuckActionState.grabbed
        ? math.sin(time * 22.0) * 0.35
        : actionState == DuckActionState.sleep
            ? 0.0
            : math.sin(time * 4.5) * 0.12;

    // 1. Little robot tail behind pelvis
    _drawTail(canvas, -28, -80 + bob * 0.5, tailWag);

    // 2. Back wing (left/far side)
    _drawWing(canvas, -30, -104 + bob * 0.7, -wingFlap, isBack: true);

    // 3. Back leg (left)
    _drawLeg(
      canvas,
      -18,
      -74 + bob * 0.4,
      leftLegAngle,
      leftKneeBend,
      isBack: true,
    );

    // 4. Front leg (right)
    _drawLeg(
      canvas,
      18,
      -74 + bob * 0.4,
      rightLegAngle,
      rightKneeBend,
      isBack: false,
    );

    // 5. Pelvis / Hip block (black with 2 grey servo circles)
    _drawPelvis(canvas, 0, -76 + bob * 0.5);

    // 6. Rounded White Chest / Torso
    _drawTorso(canvas, 0, -104 + bob * 0.7);

    // 7. Front wing (right/near side)
    _drawWing(canvas, 32, -104 + bob * 0.7, wingFlap, isBack: false);

    // 8. Mechanical Segmented Neck (black & white joints)
    final neckTilt = switch (actionState) {
      DuckActionState.walking => math.sin(time * 11.5) * 0.07,
      DuckActionState.grabbed => -0.14 + math.sin(time * 16.0) * 0.11,
      DuckActionState.sleep => 0.24 + math.sin(time * 1.8) * 0.03,
      DuckActionState.idle => math.sin(time * 1.7) * 0.05,
      _ => 0.0,
    };
    canvas.save();
    canvas.translate(0, -120 + bob * 0.8);
    canvas.rotate(neckTilt);
    _drawNeck(canvas);

    // 9. MicroDuck Iconic Head
    canvas.translate(0, -34);
    _drawHead(canvas);
    canvas.restore();

    canvas.restore();

    // Floating Zzz sleep indicator (drawn un-flipped in screen space)
    if (actionState == DuckActionState.sleep) {
      _drawSleepZzz(canvas, cx + 26 * unit, h * 0.22);
    }
  }

  void _drawTail(Canvas canvas, double x, double y, double wag) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(-0.35 + wag);
    final path = Path()
      ..moveTo(0, -4)
      ..lineTo(-16, -12)
      ..lineTo(-13, 3)
      ..lineTo(0, 6)
      ..close();
    canvas.drawPath(path, Paint()..color = accentOrange);
    canvas.restore();
  }

  void _drawWing(
    Canvas canvas,
    double x,
    double y,
    double angle, {
    required bool isBack,
  }) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(angle);
    final rect = isBack
        ? const Rect.fromLTWH(-14, -4, 14, 24)
        : const Rect.fromLTWH(0, -4, 14, 24);
    final color = isBack ? const Color(0xFFD6DEE9) : const Color(0xFFF3F7FC);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(6)),
      Paint()..color = color,
    );
    // Orange mechanical wing tip accent
    final tipRect = isBack
        ? const Rect.fromLTWH(-13, 13, 12, 6)
        : const Rect.fromLTWH(1, 13, 12, 6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(tipRect, const Radius.circular(3)),
      Paint()..color = accentOrange,
    );
    canvas.restore();
  }

  void _drawLeg(
    Canvas canvas,
    double x,
    double y,
    double hipAngle,
    double kneeBend, {
    required bool isBack,
  }) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(hipAngle);

    final darkShade = isBack ? const Color(0xFF151820) : const Color(0xFF1F242E);
    final whiteShade = isBack ? const Color(0xFFDDE3EC) : const Color(0xFFF4F7FB);

    // Outer white mechanical strut
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-13, 0, 8, 32),
        const Radius.circular(3),
      ),
      Paint()..color = whiteShade,
    );

    // Upper black thigh
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-8, 2, 17, 25),
        const Radius.circular(3),
      ),
      Paint()..color = darkShade,
    );

    // Articulated knee joint
    canvas.translate(0, 28);
    canvas.rotate(kneeBend);

    // White knee block
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-9, -2, 18, 16),
        const Radius.circular(3),
      ),
      Paint()..color = whiteShade,
    );

    // Lower black shin with white front sensor square
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-10, 12, 20, 18),
        const Radius.circular(3),
      ),
      Paint()..color = darkShade,
    );
    canvas.drawRect(
      const Rect.fromLTWH(-4, 18, 6, 7),
      Paint()..color = whiteShade,
    );

    // Orange duck foot block
    final footOrange = isBack
        ? Color.lerp(accentOrange, Colors.black, 0.15)!
        : accentOrange;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-13, 28, 29, 11),
        const Radius.circular(4),
      ),
      Paint()..color = footOrange,
    );

    // Bright yellow sole under foot
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-14, 37, 31, 6),
        const Radius.circular(2.5),
      ),
      Paint()..color = eyeRingColor,
    );

    canvas.restore();
  }

  void _drawPelvis(Canvas canvas, double cx, double cy) {
    final rect = Rect.fromCenter(center: Offset(cx, cy), width: 54, height: 26);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(5));
    canvas.drawRRect(rrect, Paint()..color = const Color(0xFF191D26));

    // Two grey circular servo gears on the front
    for (final dx in [-13.0, 13.0]) {
      final center = Offset(cx + dx, cy - 1);
      canvas.drawCircle(center, 9.0, Paint()..color = const Color(0xFFCBD2DC));
      canvas.drawCircle(center, 3.2, Paint()..color = const Color(0xFF1E222B));
      final screwPaint = Paint()..color = const Color(0xFF2B303B);
      for (int i = 0; i < 4; i++) {
        final a = i * math.pi / 2 + math.pi / 4;
        canvas.drawCircle(
          center + Offset(math.cos(a) * 6.0, math.sin(a) * 6.0),
          1.2,
          screwPaint,
        );
      }
    }
  }

  void _drawTorso(Canvas canvas, double cx, double cy) {
    final rect = Rect.fromCenter(center: Offset(cx, cy), width: 66, height: 28);
    final grad = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [
        Color(0xFFFFFFFF),
        Color(0xFFE9EEF5),
        Color(0xFFCCD4E0),
      ],
    ).createShader(rect);

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(11)),
      Paint()..shader = grad,
    );
  }

  void _drawNeck(Canvas canvas) {
    for (final yOffset in [-14.0, -30.0]) {
      final segRect = Rect.fromCenter(
        center: Offset(0, yOffset),
        width: 24,
        height: 15,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(segRect, const Radius.circular(2.5)),
        Paint()..color = const Color(0xFF1A1E27),
      );
      canvas.drawRect(
        Rect.fromLTWH(8, yOffset - 7, 5, 14),
        Paint()..color = const Color(0xFFD5DCE6),
      );
      canvas.drawRect(
        Rect.fromCenter(center: Offset(-2, yOffset), width: 10, height: 9),
        Paint()..color = const Color(0xFFBAC3D0),
      );
    }
  }

  void _drawHead(Canvas canvas) {
    // 3D depth back-shell of white mailbox-shaped head
    final backArch = Path()
      ..moveTo(-40, 0)
      ..lineTo(-40, -14)
      ..arcToPoint(
        const Offset(44, -14),
        radius: const Radius.circular(42),
      )
      ..lineTo(44, 0)
      ..close();
    canvas.drawPath(backArch, Paint()..color = const Color(0xFFD6DEE8));

    // Main front white arched head
    final frontArch = Path()
      ..moveTo(-44, 0)
      ..lineTo(-44, -14)
      ..arcToPoint(
        const Offset(34, -14),
        radius: const Radius.circular(39),
      )
      ..lineTo(34, 0)
      ..close();

    final headGrad = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: const [
        Color(0xFFFFFFFF),
        Color(0xFFF0F4F9),
        Color(0xFFD8E0EA),
      ],
    ).createShader(const Rect.fromLTWH(-44, -56, 84, 56));
    canvas.drawPath(frontArch, Paint()..shader = headGrad);

    // Subtle front recessed face rim
    final innerRim = Path()
      ..moveTo(-37, -1)
      ..lineTo(-37, -13)
      ..arcToPoint(
        const Offset(27, -13),
        radius: const Radius.circular(32),
      )
      ..lineTo(27, -1);
    canvas.drawPath(
      innerRim,
      Paint()
        ..color = const Color(0xFFCFD8E4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );

    // Iconic flat ORANGE duck bill / lower chin plate
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-46, -2, 92, 11),
        const Radius.circular(4),
      ),
      Paint()..color = accentOrange,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(-42, 6, 84, 8),
        const Radius.circular(4),
      ),
      Paint()..color = Color.lerp(accentOrange, Colors.black, 0.22)!,
    );

    // Orange trapezoidal ear/side bracket with 3 black dots
    final earBracket = Path()
      ..moveTo(28, 0)
      ..lineTo(34, -18)
      ..lineTo(44, -18)
      ..lineTo(47, 0)
      ..close();
    canvas.drawPath(earBracket, Paint()..color = accentOrange);

    final dotPaint = Paint()..color = const Color(0xFF1B1F28);
    canvas.drawCircle(const Offset(39, -11), 1.4, dotPaint);
    canvas.drawCircle(const Offset(36, -5), 1.4, dotPaint);
    canvas.drawCircle(const Offset(42, -5), 1.4, dotPaint);

    // Big Cyclops Eye (smooth natural blink + emotion states)
    const eyeCenter = Offset(-5, -24);
    final openRatio = (1.0 - blinkAmount).clamp(0.12, 1.0);
    final eyeScaleY = actionState == DuckActionState.happy
        ? math.min(openRatio, 0.65)
        : openRatio;

    canvas.save();
    canvas.translate(eyeCenter.dx, eyeCenter.dy);
    canvas.scale(1.0, eyeScaleY);

    final ringRect = Rect.fromCenter(center: Offset.zero, width: 26, height: 30);
    final ringGrad = RadialGradient(
      center: const Alignment(-0.3, -0.35),
      colors: [
        Color.lerp(eyeRingColor, Colors.white, 0.35)!,
        eyeRingColor,
        Color.lerp(eyeRingColor, const Color(0xFFB26A00), 0.45)!,
      ],
    ).createShader(ringRect);
    canvas.drawOval(ringRect, Paint()..shader = ringGrad);

    final pupilRadius = actionState == DuckActionState.grabbed ? 8.6 : 7.2;
    canvas.drawCircle(
      Offset.zero,
      pupilRadius,
      Paint()..color = const Color(0xFF0D1017),
    );

    if (openRatio > 0.35) {
      canvas.drawCircle(
        const Offset(-2.6, -3.0),
        2.3,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        const Offset(2.2, 2.5),
        1.1,
        Paint()..color = Colors.white.withValues(alpha: 0.65),
      );
    }
    canvas.restore();

    // Small black horizontal sensor pill next to the eye
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(11, -19, 10, 4.5),
        const Radius.circular(2.2),
      ),
      Paint()..color = const Color(0xFF1A1E27),
    );
  }

  void _drawSleepZzz(Canvas canvas, double x, double y) {
    final floatOffset = (time * 12) % 18;
    final tp = TextPainter(
      text: TextSpan(
        text: 'Z',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF3949AB).withValues(
            alpha: (1.0 - floatOffset / 18.0).clamp(0.15, 0.9),
          ),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(x, y - floatOffset));
  }

  @override
  bool shouldRepaint(covariant MicroDuckPainter oldDelegate) => true;
}
