import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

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

class _Vec3 {
  const _Vec3(this.x, this.y, this.z);
  final double x;
  final double y;
  final double z;

  _Vec3 normalized() {
    final len = math.sqrt(x * x + y * y + z * z);
    if (len < 1e-8) return const _Vec3(0, 0, 1);
    return _Vec3(x / len, y / len, z / len);
  }

  double dot(_Vec3 o) => x * o.x + y * o.y + z * o.z;

  _Vec3 operator +(_Vec3 o) => _Vec3(x + o.x, y + o.y, z + o.z);
}

/// Column-major 4x4 transformation matrix (right-handed, post-multiplied M = M * T).
class _Mat4 {
  _Mat4(this.m);

  factory _Mat4.identity() => _Mat4(Float64List.fromList([
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
      ]));

  final Float64List m;

  _Mat4 clone() => _Mat4(Float64List.fromList(m));

  void translate(double tx, double ty, double tz) {
    m[12] += m[0] * tx + m[4] * ty + m[8] * tz;
    m[13] += m[1] * tx + m[5] * ty + m[9] * tz;
    m[14] += m[2] * tx + m[6] * ty + m[10] * tz;
    m[15] += m[3] * tx + m[7] * ty + m[11] * tz;
  }

  void scale(double sx, double sy, double sz) {
    m[0] *= sx;
    m[1] *= sx;
    m[2] *= sx;
    m[3] *= sx;
    m[4] *= sy;
    m[5] *= sy;
    m[6] *= sy;
    m[7] *= sy;
    m[8] *= sz;
    m[9] *= sz;
    m[10] *= sz;
    m[11] *= sz;
  }

  void rotateX(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    for (int r = 0; r < 4; r++) {
      final c1 = m[4 + r];
      final c2 = m[8 + r];
      m[4 + r] = c1 * c + c2 * s;
      m[8 + r] = -c1 * s + c2 * c;
    }
  }

  void rotateY(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    for (int r = 0; r < 4; r++) {
      final c0 = m[r];
      final c2 = m[8 + r];
      m[r] = c0 * c - c2 * s;
      m[8 + r] = c0 * s + c2 * c;
    }
  }

  void rotateZ(double a) {
    final c = math.cos(a);
    final s = math.sin(a);
    for (int r = 0; r < 4; r++) {
      final c0 = m[r];
      final c1 = m[4 + r];
      m[r] = c0 * c + c1 * s;
      m[4 + r] = -c0 * s + c1 * c;
    }
  }

  _Vec3 transform(double x, double y, double z) => _Vec3(
        m[0] * x + m[4] * y + m[8] * z + m[12],
        m[1] * x + m[5] * y + m[9] * z + m[13],
        m[2] * x + m[6] * y + m[10] * z + m[14],
      );
}

class _Tri {
  _Tri(this.ax, this.ay, this.bx, this.by, this.cx, this.cy, this.z, this.color);
  final double ax, ay, bx, by, cx, cy;
  final double z;
  final int color;
}

class _MatStyle {
  const _MatStyle(
    this.color, {
    this.shininess = 32.0,
    this.specular = 0.25,
    this.unlit = false,
  });
  final Color color;
  final double shininess;
  final double specular;
  final bool unlit;
}

/// True 3D triangle mesh rasterizer + exact MicroDuck 12-DoF procedural rig
/// ported from ai-desktop-mate/src/characters/microduck/microduckModel.ts.
class MicroDuck3DPainter extends CustomPainter {
  MicroDuck3DPainter({
    required this.time,
    required this.actionState,
    required this.facingAngle,
    required this.tiltAngle,
    required this.flipAngle,
    required this.squashY,
    required this.velY,
    required this.blinkAmount,
    required this.beakOpen,
    required this.accentOrange,
    required this.eyeRingColor,
    this.bodyColor = const Color(0xFFF4F5F8),
    this.cameraPitch = 0.14,
    this.drawGroundShadow = true,
  });

  final double time;
  final DuckActionState actionState;
  final double facingAngle; // 3D Y-axis rotation in radians (0 = facing camera)
  final double tiltAngle;
  final double flipAngle;
  final double squashY;
  final double velY;
  final double blinkAmount; // 0 = open, 1 = closed
  final double beakOpen; // 0 = closed, 1 = open quacking
  final Color accentOrange;
  final Color eyeRingColor;
  final Color bodyColor;
  final double cameraPitch;
  final bool drawGroundShadow;

