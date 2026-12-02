import 'dart:math' as math;
import 'package:flutter/material.dart';

class _Vec3 {
  const _Vec3(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  _Vec3 rotateY(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    return _Vec3(x * c + z * s, y, -x * s + z * c);
  }

  _Vec3 rotateX(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    return _Vec3(x, y * c - z * s, y * s + z * c);
  }

  _Vec3 rotateZ(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    return _Vec3(x * c - y * s, x * s + y * c, z);
  }

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
}

class _DrawItem {
  _DrawItem(this.z, this.draw);
  final double z;
  final void Function(Canvas canvas) draw;
}

/// Real-time 3D perspective-projected Chibi Cat-Bot renderer for Flutter Canvas.
/// Works 100% reliably inside Android transparent overlay services.
class Mate3DPainter extends CustomPainter {
  Mate3DPainter({
    required this.time,
    required this.jumpProgress,
    required this.bodyColor,
    required this.accentColor,
    required this.isBlinking,
  });

  final double time;
  final double jumpProgress;
  final Color bodyColor;
  final Color accentColor;
  final bool isBlinking;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height * 0.56;
    final scaleBase = math.min(size.width, size.height) * 0.34;
    const cameraDist = 4.6;

    // Jump & idle motion
    final floatY = math.sin(time * 2.6) * 0.12;
    final jumping = jumpProgress < 1.0;
    final jumpY = jumping ? math.sin(jumpProgress * math.pi) * 0.55 : 0.0;
    final rotY = jumping
        ? jumpProgress * math.pi * 2.0
        : math.sin(time * 1.15) * 0.42;
    final rotX = math.sin(time * 1.7) * 0.08 - (jumping ? 0.15 : 0.0);
    final headTiltZ = math.sin(time * 1.9) * 0.07;

