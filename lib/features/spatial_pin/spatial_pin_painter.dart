import 'dart:math' as math;
import 'package:flutter/material.dart';

class SpatialAnchor {
  const SpatialAnchor(this.x, this.z, {this.y = 0.0, this.id});
  final double x;
  final double y;
  final double z;
  final String? id;
}

class SpatialDustPuff {
  SpatialDustPuff(this.x, this.z, this.vx, this.vz, this.bornAt);
  final double x;
  final double z;
  final double vx;
  final double vz;
  final double bornAt;
}

class SpatialProjectedPoint {
  const SpatialProjectedPoint(this.pos, this.scale, this.depth);
  final Offset pos;
  final double scale;
  final double depth;
}

/// Renders the Vision-Pro-style AR surface scanner reticle, highlighted pinned
/// floor/table polygon, 3D vertical pin beacons, contact shadow, and dust puffs.
class SpatialPinPainter extends CustomPainter {
  SpatialPinPainter({
    required this.time,
    required this.pins,
    required this.activePinIndex,
    required this.reticleWorld,
    required this.duckX,
    required this.duckY,
    required this.duckZ,
    required this.duckScale,
    required this.targetX,
    required this.targetZ,
    required this.dustPuffs,
    required this.accentColor,
    required this.eyeRingColor,
    required this.project,
    this.floorY = 0.0,
    this.targetY,
    this.reticleOnPlane = true,
    this.reticleDistanceMeters,
    this.isArCoreMode = false,
  });

  final double time;
  final List<SpatialAnchor> pins;
  final int activePinIndex;
  final SpatialAnchor? reticleWorld;
  final double duckX;
  final double duckY;
  final double duckZ;
  final double duckScale;
  final double? targetX;
  final double? targetZ;
  final List<SpatialDustPuff> dustPuffs;
  final Color accentColor;
  final Color eyeRingColor;
  final SpatialProjectedPoint? Function(double wx, double wy, double wz) project;
  final double floorY;
  final double? targetY;
  final bool reticleOnPlane;
  final double? reticleDistanceMeters;
  final bool isArCoreMode;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Highlighted Pinned Surface Polygon (when >= 3 anchors)
    if (pins.length >= 3) {
      final polyPts = <Offset>[];
      for (final pin in pins) {
        final p = project(pin.x, pin.y, pin.z);
        if (p != null) polyPts.add(p.pos);
      }

      if (polyPts.length >= 3) {
        final polyPath = Path()..addPolygon(polyPts, true);
        canvas.drawPath(
          polyPath,
          Paint()
            ..color = const Color(0xFF38BDF8).withValues(alpha: 0.16)
            ..style = PaintingStyle.fill,
        );
        canvas.drawPath(
          polyPath,
          Paint()
            ..color = const Color(0xFF38BDF8).withValues(alpha: 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );

        // Subtle internal perspective cross-lines from centroid to edges
        double cx = 0, cy = 0, cz = 0;
        for (final pin in pins) {
          cx += pin.x;
          cy += pin.y;
          cz += pin.z;
        }
        cx /= pins.length;
        cy /= pins.length;
        cz /= pins.length;
        final centerProj = project(cx, cy, cz);
        if (centerProj != null) {
          final crossPaint = Paint()
            ..color = const Color(0xFF38BDF8).withValues(alpha: 0.28)
            ..strokeWidth = 1.1;
          for (final pt in polyPts) {
            canvas.drawLine(centerProj.pos, pt, crossPaint);
          }
        }
      }
    }

    // 2. Route polyline connecting pinned anchors (#1 -> #2 -> #3...)
    if (pins.length >= 2) {
      final routePaint = Paint()
        ..color = accentColor.withValues(alpha: 0.78)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;

      for (int i = 0; i < pins.length - 1; i++) {
        final a = project(pins[i].x, pins[i].y, pins[i].z);
        final b = project(pins[i + 1].x, pins[i + 1].y, pins[i + 1].z);
        if (a != null && b != null) {
          canvas.drawLine(a.pos, b.pos, routePaint);
        }
      }
      if (pins.length >= 3) {
        final last = project(pins.last.x, pins.last.y, pins.last.z);
        final first = project(pins.first.x, pins.first.y, pins.first.z);
        if (last != null && first != null) {
          canvas.drawLine(
            last.pos,
            first.pos,
            Paint()
              ..color = accentColor.withValues(alpha: 0.42)
              ..strokeWidth = 2.0,
          );
        }
      }
    }

    // Active walking line from duck to current destination
    if (targetX != null && targetZ != null) {
      final df = project(duckX, floorY, duckZ);
      final tf = project(targetX!, targetY ?? floorY, targetZ!);
      if (df != null && tf != null) {
        canvas.drawLine(
          df.pos,
          tf.pos,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.65)
            ..strokeWidth = 1.8,
        );
      }
    }