  // Studio 3-point lighting directions
  static final _keyLight = const _Vec3(0.45, 0.72, 0.58).normalized();
  static final _fillLight = const _Vec3(-0.68, 0.25, 0.45).normalized();
  static final _rimLight = const _Vec3(0.15, 0.45, -0.88).normalized();
  static final _viewDir = const _Vec3(0.0, 0.08, 1.0).normalized();
  static final _halfKey = (_keyLight + _viewDir).normalized();

  // Precomputed 2D profiles matching microduckModel.ts
  static final List<Offset> _torsoProfile = _makeRoundedRect(46, 17, 6.0, 3);
  static final List<Offset> _headRearProfile = _makeSolidArch(58, 36, 10);
  static final List<Offset> _facePlateProfile = _makeSolidArch(52, 30.5, 8);
  static final List<Offset> _upperBeakProfile = _makeRoundedRect(63, 38, 4.5, 2);
  static final List<Offset> _lowerBeakProfile = _makeRoundedRect(61.5, 36.5, 4.2, 2);
  static final List<Offset> _footUpperProfile = _makeRoundedRect(17.5, 24.5, 4.8, 2);
  static final List<Offset> _footSoleProfile = _makeRoundedRect(18.2, 25.2, 4.8, 2);
  static final List<Offset> _legLinkProfile = _makeRoundedRect(12.5, 31, 5.2, 2);
  static final List<Offset> _earProfile = _ensureCCW(const [
    Offset(-6, -2),
    Offset(6, -2),
    Offset(2.5, 11),
    Offset(-4.5, 9),
  ]);
  static final List<Offset> _wingProfile = _ensureCCW(const [
    Offset(-5.2, 1.5),
    Offset(5.8, 1.5),
    Offset(6.2, -6.5),
    Offset(2.2, -14.5),
    Offset(-4.5, -14.2),
    Offset(-8.2, -8.5),
    Offset(-7.6, -2.5),
  ]);

  static List<Offset> _ensureCCW(List<Offset> pts) {
    double area2 = 0;
    for (int i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      area2 += a.dx * b.dy - b.dx * a.dy;
    }
    return area2 < 0 ? pts.reversed.toList() : pts;
  }

  static List<Offset> _makeRoundedRect(double w, double h, double r, int seg) {
    final hw = w / 2;
    final hh = h / 2;
    final cr = math.min(r, math.min(hw, hh));
    final pts = <Offset>[];
    final corners = [
      (cx: hw - cr, cy: -hh + cr, a0: -math.pi / 2, a1: 0.0),
      (cx: hw - cr, cy: hh - cr, a0: 0.0, a1: math.pi / 2),
      (cx: -hw + cr, cy: hh - cr, a0: math.pi / 2, a1: math.pi),
      (cx: -hw + cr, cy: -hh + cr, a0: math.pi, a1: math.pi * 1.5),
    ];
    for (final c in corners) {
      for (int i = 0; i <= seg; i++) {
        final a = c.a0 + (c.a1 - c.a0) * (i / seg);
        pts.add(Offset(c.cx + math.cos(a) * cr, c.cy + math.sin(a) * cr));
      }
    }
    return _ensureCCW(pts);
  }

