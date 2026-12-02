import 'dart:math' as math;
import 'package:flutter/material.dart';

class VrDustPuff {
  VrDustPuff(this.x, this.z, this.vx, this.vz, this.bornAt);
  final double x;
  final double z;
  final double vx;
  final double vz;
  final double bornAt;
}

class VrProjectedPoint {
  const VrProjectedPoint(this.pos, this.scale, this.depth);
  final Offset pos;
  final double scale;
  final double depth;
}

/// Draws the 3D perspective AR floor grid, grounded contact shadow, tap ripples,
/// and landing dust puffs projected onto the real-world Y=0 floor plane.
class VrFloorOverlayPainter extends CustomPainter {
  VrFloorOverlayPainter({
    required this.time,
    required this.showGrid,
    required this.duckX,
    required this.duckY,
    required this.duckZ,
    required this.duckScale,
    required this.targetX,
    required this.targetZ,
    required this.tapRippleAt,
    required this.dustPuffs,
    required this.accentColor,
    required this.footInFrontOfCamera,
    required this.project,
  });

  final double time;
  final bool showGrid;
  final double duckX;
  final double duckY;
  final double duckZ;
  final double duckScale;
  final double? targetX;
  final double? targetZ;
  final double tapRippleAt;
  final List<VrDustPuff> dustPuffs;
  final Color accentColor;
  final bool footInFrontOfCamera;
  final VrProjectedPoint? Function(double wx, double wy, double wz) project;

  @override
  void paint(Canvas canvas, Size size) {
    if (showGrid) {
      final gridPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.18)
        ..strokeWidth = 1.0;

      for (double gx = -2.5; gx <= 2.51; gx += 0.5) {
        Offset? prev;
        for (double gz = 0.5; gz <= 4.01; gz += 0.5) {
          final p = project(gx, 0, gz);
          if (p != null && prev != null) {
            canvas.drawLine(prev, p.pos, gridPaint);
          }
          prev = p?.pos;
        }
      }
      for (double gz = 0.5; gz <= 4.01; gz += 0.5) {
        Offset? prev;
        for (double gx = -2.5; gx <= 2.51; gx += 0.5) {
          final p = project(gx, 0, gz);
          if (p != null && prev != null) {
            canvas.drawLine(prev, p.pos, gridPaint);
          }
          prev = p?.pos;
        }
      }
    }

    if (targetX != null && targetZ != null) {
      final duckFloor = project(duckX, 0, duckZ);
      final targetFloor = project(targetX!, 0, targetZ!);
      if (duckFloor != null && targetFloor != null) {
        canvas.drawLine(
          duckFloor.pos,
          targetFloor.pos,
          Paint()
            ..color = accentColor.withValues(alpha: 0.55)
            ..strokeWidth = 2.0,
        );
      }

      final pulse = ((time - tapRippleAt) * 1.8) % 1.0;
      _drawFloorCircle(
        canvas,
        targetX!,
        targetZ!,
        0.09 + pulse * 0.12,
        Paint()
          ..color = accentColor.withValues(alpha: (1.0 - pulse) * 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
      _drawFloorCircle(
        canvas,
        targetX!,
        targetZ!,
        0.05,
        Paint()..color = accentColor.withValues(alpha: 0.75),
      );
    }

    if (footInFrontOfCamera) {
      final heightFactor = (1.0 - duckY * 0.55).clamp(0.35, 1.0);
      final radius = 0.155 * duckScale * heightFactor;
      final alpha = (0.42 * heightFactor).clamp(0.12, 0.42);
      _drawFloorCircle(
        canvas,
        duckX,
        duckZ,
        radius,
        Paint()
          ..color = Colors.black.withValues(alpha: alpha)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }

    for (final puff in dustPuffs) {
      final age = (time - puff.bornAt) / 0.55;
      if (age < 0 || age > 1) continue;
      final px = puff.x + puff.vx * age;
      final pz = puff.z + puff.vz * age;
      final py = math.sin(age * math.pi) * 0.08;
      final p = project(px, py, pz);
      if (p != null) {
        canvas.drawCircle(
          p.pos,
          (0.035 * (1.0 - age * 0.4) * p.scale).clamp(2.0, 14.0),
          Paint()..color = Colors.white.withValues(alpha: (1.0 - age) * 0.7),
        );
      }
    }
  }

  void _drawFloorCircle(
    Canvas canvas,
    double cx,
    double cz,
    double radius,
    Paint paint,
  ) {
    final path = Path();
    bool started = false;
    const segs = 20;
    for (int i = 0; i <= segs; i++) {
      final a = (i / segs) * math.pi * 2;
      final p = project(cx + math.cos(a) * radius, 0, cz + math.sin(a) * radius);
      if (p == null) continue;
      if (!started) {
        path.moveTo(p.pos.dx, p.pos.dy);
        started = true;
      } else {
        path.lineTo(p.pos.dx, p.pos.dy);
      }
    }
    if (started) {
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant VrFloorOverlayPainter oldDelegate) => true;
}