    // 3. Live Vision-Pro-style AR Surface Scanner Reticle at reticleWorld
    if (reticleWorld != null) {
      final rw = reticleWorld!;
      final center = project(rw.x, rw.y, rw.z);
      if (center != null) {
        final spin = time * 1.3;
        final ringColor = reticleOnPlane
            ? const Color(0xFF34D399)
            : const Color(0xFFFBBF24);
        final outerColor = reticleOnPlane
            ? Colors.white.withValues(alpha: 0.92)
            : const Color(0xFFFDE68A).withValues(alpha: 0.85);

        // Rotating dashed outer circle on surface plane
        for (int seg = 0; seg < 4; seg++) {
          final a0 = spin + seg * (math.pi / 2) + 0.14;
          final a1 = spin + (seg + 1) * (math.pi / 2) - 0.14;
          _drawFloorArc(
            canvas,
            rw.x,
            rw.y,
            rw.z,
            0.14,
            a0,
            a1,
            Paint()
              ..color = outerColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.4
              ..strokeCap = StrokeCap.round,
          );
        }
        // Inner glowing ring
        _drawFloorArc(
          canvas,
          rw.x,
          rw.y,
          rw.z,
          0.06,
          0,
          math.pi * 2,
          Paint()
            ..color = ringColor.withValues(alpha: 0.9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.2,
        );
        canvas.drawCircle(
          center.pos,
          4.0,
          Paint()..color = reticleOnPlane ? accentColor : ringColor,
        );

        // Distance label next to reticle
        final distM =
            reticleDistanceMeters ?? math.sqrt(rw.x * rw.x + rw.z * rw.z);
        final labelText = reticleOnPlane
            ? '${distM.toStringAsFixed(1)}m'
            : '${distM.toStringAsFixed(1)}m • Quét';
        final tp = TextPainter(
          text: TextSpan(
            text: labelText,
            style: TextStyle(
              color: reticleOnPlane ? Colors.white : const Color(0xFFFDE68A),
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, center.pos + const Offset(14, -8));
      }
    }

    // 4. 3D Vertical Pin Beacons (#1, #2, #3...)
    for (int i = 0; i < pins.length; i++) {
      final pin = pins[i];
      final base = project(pin.x, pin.y, pin.z);
      final top = project(pin.x, pin.y + 0.22, pin.z);
      if (base == null || top == null) continue;

      final isActive = i == activePinIndex;
      final pinColor = isActive ? accentColor : const Color(0xFF38BDF8);

      // Base ring on floor
      _drawFloorArc(
        canvas,
        pin.x,
        pin.y,
        pin.z,
        isActive ? 0.09 : 0.065,
        0,
        math.pi * 2,
        Paint()
          ..color = pinColor.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isActive ? 2.6 : 1.8,
      );
      canvas.drawCircle(base.pos, 3.5, Paint()..color = pinColor);

      // Vertical 3D stem (subtle in ARCore mode since native 3D stem also renders)
      if (!isArCoreMode) {
        canvas.drawLine(
          base.pos,
          top.pos,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.92)
            ..strokeWidth = 2.4,
        );
      }

      // Numbered badge on top of stem
      final badgeRect = Rect.fromCenter(
        center: top.pos,
        width: 28,
        height: 20,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(10)),
        Paint()..color = pinColor,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(badgeRect, const Radius.circular(10)),
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '#${i + 1}',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        top.pos - Offset(tp.width / 2, tp.height / 2),
      );
    }

    // 5. True floor-anchored 3D contact shadow under MicroDuck
    final duckFoot = project(duckX, floorY, duckZ);
    if (duckFoot != null) {
      final heightFactor = (1.0 - duckY * 0.55).clamp(0.35, 1.0);
      final radius = 0.155 * duckScale * heightFactor;
      final alpha = (0.44 * heightFactor).clamp(0.12, 0.44);
      _drawFloorArc(
        canvas,
        duckX,
        floorY,
        duckZ,
        radius,
        0,
        math.pi * 2,
        Paint()
          ..color = Colors.black.withValues(alpha: alpha)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }

    // 6. Landing dust puffs
    for (final puff in dustPuffs) {
      final age = (time - puff.bornAt) / 0.55;
      if (age < 0 || age > 1) continue;
      final px = puff.x + puff.vx * age;
      final pz = puff.z + puff.vz * age;
      final py = math.sin(age * math.pi) * 0.08;
      final p = project(px, floorY + py, pz);
      if (p != null) {
        canvas.drawCircle(
          p.pos,
          (0.035 * (1.0 - age * 0.4) * p.scale).clamp(2.0, 14.0),
          Paint()..color = Colors.white.withValues(alpha: (1.0 - age) * 0.7),
        );
      }
    }
  }

  void _drawFloorArc(
    Canvas canvas,
    double cx,
    double cy,
    double cz,
    double radius,
    double startAngle,
    double endAngle,
    Paint paint,
  ) {
    final path = Path();
    bool started = false;
    const segs = 16;
    for (int i = 0; i <= segs; i++) {
      final a = startAngle + (endAngle - startAngle) * (i / segs);
      final p = project(
        cx + math.cos(a) * radius,
        cy,
        cz + math.sin(a) * radius,
      );
      if (p == null) continue;
      if (!started) {
        path.moveTo(p.pos.dx, p.pos.dy);
        started = true;
      } else {
        path.lineTo(p.pos.dx, p.pos.dy);
      }
    }
    if (started) {
      if ((endAngle - startAngle).abs() >= math.pi * 1.99) {
        path.close();
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant SpatialPinPainter oldDelegate) => true;
}