  static List<Offset> _makeSolidArch(double w, double h, int archSegs) {
    final hw = w / 2;
    final sh = h * 0.28;
    final ry = h - sh;
    final pts = <Offset>[Offset(-hw, 0), Offset(hw, 0)];
    for (int i = 0; i <= archSegs; i++) {
      final a = (i / archSegs) * math.pi;
      pts.add(Offset(math.cos(a) * hw, sh + math.sin(a) * ry));
    }
    return _ensureCCW(pts);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w * 0.5;
    final cy = h * 0.56;
    const cameraDist = 335.0;
    final focal = math.min(w, h) * 1.82;

    // Ground shadow when on floor
    if (drawGroundShadow &&
        (actionState == DuckActionState.idle ||
            actionState == DuckActionState.walking ||
            actionState == DuckActionState.happy ||
            actionState == DuckActionState.sleep)) {
      final shadowW = actionState == DuckActionState.sleep ? w * 0.54 : w * 0.46;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(cx, h * 0.915),
          width: shadowW,
          height: h * 0.072,
        ),
        Paint()..color = const Color(0x3C000000),
      );
    }

    // Materials matching microduckModel.ts
    final whiteMat = _MatStyle(bodyColor, shininess: 38, specular: 0.28);
    const innerFaceMat = _MatStyle(Color(0xFFDDE4EE), shininess: 24, specular: 0.16);
    final orangeMat = _MatStyle(accentOrange, shininess: 42, specular: 0.30);
    final camRingMat = _MatStyle(eyeRingColor, shininess: 55, specular: 0.38);
    const blackMat = _MatStyle(Color(0xFF1A1D24), shininess: 45, specular: 0.34);
    const silverMat = _MatStyle(Color(0xFFD0D5DD), shininess: 70, specular: 0.48);
    const lensMat = _MatStyle(Color(0xFF070B14), shininess: 90, specular: 0.85);
    const shutterMat = _MatStyle(Color(0xFF283447), shininess: 55, specular: 0.35);
    const glintMat = _MatStyle(Color(0xFFFFFFFF), unlit: true);
    const throatMat = _MatStyle(Color(0xFF3B0764), unlit: true);
    const tongueMat = _MatStyle(Color(0xFFFB7185), shininess: 26, specular: 0.20);

    final tris = <_Tri>[];

    final viewMat = _Mat4.identity()
      ..rotateX(cameraPitch)
      ..translate(0, -76, 0);

    int shadeColor(_Vec3 n, _MatStyle mat) {
      if (mat.unlit) return mat.color.toARGB32();
      final ndl = math.max(0.0, n.dot(_keyLight));
      final fill = math.max(0.0, n.dot(_fillLight)) * 0.32;
      final rim = math.max(0.0, n.dot(_rimLight)) * 0.22;
      final hemi = 0.26 + 0.18 * (n.y * 0.5 + 0.5);
      final spec = ndl > 0
          ? math.pow(math.max(0.0, n.dot(_halfKey)), mat.shininess).toDouble() *
              mat.specular
          : 0.0;

      final diff = (hemi + ndl * 0.68 + fill + rim).clamp(0.18, 1.22);
      final r = ((mat.color.r * diff + spec) * 255).round().clamp(0, 255);
      final g = ((mat.color.g * diff + spec) * 255).round().clamp(0, 255);
      final b = ((mat.color.b * diff + spec + fill * 0.05) * 255).round().clamp(0, 255);
      return (0xFF << 24) | (r << 16) | (g << 8) | b;
    }

    void pushTri(_Vec3 p0, _Vec3 p1, _Vec3 p2, _MatStyle mat) {
      final e1x = p1.x - p0.x, e1y = p1.y - p0.y, e1z = p1.z - p0.z;
      final e2x = p2.x - p0.x, e2y = p2.y - p0.y, e2z = p2.z - p0.z;
      var nx = e1y * e2z - e1z * e2y;
      var ny = e1z * e2x - e1x * e2z;
      var nz = e1x * e2y - e1y * e2x;
      final nLen = math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nLen < 1e-6) return;
      nx /= nLen;
      ny /= nLen;
      nz /= nLen;

      // Perspective camera vector from triangle center to camera (0, 0, cameraDist)
      final mx = (p0.x + p1.x + p2.x) / 3.0;
      final my = (p0.y + p1.y + p2.y) / 3.0;
      final mz = (p0.z + p1.z + p2.z) / 3.0;
      final vx = -mx, vy = -my, vz = cameraDist - mz;
      if (nx * vx + ny * vy + nz * vz <= 0) return;

      final z0 = cameraDist - p0.z;
      final z1 = cameraDist - p1.z;
      final z2 = cameraDist - p2.z;
      if (z0 < 20 || z1 < 20 || z2 < 20) return;

      final k0 = focal / z0;
      final k1 = focal / z1;
      final k2 = focal / z2;

      final col = shadeColor(_Vec3(nx, ny, nz), mat);
      tris.add(_Tri(
        cx + p0.x * k0,
        cy - p0.y * k0,
        cx + p1.x * k1,
        cy - p1.y * k1,
        cx + p2.x * k2,
        cy - p2.y * k2,
        mz,
        col,
      ));
    }

    void addQuad(_Vec3 p0, _Vec3 p1, _Vec3 p2, _Vec3 p3, _MatStyle mat) {
      pushTri(p0, p1, p2, mat);
      pushTri(p0, p2, p3, mat);
    }

    void addBox(_Mat4 m, double bw, double bh, double bd, _MatStyle mat) {
      final hx = bw * 0.5, hy = bh * 0.5, hz = bd * 0.5;
      final v0 = m.transform(-hx, -hy, hz);
      final v1 = m.transform(hx, -hy, hz);
      final v2 = m.transform(hx, hy, hz);
      final v3 = m.transform(-hx, hy, hz);
      final v4 = m.transform(-hx, -hy, -hz);
      final v5 = m.transform(hx, -hy, -hz);
      final v6 = m.transform(hx, hy, -hz);
      final v7 = m.transform(-hx, hy, -hz);

      addQuad(v0, v1, v2, v3, mat); // +Z
      addQuad(v5, v4, v7, v6, mat); // -Z
      addQuad(v1, v5, v6, v2, mat); // +X
      addQuad(v4, v0, v3, v7, mat); // -X
      addQuad(v3, v2, v6, v7, mat); // +Y
      addQuad(v4, v5, v1, v0, mat); // -Y
    }

    void addCylinder(
      _Mat4 m,
      double rTop,
      double rBot,
      double height,
      int segs,
      _MatStyle mat, {
      String axis = 'y',
    }) {
      final hh = height * 0.5;
      _Vec3 pt(double a, double b, double c) {
        if (axis == 'x') return m.transform(c, a, b);
        if (axis == 'z') return m.transform(a, b, c);
        return m.transform(a, c, b);
      }

      final topC = pt(0, 0, hh);
      final botC = pt(0, 0, -hh);
      final topRing = <_Vec3>[];
      final botRing = <_Vec3>[];
      for (int i = 0; i < segs; i++) {
        final a = (i / segs) * math.pi * 2;
        final ca = math.cos(a), sa = math.sin(a);
        topRing.add(pt(ca * rTop, sa * rTop, hh));
        botRing.add(pt(ca * rBot, sa * rBot, -hh));
      }
      for (int i = 0; i < segs; i++) {
        final n = (i + 1) % segs;
        if (axis == 'y') {
          addQuad(botRing[n], botRing[i], topRing[i], topRing[n], mat);
          pushTri(topC, topRing[n], topRing[i], mat);
          pushTri(botC, botRing[i], botRing[n], mat);
        } else {
          addQuad(botRing[i], botRing[n], topRing[n], topRing[i], mat);
          pushTri(topC, topRing[i], topRing[n], mat);
          pushTri(botC, botRing[n], botRing[i], mat);
        }
      }
    }

    void addExtrudedConvex(
      _Mat4 m,
      List<Offset> poly,
      double zStart,
      double zEnd,
      _MatStyle mat,
    ) {
      final n = poly.length;
      if (n < 3) return;
      double cx2 = 0, cy2 = 0;
      for (final p in poly) {
        cx2 += p.dx;
        cy2 += p.dy;
      }
      cx2 /= n;
      cy2 /= n;

      final frontC = m.transform(cx2, cy2, zEnd);
      final backC = m.transform(cx2, cy2, zStart);
      final front = [for (final p in poly) m.transform(p.dx, p.dy, zEnd)];
      final back = [for (final p in poly) m.transform(p.dx, p.dy, zStart)];

      for (int i = 0; i < n; i++) {
        final j = (i + 1) % n;
        pushTri(frontC, front[i], front[j], mat);
        pushTri(backC, back[j], back[i], mat);
        addQuad(back[i], back[j], front[j], front[i], mat);
      }
    }

    /// Hollow arch hood lip (exact match for makeHollowArch(62, 38.5, 4.6))
    void addHollowArchHood(
      _Mat4 m,
      double wOuter,
      double hOuter,
      double thickness,
      double zStart,
      double zEnd,
      int segs,
      _MatStyle mat,
    ) {
      final hwO = wOuter / 2;
      final hwI = hwO - thickness;
      final sh = hOuter * 0.28;
      final ryO = hOuter - sh;
      final ryI = hOuter - thickness - sh;

      final outerPts = <Offset>[Offset(hwO, 0)];
      final innerPts = <Offset>[Offset(hwI, 0)];
      for (int i = 0; i <= segs; i++) {
        final a = (i / segs) * math.pi;
        outerPts.add(Offset(math.cos(a) * hwO, sh + math.sin(a) * ryO));
        innerPts.add(Offset(math.cos(a) * hwI, sh + math.sin(a) * ryI));
      }
      outerPts.add(Offset(-hwO, 0));
      innerPts.add(Offset(-hwI, 0));

      for (int i = 0; i < outerPts.length - 1; i++) {
        final o0 = outerPts[i], o1 = outerPts[i + 1];
        final i0 = innerPts[i], i1 = innerPts[i + 1];

        final of0 = m.transform(o0.dx, o0.dy, zEnd);
        final of1 = m.transform(o1.dx, o1.dy, zEnd);
        final ob0 = m.transform(o0.dx, o0.dy, zStart);
        final ob1 = m.transform(o1.dx, o1.dy, zStart);

        final if0 = m.transform(i0.dx, i0.dy, zEnd);
        final if1 = m.transform(i1.dx, i1.dy, zEnd);
        final ib0 = m.transform(i0.dx, i0.dy, zStart);
        final ib1 = m.transform(i1.dx, i1.dy, zStart);

        addQuad(if0, of0, of1, if1, mat); // front lip
        addQuad(ob0, ib0, ib1, ob1, mat); // back cap
        addQuad(ob0, ob1, of1, of0, mat); // outer arch
        addQuad(ib1, ib0, if0, if1, mat); // inner recessed tunnel wall
      }
      // Bottom end caps of arch
      addQuad(
        m.transform(hwI, 0, zStart),
        m.transform(hwO, 0, zStart),
        m.transform(hwO, 0, zEnd),
        m.transform(hwI, 0, zEnd),
        mat,
      );
      addQuad(
        m.transform(-hwO, 0, zStart),
        m.transform(-hwI, 0, zStart),
        m.transform(-hwI, 0, zEnd),
        m.transform(-hwO, 0, zEnd),
        mat,
      );
    }

    void addSphere(
      _Mat4 m,
      double rx,
      double ry,
      double rz,
      int lat,
      int lon,
      _MatStyle mat,
    ) {
      for (int i = 0; i < lat; i++) {
        final p0 = -math.pi / 2 + math.pi * (i / lat);
        final p1 = -math.pi / 2 + math.pi * ((i + 1) / lat);
        final cp0 = math.cos(p0), sp0 = math.sin(p0);
        final cp1 = math.cos(p1), sp1 = math.sin(p1);
        for (int j = 0; j < lon; j++) {
          final t0 = math.pi * 2 * (j / lon);
          final t1 = math.pi * 2 * ((j + 1) / lon);
          final v00 = m.transform(cp0 * math.cos(t0) * rx, sp0 * ry, cp0 * math.sin(t0) * rz);
          final v10 = m.transform(cp0 * math.cos(t1) * rx, sp0 * ry, cp0 * math.sin(t1) * rz);
          final v11 = m.transform(cp1 * math.cos(t1) * rx, sp1 * ry, cp1 * math.sin(t1) * rz);
          final v01 = m.transform(cp1 * math.cos(t0) * rx, sp1 * ry, cp1 * math.sin(t0) * rz);
          addQuad(v00, v01, v11, v10, mat);
        }
      }
    }

    // ============ ANIMATION POSE (ported from microduckAnimation.ts) ============
    final clampedSquash = squashY.clamp(0.76, 1.28);
    final sxRoot = 1.0 / math.sqrt(clampedSquash);

    double hipsY = 66.0;
    double torsoPitchX = 0.0;
    double torsoRollZ = 0.0;
    double neckPitchX = 0.14 + math.sin(time * 2.2) * 0.035;
    double headYawY = math.sin(time * 1.1) * 0.08;
    double headRollZ = math.sin(time * 1.6) * 0.04;
    double legLX = 0, legRX = 0, kneeLX = 0, kneeRX = 0, footLX = 0, footRX = 0;
    double wingFlapL = -0.10 - math.sin(time * 2.4) * 0.035;
    double wingFlapR = 0.10 + math.sin(time * 2.4) * 0.035;
    double tailWagY = math.sin(time * 2.1) * 0.08;

    switch (actionState) {
      case DuckActionState.walking:
        final step = math.sin(time * 11.5);
        hipsY = 66.0 + math.sin(time * 23.0).abs() * 3.5;
        torsoPitchX = 0.10;
        torsoRollZ = step * 0.07;
        legLX = step * 0.44;
        legRX = -step * 0.44;
        kneeLX = math.max(0.0, -step) * 0.40;
        kneeRX = math.max(0.0, step) * 0.40;
        footLX = -legLX * 0.55;
        footRX = -legRX * 0.55;
        wingFlapL = -0.22 - step * 0.14;
        wingFlapR = 0.22 - step * 0.14;
        neckPitchX = 0.18 + math.sin(time * 11.5) * 0.05;
        headYawY = 0.0;
      case DuckActionState.grabbed:
        final kick = math.sin(time * 18.0);
        final flutter = math.sin(time * 26.0);
        hipsY = 66.0 + math.sin(time * 12.0) * 2.0;
        torsoPitchX = -0.08 + math.sin(time * 9.0) * 0.06;
        torsoRollZ = tiltAngle * 0.6;
        legLX = 0.25 + kick * 0.52;
        legRX = 0.25 - kick * 0.52;
        kneeLX = -0.42 - math.max(0.0, kick) * 0.40;
        kneeRX = -0.42 - math.max(0.0, -kick) * 0.40;
        footLX = 0.32 + kick * 0.24;
        footRX = 0.32 - kick * 0.24;
        neckPitchX = -0.16 + math.sin(time * 14.0) * 0.08;
        wingFlapL = -0.82 - flutter * 0.38;
        wingFlapR = 0.82 + flutter * 0.38;
        tailWagY = math.sin(time * 20.0) * 0.32;
        headYawY = math.sin(time * 10.0) * 0.18;
      case DuckActionState.airborne:
        final vyNorm = (velY / 700.0).clamp(-1.0, 1.0);
        torsoPitchX = -vyNorm * 0.20;
        torsoRollZ = tiltAngle * 0.7;
        if (vyNorm < 0) {
          legLX = -0.32;
          legRX = -0.22;
          kneeLX = -0.45;
          kneeRX = -0.45;
        } else {
          final flail = math.sin(time * 16.0) * 0.18;
          legLX = 0.25 + flail;
          legRX = -0.18 - flail;
          kneeLX = -0.22;
          kneeRX = -0.22;
        }
        wingFlapL = -0.68 - math.sin(time * 20.0) * 0.28;
        wingFlapR = 0.68 + math.sin(time * 20.0) * 0.28;
      case DuckActionState.backflip:
        torsoPitchX = -0.25;
        legLX = -0.55;
        legRX = -0.55;
        kneeLX = -0.75;
        kneeRX = -0.75;
        wingFlapL = -0.95;
        wingFlapR = 0.95;
      case DuckActionState.sleep:
        hipsY = 53.0 + math.sin(time * 1.8) * 1.6;
        torsoPitchX = 0.22;
        neckPitchX = 0.38 + math.sin(time * 1.8) * 0.04;
        legLX = -0.52;
        legRX = -0.52;
        kneeLX = 0.92;
        kneeRX = 0.92;
        footLX = -0.40;
        footRX = -0.40;
        wingFlapL = -0.05;
        wingFlapR = 0.05;
        headYawY = 0.0;
      case DuckActionState.happy:
        hipsY = 66.0 + math.sin(time * 14.0).abs() * 8.0;
        wingFlapL = -0.72 - math.sin(time * 16.0) * 0.24;
        wingFlapR = 0.72 + math.sin(time * 16.0) * 0.24;
        tailWagY = math.sin(time * 16.0) * 0.28;
      case DuckActionState.idle:
        hipsY = 66.0 + math.sin(time * 2.5) * 1.4;
    }

    // ============ HIERARCHICAL 3D RIG (EXACT microduckModel.ts) ============
    final mRoot = viewMat.clone();
    if (flipAngle.abs() > 0.001) {
      mRoot.translate(0, 74, 0);
      mRoot.rotateY(facingAngle);
      mRoot.rotateX(-flipAngle);
      mRoot.translate(0, -74, 0);
    } else {
      mRoot.rotateZ(tiltAngle * 0.45);
      mRoot.rotateY(facingAngle);
    }
    mRoot.scale(sxRoot, clampedSquash, sxRoot);

    // 1. HIPS
    final mHips = mRoot.clone()..translate(0, hipsY, 0);
    addBox(mHips.clone()..translate(0, -6, 0), 34, 12, 18, blackMat);

    for (final sx in [-7.8, 7.8]) {
      addBox(mHips.clone()..translate(sx, -8, 1), 11.5, 16, 17, blackMat);
      addBox(mHips.clone()..translate(sx, -6, 9), 9.5, 10, 6, silverMat);
      addCylinder(
        mHips.clone()..translate(sx, -6, 11.6),
        5.8,
        5.8,
        3.2,
        12,
        silverMat,
        axis: 'z',
      );
      addCylinder(
        mHips.clone()..translate(sx, -6, 12.1),
        2.0,
        2.0,
        3.0,
        8,
        blackMat,
        axis: 'z',
      );
    }

    // 2. TORSO
    final mTorso = mHips.clone()
      ..translate(0, 6, 0)
      ..rotateX(torsoPitchX)
      ..rotateZ(torsoRollZ);

    addExtrudedConvex(
      mTorso.clone()..translate(0, 8, 0),
      _torsoProfile,
      -16,
      16,
      whiteMat,
    );
    addBox(mTorso.clone()..translate(0, 15, 7), 20, 9, 14, whiteMat);

    // Winglets (left = -1, right = +1)
    for (final side in [-1.0, 1.0]) {
      final flap = side < 0 ? wingFlapL : wingFlapR;
      final mWing = mTorso.clone()
        ..translate(side * 24.4, 11.5, 1.2)
        ..rotateZ(flap);
      addCylinder(mWing, 3.0, 3.0, 2.4, 8, silverMat, axis: 'x');
      final mWingMesh = mWing.clone()
        ..translate(side * 1.6, -1.0, -1.2)
        ..rotateY(math.pi / 2);
      addExtrudedConvex(mWingMesh, _wingProfile, -1.4, 1.4, whiteMat);
      addBox(
        mWing.clone()
          ..translate(side * 2.3, -11.2, -2.6)
          ..rotateX(0.28),
        1.8,
        4.8,
        8.2,
        orangeMat,
      );
    }

    // Tail
    final mTail = mTorso.clone()
      ..translate(0, 9.5, -17.2)
      ..rotateY(tailWagY);
    addBox(
      mTail.clone()
        ..translate(0, 1.4, -2.6)
        ..rotateX(0.38),
      12,
      6.2,
      7.5,
      whiteMat,
    );
    addBox(
      mTail.clone()
        ..translate(0, 4.0, -5.8)
        ..rotateX(0.56),
      8.6,
      3.6,
      5.2,
      orangeMat,
    );

    // 3. NECK (2 mechanical servo segments)
    final mNeck = mTorso.clone()
      ..translate(0, 15, 5)
      ..rotateX(neckPitchX);

    for (final seg in [(y: 0.0, tx: -0.05), (y: 16.0, tx: -0.14)]) {
      final mSeg = mNeck.clone()
        ..translate(0, seg.y, 0)
        ..rotateX(seg.tx);
      addBox(mSeg.clone()..translate(0, 7.5, 0), 13.5, 15, 13.5, blackMat);
      for (final sideX in [-7.3, 7.3]) {
        addBox(mSeg.clone()..translate(sideX, 7.5, 0), 1.6, 12, 9, silverMat);
        addCylinder(
          mSeg.clone()..translate(sideX, 1, 0),
          4.8,
          4.8,
          1.8,
          10,
          silverMat,
          axis: 'x',
        );
      }
      addBox(mSeg.clone()..translate(-2, 8, 6.9), 6, 7, 1, silverMat);
    }
    addCylinder(
      mNeck.clone()..translate(0, 32, -2),
      5.5,
      5.5,
      16,
      10,
      silverMat,
      axis: 'x',
    );

    // 4. HEAD (iconic MicroDuck white arched hood + recessed face + 3D cyclops camera + orange beak!)
    final mHead = mNeck.clone()
      ..translate(0, 34, 4)
      ..rotateY(headYawY)
      ..rotateZ(headRollZ);

    addExtrudedConvex(mHead, _headRearProfile, -20.0, 6.0, whiteMat);
    addHollowArchHood(mHead, 62, 38.5, 4.6, 5.5, 17.5, 12, whiteMat);
    addExtrudedConvex(mHead, _facePlateProfile, 5.5, 7.7, innerFaceMat);

    // 3D Cyclops Camera Eye at (-2.5, 18.5, 8.2)
    final mEye = mHead.clone()..translate(-2.5, 18.5, 8.2);
    addCylinder(mEye.clone()..translate(0, 0, 0.2), 8.6, 9.0, 4.4, 16, camRingMat, axis: 'z');
    addCylinder(mEye.clone()..translate(0, 0, 0.7), 5.3, 5.3, 4.6, 14, blackMat, axis: 'z');
    addSphere(mEye.clone()..translate(0, 0, 2.2), 4.2, 4.2, 2.0, 5, 10, lensMat);
    if (blinkAmount < 0.55) {
      addSphere(mEye.clone()..translate(-1.3, 1.4, 3.8), 1.0, 1.0, 0.6, 3, 6, glintMat);
    }
    if (blinkAmount > 0.05) {
      final lidH = 4.6 * blinkAmount;
      addBox(mEye.clone()..translate(0, 4.6 - lidH * 0.5, 3.6), 9.6, lidH, 1.4, shutterMat);
      addBox(mEye.clone()..translate(0, -4.6 + lidH * 0.5, 3.6), 9.6, lidH, 1.4, shutterMat);
    }

    // Small black IR sensor slot next to eye
    addBox(mHead.clone()..translate(13, 13.5, 8.3), 7.5, 3.2, 1.6, blackMat);

    // Upper orange duck bill
    final mUpperBeak = mHead.clone()
      ..translate(0, 1.4, -12)
      ..rotateX(-beakOpen * 0.12)
      ..translate(0, 0, 11.5)
      ..rotateX(math.pi / 2);
    addExtrudedConvex(mUpperBeak, _upperBeakProfile, -1.6, 1.6, orangeMat);

    // Lower orange duck bill (opens when talking/quacking!)
    final mLowerBeakPivot = mHead.clone()
      ..translate(0, -1.8, -12)
      ..rotateX(beakOpen * 0.34);
    final mLowerBeakGeo = mLowerBeakPivot.clone()
      ..translate(0, 0, 11.5)
      ..rotateX(math.pi / 2);
    addExtrudedConvex(mLowerBeakGeo, _lowerBeakProfile, -1.5, 1.5, orangeMat);
    if (beakOpen > 0.05) {
      addBox(mLowerBeakPivot.clone()..translate(0, 1.0, 12.5), 52, 1.2, 28, throatMat);
      addBox(mLowerBeakPivot.clone()..translate(0, 1.6, 13.5), 32, 1.4, 18, tongueMat);
    }

    // Orange trapezoidal ears on both sides of head
    for (final side in [-1.0, 1.0]) {
      final mEar = mHead.clone()
        ..translate(side * 30.8, 1.5, -5)
        ..rotateY(side * math.pi / 2);
      addExtrudedConvex(mEar, _earProfile, 0, 2.4, orangeMat);
      for (final dot in [
        (y: 2.0, z: 1.5),
        (y: 6.2, z: -1.0),
        (y: 1.5, z: -3.0),
      ]) {
        addBox(
          mHead.clone()..translate(side * 33.4, 1.5 + dot.y, -5 + dot.z),
          1.2,
          1.6,
          1.6,
          blackMat,
        );
      }
    }

    // 5. TWO REVERSE-JOINTED BDX DUCK LEGS
    for (final leg in [
      (side: -1.0, hx: legLX, kx: kneeLX, fx: footLX),
      (side: 1.0, hx: legRX, kx: kneeRX, fx: footRX),
    ]) {
      final mHip = mHips.clone()
        ..translate(leg.side * 16.5, -6, 1)
        ..rotateX(leg.hx);

      addBox(mHip.clone()..translate(0, -4, -1), 10, 14, 12, blackMat);
      addBox(
        mHip.clone()
          ..translate(0, -11, -4.5)
          ..rotateX(0.39),
        8,
        25,
        9,
        blackMat,
      );
      addExtrudedConvex(
        mHip.clone()
          ..translate(leg.side * 6.5, -11, -4.5)
          ..rotateX(0.39)
          ..rotateY(math.pi / 2),
        _legLinkProfile,
        -1.8,
        1.8,
        whiteMat,
      );

      final mKnee = mHip.clone()
        ..translate(0, -22, -9)
        ..rotateX(leg.kx);

      addBox(
        mKnee.clone()
          ..translate(0, -7, 2.8)
          ..rotateX(-0.34),
        8.5,
        16,
        8,
        silverMat,
      );
      addBox(
        mKnee.clone()
          ..translate(0, -18, 6.2)
          ..rotateX(-0.34),
        11.5,
        15.5,
        13.5,
        blackMat,
      );
      addBox(
        mKnee.clone()
          ..translate(leg.side * -1.8, -17.5, 13.1)
          ..rotateX(-0.34),
        3.2,
        4.6,
        1.4,
        whiteMat,
      );

      final mFoot = mKnee.clone()
        ..translate(0, -26, 9)
        ..rotateX(leg.fx);

      addBox(mFoot.clone()..translate(0, -1.5, 0), 15.5, 7, 13, orangeMat);
      addCylinder(mFoot.clone()..translate(0, -0.5, 0), 3.6, 3.6, 16.8, 10, silverMat, axis: 'x');

      addExtrudedConvex(
        mFoot.clone()
          ..translate(0, -6.0, 2.2)
          ..rotateX(math.pi / 2),
        _footUpperProfile,
        -2.7,
        2.7,
        orangeMat,
      );
      addExtrudedConvex(
        mFoot.clone()
          ..translate(0, -10.1, 2.2)
          ..rotateX(math.pi / 2),
        _footSoleProfile,
        -1.8,
        1.8,
        camRingMat,
      );
    }

    // ============ DEPTH SORT & SINGLE GPU DRAW CALL ============
    tris.sort((a, b) => a.z.compareTo(b.z));

    final count = tris.length;
    if (count == 0) return;

    final positions = Float32List(count * 6);
    final colors = Int32List(count * 3);
    int pi = 0;
    int ci = 0;
    for (int i = 0; i < count; i++) {
      final t = tris[i];
      positions[pi++] = t.ax;
      positions[pi++] = t.ay;
      positions[pi++] = t.bx;
      positions[pi++] = t.by;
      positions[pi++] = t.cx;
      positions[pi++] = t.cy;
      colors[ci++] = t.color;
      colors[ci++] = t.color;
      colors[ci++] = t.color;
    }

    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      positions,
      colors: colors,
    );
    canvas.drawVertices(
      vertices,
      BlendMode.modulate,
      Paint()..color = Colors.white,
    );

    // Floating Zzz sleep indicator
    if (actionState == DuckActionState.sleep) {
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
      tp.paint(canvas, Offset(cx + w * 0.16, h * 0.18 - floatOffset));
    }
  }

  @override
  bool shouldRepaint(covariant MicroDuck3DPainter oldDelegate) => true;
}