    // Ground shadow (shrinks when jumping)
    final shadowScale = 1.0 - (floatY + jumpY) * 0.35;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, size.height * 0.9),
        width: size.width * 0.44 * shadowScale.clamp(0.4, 1.2),
        height: size.height * 0.065 * shadowScale.clamp(0.4, 1.2),
      ),
      Paint()..color = const Color(0x38000000),
    );

    _Vec3 transform(_Vec3 p) {
      var v = p.rotateY(rotY).rotateX(rotX);
      return _Vec3(v.x, v.y + floatY + jumpY, v.z);
    }

    ({Offset pos, double scale, double z}) project(_Vec3 world) {
      final depth = (cameraDist - world.z).clamp(1.0, 20.0);
      final k = (cameraDist / depth) * scaleBase;
      return (
        pos: Offset(cx + world.x * k, cy - world.y * k),
        scale: k,
        z: world.z,
      );
    }

    final items = <_DrawItem>[];

    void addSphere(
      _Vec3 localPos,
      double radius,
      Color color, {
      double sx = 1.0,
      double sy = 1.0,
      bool emissive = false,
      double gloss = 0.85,
      double zBias = 0.0,
    }) {
      final w = transform(localPos);
      final p = project(w);
      final rx = radius * p.scale * sx;
      final ry = radius * p.scale * sy;

      items.add(
        _DrawItem(p.z + zBias, (canvas) {
          final rect = Rect.fromCenter(
            center: p.pos,
            width: rx * 2,
            height: ry * 2,
          );
          if (emissive) {
            // Soft outer glow
            canvas.drawOval(
              rect.inflate(rx * 0.35),
              Paint()
                ..color = color.withValues(alpha: 0.35)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
            );
            canvas.drawOval(rect, Paint()..color = color);
            return;
          }

          final lightColor = Color.lerp(color, Colors.white, 0.55 * gloss)!;
          final darkColor = Color.lerp(color, const Color(0xFF101828), 0.45)!;

          final shader = RadialGradient(
            center: const Alignment(-0.35, -0.4),
            radius: 0.95,
            colors: [lightColor, color, darkColor],
            stops: const [0.0, 0.52, 1.0],
          ).createShader(rect);

          canvas.drawOval(rect, Paint()..shader = shader);

          // Crisp rim highlight
          if (gloss > 0.4) {
            final specRect = Rect.fromCenter(
              center: p.pos + Offset(-rx * 0.3, -ry * 0.34),
              width: rx * 0.42,
              height: ry * 0.24,
            );
            canvas.drawOval(
              specRect,
              Paint()..color = Colors.white.withValues(alpha: 0.48 * gloss),
            );
          }
        }),
      );
    }

    void addConeEar(
      _Vec3 baseLocal,
      _Vec3 tipLocal,
      double baseRadius,
      Color outerColor,
      Color innerColor,
    ) {
      final baseW = transform(baseLocal);
      final tipW = transform(tipLocal);
      final bp = project(baseW);
      final tp = project(tipW);
      final r = baseRadius * bp.scale;

      final dir = tp.pos - bp.pos;
      final len = dir.distance == 0 ? 1.0 : dir.distance;
      final perp = Offset(-dir.dy / len, dir.dx / len);

      final p1 = bp.pos + perp * r;
      final p2 = bp.pos - perp * r;

      items.add(
        _DrawItem((bp.z + tp.z) * 0.5 - 0.05, (canvas) {
          final earPath = Path()
            ..moveTo(tp.pos.dx, tp.pos.dy)
            ..lineTo(p1.dx, p1.dy)
            ..quadraticBezierTo(
              bp.pos.dx,
              bp.pos.dy + r * 0.35,
              p2.dx,
              p2.dy,
            )
            ..close();

          final grad = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(outerColor, Colors.white, 0.35)!,
              outerColor,
              Color.lerp(outerColor, Colors.black, 0.35)!,
            ],
          ).createShader(earPath.getBounds());

          canvas.drawPath(earPath, Paint()..shader = grad);

          // Inner pink ear when facing front
          if (baseW.z > -0.15) {
            final innerTip = Offset.lerp(bp.pos, tp.pos, 0.72)!;
            final ip1 = bp.pos + perp * (r * 0.52);
            final ip2 = bp.pos - perp * (r * 0.52);
            final innerPath = Path()
              ..moveTo(innerTip.dx, innerTip.dy)
              ..lineTo(ip1.dx, ip1.dy)
              ..lineTo(ip2.dx, ip2.dy)
              ..close();
            canvas.drawPath(innerPath, Paint()..color = innerColor);
          }
        }),
      );
    }

    // --- Build 3D Chibi Cat-Bot ---

    // 1. Body & belly
    addSphere(const _Vec3(0, -0.48, 0), 0.44, bodyColor, sx: 0.96, sy: 1.08);
    addSphere(
      const _Vec3(0, -0.48, 0.24),
      0.27,
      const Color(0xFFF5FAFF),
      sx: 0.95,
      sy: 1.0,
      gloss: 0.6,
    );

    // 2. Waving 3D arms
    final leftArmWave = math.sin(time * 3.4) * 0.14;
    final rightArmWave = math.sin(time * 3.4 + 0.8) * 0.14;
    addSphere(
      _Vec3(-0.52, -0.38 + leftArmWave, 0.08),
      0.16,
      const Color(0xFFF5FAFF),
      sx: 0.9,
      sy: 1.35,
    );
    addSphere(
      _Vec3(0.52, -0.38 + rightArmWave, 0.08),
      0.16,
      const Color(0xFFF5FAFF),
      sx: 0.9,
      sy: 1.35,
    );

    // 3. Cute 3D feet
    addSphere(
      const _Vec3(-0.22, -0.96, 0.08),
      0.15,
      accentColor,
      sx: 1.0,
      sy: 0.78,
    );
    addSphere(
      const _Vec3(0.22, -0.96, 0.08),
      0.15,
      accentColor,
      sx: 1.0,
      sy: 0.78,
    );

    // 4. Head (with slight cute tilt)
    _Vec3 headPt(double x, double y, double z) {
      return _Vec3(x, y, z).rotateZ(headTiltZ) + const _Vec3(0, 0.48, 0);
    }

    // Main white head + colored helmet top
    addSphere(headPt(0, 0, 0), 0.72, const Color(0xFFF8FBFF), sx: 1.08, sy: 0.96);
    addSphere(
      headPt(0, 0.18, -0.08),
      0.66,
      bodyColor,
      sx: 1.08,
      sy: 0.82,
      zBias: -0.02,
    );

    // 3D Cat ears
    addConeEar(
      headPt(-0.46, 0.46, 0.04),
      headPt(-0.68, 0.98, 0.02),
      0.24,
      accentColor,
      const Color(0xFFFF9EBB),
    );
    addConeEar(
      headPt(0.46, 0.46, 0.04),
      headPt(0.68, 0.98, 0.02),
      0.24,
      accentColor,
      const Color(0xFFFF9EBB),
    );

    // Glossy dark visor on front of face
    addSphere(
      headPt(0, -0.04, 0.36),
      0.52,
      const Color(0xFF182032),
      sx: 1.12,
      sy: 0.72,
      gloss: 1.0,
      zBias: 0.12,
    );

    // Glowing cyan 3D eyes + pink cheeks (only visible when facing front)
    final eyeHeight = jumping
        ? 0.42
        : isBlinking
            ? 0.16
            : 1.25;
    final leftEyeW = transform(headPt(-0.22, -0.02, 0.68));
    if (leftEyeW.z > 0.05) {
      addSphere(
        headPt(-0.22, -0.02, 0.68),
        0.085,
        const Color(0xFF64F4FF),
        sx: 0.85,
        sy: eyeHeight,
        emissive: true,
        zBias: 0.3,
      );
      addSphere(
        headPt(-0.38, -0.17, 0.62),
        0.065,
        const Color(0xFFFF7EB3),
        sx: 1.35,
        sy: 0.65,
        emissive: true,
        zBias: 0.25,
      );
    }

    final rightEyeW = transform(headPt(0.22, -0.02, 0.68));
    if (rightEyeW.z > 0.05) {
      addSphere(
        headPt(0.22, -0.02, 0.68),
        0.085,
        const Color(0xFF64F4FF),
        sx: 0.85,
        sy: eyeHeight,
        emissive: true,
        zBias: 0.3,
      );
      addSphere(
        headPt(0.38, -0.17, 0.62),
        0.065,
        const Color(0xFFFF7EB3),
        sx: 1.35,
        sy: 0.65,
        emissive: true,
        zBias: 0.25,
      );
    }

    // 5. Spinning glowing 3D halo ring above head (20 depth-sorted beads)
    const haloSegments = 20;
    const haloRadius = 0.42;
    final haloBob = math.sin(time * 3.0) * 0.04;
    for (int i = 0; i < haloSegments; i++) {
      final angle = (i / haloSegments) * math.pi * 2 + time * 1.8;
      final hx = math.cos(angle) * haloRadius;
      final hz = math.sin(angle) * haloRadius;
      final hy = 1.06 + haloBob + math.sin(angle) * 0.06;
      addSphere(
        headPt(hx, hy, hz),
        0.046,
        const Color(0xFFFFD54F),
        emissive: true,
      );
    }

    // Painter's algorithm: draw farthest Z first, closest Z last
    items.sort((a, b) => a.z.compareTo(b.z));
    for (final item in items) {
      item.draw(canvas);
    }
  }

  @override
  bool shouldRepaint(covariant Mate3DPainter oldDelegate) => true;
}
