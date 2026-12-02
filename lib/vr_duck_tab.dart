import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mate_app/micro_duck_3d_engine.dart';
import 'package:sensors_plus/sensors_plus.dart';

class _DustPuff {
  _DustPuff(this.x, this.z, this.vx, this.vz, this.bornAt);
  final double x;
  final double z;
  final double vx;
  final double vz;
  final double bornAt;
}

class _ProjectedPoint {
  const _ProjectedPoint(this.pos, this.scale, this.depth);
  final Offset pos;
  final double scale;
  final double depth;
}

/// Interactive AR Passthrough + Stereo VR 3D world where MicroDuck lives and
/// interacts on the user's real desk/floor using camera & gyro/accelerometer.
class VrDuckTab extends StatefulWidget {
  const VrDuckTab({
    super.key,
    required this.accentOrange,
    required this.eyeRingColor,
    required this.themeName,
  });

  final Color accentOrange;
  final Color eyeRingColor;
  final String themeName;

  @override
  State<VrDuckTab> createState() => _VrDuckTabState();
}

class _VrDuckTabState extends State<VrDuckTab>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _rng = math.Random();

  // Camera state
  CameraController? _cameraController;
  bool _cameraReady = false;
  bool _cameraInitializing = false;
  String? _cameraError;

  // Sensor fusion state (camera pose in world meters)
  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  final Stopwatch _gyroWatch = Stopwatch()..start();
  int _lastGyroUs = 0;
  double _camYaw = 0.0;
  double _camPitch = 0.34;
  double _camRoll = 0.0;
  double _manualYawOffset = 0.0;
  static const double _camHeight = 0.72; // meters above floor/desk
  double _lastShakeAt = -10.0;

  // MicroDuck 3D world physics (meters; Y=0 is the real floor/desk)
  double _duckX = 0.0;
  double _duckY = 0.55; // drops in on entry!
  double _duckZ = 1.55;
  double _duckVelX = 0.0;
  double _duckVelY = 0.0;
  double _duckVelZ = 0.0;
  double _duckWorldYaw = 0.0; // 0 = facing camera (-Z)
  double _duckTargetYaw = 0.0;
  double _duckScale = 1.0;

  // Walk target & AI state
  double? _targetX;
  double? _targetZ;
  double _tapRippleAt = -10.0;
  double _nextAutoAiAt = 2.2;
  bool _autoRoam = true;
  bool _showGrid = true;
  bool _stereoVrMode = false;

  // Animation state
  double _time = 0.0;
  double _lastTickTime = 0.0;
  double _squashY = 1.0;
  double _backflipProgress = 1.0;
  double _flipAngle = 0.0;
  double _happyUntil = 0.0;
  double _sleepUntil = 0.0;
  double _beakTalkTimer = 0.0;

  // Natural double-blink
  double _blinkTimer = 0.0;
  double _nextBlinkDelay = 2.6;
  double _activeBlinkProgress = -1.0;
  bool _queuedSecondBlink = false;
  double _blinkAmount = 0.0;

  // Speech & floor dust particles
  String? _speechText;
  Timer? _speechTimer;
  double _lastTapDuckAt = -10.0;
  final List<_DustPuff> _dustPuffs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
    _initSensors();
    _ticker = createTicker(_onTick)..start();
    _showSpeech('Chạm lên bàn hoặc sàn để gọi mình tới! 🦆');
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _speechTimer?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (controller != null && controller.value.isInitialized) {
        controller.dispose();
        _cameraController = null;
        if (mounted) setState(() => _cameraReady = false);
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_cameraController == null && !_cameraInitializing) {
        _initCamera();
      }
    }
  }

  Future<void> _initCamera() async {
    if (_cameraInitializing) return;
    _cameraInitializing = true;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _cameraError = 'Không tìm thấy camera trên thiết bị';
            _cameraReady = false;
          });
        }
        return;
      }

      final rearCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        rearCam,
        ResolutionPreset.medium,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      _cameraController = controller;
      setState(() {
        _cameraReady = true;
        _cameraError = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _cameraReady = false;
          _cameraError = 'Chưa có quyền Camera ($e)';
        });
      }
    } finally {
      _cameraInitializing = false;
    }
  }

  void _initSensors() {
    _accelSub = accelerometerEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(
      (event) {
        // Android coords: +Y up along screen, +Z out of screen toward user.
        final mag = math.sqrt(
          event.x * event.x + event.y * event.y + event.z * event.z,
        );
        if (mag < 1.0) return;

        final rawPitch = math.atan2(event.z, event.y).clamp(-0.22, 1.25);
        final rawRoll = math
            .atan2(event.x, math.sqrt(event.y * event.y + event.z * event.z))
            .clamp(-0.6, 0.6);

        _camPitch = _camPitch * 0.86 + rawPitch * 0.14;
        _camRoll = _camRoll * 0.86 + rawRoll * 0.14;

        // Shake detection -> startle MicroDuck!
        if ((mag - 9.81).abs() > 8.5 && (_time - _lastShakeAt) > 1.6) {
          _lastShakeAt = _time;
          if (_duckY <= 0.08) {
            _duckVelY = 1.55;
            _sleepUntil = 0;
            _squashY = 1.22;
            _showSpeech('Động đất à?! 😵');
          }
        }
      },
      onError: (_) {},
    );

    _gyroSub = gyroscopeEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(
      (event) {
        final nowUs = _gyroWatch.elapsedMicroseconds;
        final dtGyro = _lastGyroUs == 0
            ? 0.02
            : ((nowUs - _lastGyroUs) / 1e6).clamp(0.001, 0.08);
        _lastGyroUs = nowUs;

        // Integrate gravity-aligned yaw rate around world vertical axis
        final yawRate =
            -(event.y * math.cos(_camPitch) + event.z * math.sin(_camPitch));
        if (yawRate.abs() > 0.025) {
          _camYaw += yawRate * dtGyro;
        }
      },
      onError: (_) {},
    );
  }

  double get _effectiveCamYaw => _camYaw + _manualYawOffset;

  _ProjectedPoint? _project3D(
    double wx,
    double wy,
    double wz,
    Size viewSize, {
    double eyeOffsetX = 0.0,
  }) {
    final yaw = _effectiveCamYaw;
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);
    final cp = math.cos(_camPitch);
    final sp = math.sin(_camPitch);
    final cr = math.cos(_camRoll);
    final sr = math.sin(_camRoll);

    // Camera-relative coords (world Y=0 is floor, camera at Y=_camHeight)
    final rx = wx;
    final ry = wy - _camHeight;
    final rz = wz;

    // 1. Yaw around world Y
    final x1 = rx * cy - rz * sy - eyeOffsetX;
    final y1 = ry;
    final z1 = rx * sy + rz * cy;

    // 2. Pitch
    final x2 = x1;
    final y2 = y1 * cp + z1 * sp;
    final z2 = -y1 * sp + z1 * cp;

    // 3. Roll
    final x3 = x2 * cr + y2 * sr;
    final y3 = -x2 * sr + y2 * cr;
    final z3 = z2;

    if (z3 < 0.22) return null;

    final focal = math.min(viewSize.width, viewSize.height) * 1.12;
    final px = viewSize.width * 0.5 + (x3 / z3) * focal;
    final py = viewSize.height * 0.5 - (y3 / z3) * focal;
    return _ProjectedPoint(Offset(px, py), focal / z3, z3);
  }

  ({double x, double z}) _raycastToFloor(Offset tap, Size viewSize) {
    final focal = math.min(viewSize.width, viewSize.height) * 1.12;
    final x3 = (tap.dx - viewSize.width * 0.5) / focal;
    final y3 = (viewSize.height * 0.5 - tap.dy) / focal;
    const z3 = 1.0;

    final yaw = _effectiveCamYaw;
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);
    final cp = math.cos(_camPitch);
    final sp = math.sin(_camPitch);
    final cr = math.cos(_camRoll);
    final sr = math.sin(_camRoll);

    // Inverse roll
    final x2 = x3 * cr - y3 * sr;
    final y2 = x3 * sr + y3 * cr;
    const z2 = z3;

    // Inverse pitch
    final x1 = x2;
    final y1 = y2 * cp - z2 * sp;
    final z1 = y2 * sp + z2 * cp;

    // Inverse yaw
    final dx = x1 * cy + z1 * sy;
    final dy = y1;
    final dz = -x1 * sy + z1 * cy;

    if (dy >= -0.08) {
      // User tapped near/above horizon: place target 2.4m ahead in that azimuth
      final horizLen = math.max(0.001, math.sqrt(dx * dx + dz * dz));
      return (x: (dx / horizLen) * 2.4, z: (dz / horizLen) * 2.4);
    }

    final t = (-_camHeight / dy).clamp(0.6, 4.2);
    return (x: dx * t, z: dz * t);
  }

  double _stepNaturalBlink(double dt) {
    if (_time < _sleepUntil) {
      _activeBlinkProgress = -1;
      _queuedSecondBlink = false;
      return 1.0;
    }

    if (_activeBlinkProgress >= 0) {
      final speed = _queuedSecondBlink ? 7.8 : 6.8;
      _activeBlinkProgress += dt * speed;
      if (_activeBlinkProgress >= 1.0) {
        if (_queuedSecondBlink) {
          _queuedSecondBlink = false;
          _activeBlinkProgress = 0.0;
        } else {
          _activeBlinkProgress = -1;
          _nextBlinkDelay = 2.3 + _rng.nextDouble() * 3.1;
          _blinkTimer = 0;
        }
        return 0.0;
      }
      return math.sin(_activeBlinkProgress * math.pi);
    }

    _blinkTimer += dt;
    if (_blinkTimer >= _nextBlinkDelay) {
      _activeBlinkProgress = 0.0;
      _queuedSecondBlink = _rng.nextDouble() < 0.22;
    }
    return 0.0;
  }

  void _spawnLandingDust(double x, double z) {
    for (int i = 0; i < 8; i++) {
      final a = (i / 8.0) * math.pi * 2 + _rng.nextDouble() * 0.4;
      final spd = 0.28 + _rng.nextDouble() * 0.22;
      _dustPuffs.add(_DustPuff(x, z, math.cos(a) * spd, math.sin(a) * spd, _time));
    }
  }

  void _showSpeech(String text) {
    _speechTimer?.cancel();
    _beakTalkTimer = 0.65;
    setState(() => _speechText = text);
    _speechTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _speechText = null);
    });
  }

  void _triggerJump() {
    _sleepUntil = 0;
    if (_duckY <= 0.06) {
      _duckVelY = 1.85;
      _squashY = 1.22;
      _happyUntil = _time + 0.9;
      _showSpeech('Quack! 🦆');
    }
  }

  void _triggerBackflip() {
    _sleepUntil = 0;
    _targetX = null;
    _targetZ = null;
    _backflipProgress = 0.0;
    _duckVelY = 2.25;
    _squashY = 1.22;
    _showSpeech('AR Backflip!! 🤸✨');
  }

  void _recenterDuck() {
    _camYaw = 0.0;
    _manualYawOffset = 0.0;
    _targetX = null;
    _targetZ = null;
    _sleepUntil = 0;
    _duckX = 0.0;
    _duckY = 0.65;
    _duckZ = 1.50;
    _duckVelX = 0.0;
    _duckVelY = 0.0;
    _duckVelZ = 0.0;
    _duckWorldYaw = 0.0;
    _duckTargetYaw = 0.0;
    _showSpeech('Mình ngay trước mặt bạn nè! 👋');
  }

  void _onTapFloor(TapDownDetails details, Size viewSize) {
    final hit = _raycastToFloor(details.localPosition, viewSize);
    _sleepUntil = 0;
    _targetX = hit.x;
    _targetZ = hit.z;
    _tapRippleAt = _time;
    _nextAutoAiAt = _time + 4.0;
  }

  void _onTapDuck() {
    if (_time - _lastTapDuckAt < 0.30) {
      _lastTapDuckAt = -10.0;
      _triggerBackflip();
    } else {
      _lastTapDuckAt = _time;
      _triggerJump();
    }
  }

  void _onTick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1e6;
    final dt = (now - _lastTickTime).clamp(0.0, 0.05);
    _lastTickTime = now;
    _time = now;

    if (_beakTalkTimer > 0) {
      _beakTalkTimer = math.max(0.0, _beakTalkTimer - dt);
    }

    _squashY += (1.0 - _squashY) * (1.0 - math.exp(-14.0 * dt));
    _blinkAmount = _stepNaturalBlink(dt);

    // Prune expired dust puffs
    _dustPuffs.removeWhere((p) => _time - p.bornAt > 0.55);

    // Backflip spin
    if (_backflipProgress < 1.0) {
      _backflipProgress = (_backflipProgress + dt * 1.45).clamp(0.0, 1.0);
      _flipAngle = _backflipProgress * math.pi * 2.0;
      if (_backflipProgress >= 1.0) _flipAngle = 0.0;
    }

    // 3D Gravity & Vertical Bounce on real floor (Y = 0)
    if (_duckY > 0.0 || _duckVelY > 0.0) {
      _duckVelY -= 6.2 * dt;
      _duckY += _duckVelY * dt;
      _duckX += _duckVelX * dt;
      _duckZ += _duckVelZ * dt;

      if (_duckY <= 0.0) {
        _duckY = 0.0;
        if (_duckVelY < -1.1) {
          _spawnLandingDust(_duckX, _duckZ);
          _duckVelY = -_duckVelY * 0.42;
          _squashY = 0.76;
        } else {
          _duckVelY = 0.0;
          _duckVelX = 0.0;
          _duckVelZ = 0.0;
        }
      }
    }

    // Walk toward tapped real-world target
    if (_targetX != null && _targetZ != null && _duckY <= 0.05) {
      final dx = _targetX! - _duckX;
      final dz = _targetZ! - _duckZ;
      final dist = math.sqrt(dx * dx + dz * dz);
      if (dist > 0.09) {
        const walkSpeed = 0.78; // m/s
        final step = math.min(dist, walkSpeed * dt);
        _duckX += (dx / dist) * step;
        _duckZ += (dz / dist) * step;
        _duckTargetYaw = math.atan2(dx, -dz);
      } else {
        _targetX = null;
        _targetZ = null;
        // Turn toward user when arriving!
        _duckTargetYaw = math.atan2(-_duckX, _duckZ);
        if (_time - _tapRippleAt < 4.5) {
          _duckVelY = 1.25;
          _squashY = 1.18;
          _happyUntil = _time + 0.85;
          _showSpeech('Tới rồi nè! Quack! 🦆');
        }
      }
    } else if (_autoRoam && _duckY <= 0.05 && _time >= _nextAutoAiAt) {
      // Autonomous exploration around user's real room
      final roll = _rng.nextDouble();
      if (roll < 0.52) {
        final angle = _effectiveCamYaw + (_rng.nextDouble() - 0.5) * 1.4;
        final radius = 0.95 + _rng.nextDouble() * 1.55;
        _targetX = math.sin(angle) * radius;
        _targetZ = math.cos(angle) * radius;
        _sleepUntil = 0;
        _nextAutoAiAt = _time + 3.5 + _rng.nextDouble() * 2.5;
      } else if (roll < 0.74) {
        _triggerJump();
        _nextAutoAiAt = _time + 2.6;
      } else if (roll < 0.88) {
        _triggerBackflip();
        _nextAutoAiAt = _time + 3.2;
      } else {
        _sleepUntil = _time + 4.5;
        _showSpeech('Nghỉ chút nha... Zzz 😴');
        _nextAutoAiAt = _time + 5.0;
      }
    }

    // Shortest-angle smooth 3D yaw interpolation
    var diff = _duckTargetYaw - _duckWorldYaw;
    while (diff > math.pi) {
      diff -= math.pi * 2;
    }
    while (diff < -math.pi) {
      diff += math.pi * 2;
    }
    _duckWorldYaw += diff * (1.0 - math.exp(-10.0 * dt));

    if (mounted) setState(() {});
  }

  DuckActionState get _currentActionState {
    if (_backflipProgress < 1.0) return DuckActionState.backflip;
    if (_duckY > 0.05 || _duckVelY.abs() > 0.1) return DuckActionState.airborne;
    if (_time < _sleepUntil) return DuckActionState.sleep;
    if (_time < _happyUntil) return DuckActionState.happy;
    if (_targetX != null && _targetZ != null) return DuckActionState.walking;
    return DuckActionState.idle;
  }

  double _computeRelativeFacingAngle() {
    final yaw = _effectiveCamYaw;
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);

    // Duck position in camera-yaw space
    final x1 = _duckX * cy - _duckZ * sy;
    final z1 = _duckX * sy + _duckZ * cy;

    // Duck world forward vector (0 = -Z toward camera at origin)
    final fx = math.sin(_duckWorldYaw);
    final fz = -math.cos(_duckWorldYaw);

    // Rotate forward into camera-yaw space
    final fcx = fx * cy - fz * sy;
    final fcz = fx * sy + fz * cy;

    final alongZ = fcx * (-x1) + fcz * (-z1);
    final alongX = fcx * z1 + fcz * (-x1);
    return math.atan2(alongX, alongZ);
  }

  Widget _buildCameraBackdrop(Size viewSize) {
    final controller = _cameraController;
    if (_cameraReady && controller != null && controller.value.isInitialized) {
      final previewSize = controller.value.previewSize;
      final isPortrait = viewSize.width < viewSize.height;
      final double childW;
      final double childH;
      if (previewSize != null) {
        childW = isPortrait ? previewSize.height : previewSize.width;
        childH = isPortrait ? previewSize.width : previewSize.height;
      } else {
        childW = viewSize.width;
        childH = viewSize.height;
      }
      return SizedBox.expand(
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: childW,
              height: childH,
              child: CameraPreview(controller),
            ),
          ),
        ),
      );
    }

    // Fallback virtual 3D sky room when camera unavailable/denied
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF334155)],
        ),
      ),
      child: _cameraError == null
          ? const SizedBox.expand()
          : Align(
              alignment: const Alignment(0, -0.55),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 24),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.videocam_off, color: Colors.white70, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _cameraError!,
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: _initCamera,
                      child: const Text('Bật Camera'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildEyeViewport(Size viewSize, {double eyeOffsetX = 0.0}) {
    final footProj = _project3D(
      _duckX,
      0.0,
      _duckZ,
      viewSize,
      eyeOffsetX: eyeOffsetX,
    );
    final duckProj = _project3D(
      _duckX,
      _duckY,
      _duckZ,
      viewSize,
      eyeOffsetX: eyeOffsetX,
    );

    final beakOpen = _beakTalkTimer > 0
        ? (0.35 + 0.65 * math.sin(_time * 26).abs())
        : 0.0;

    final horizDist = math.max(0.25, math.sqrt(_duckX * _duckX + _duckZ * _duckZ));
    final dynamicPitch =
        math.atan2(_camHeight - _duckY, horizDist).clamp(-0.18, 0.72);

    Widget? duckWidget;
    Widget? speechWidget;
    if (duckProj != null) {
      final duckH = (0.44 * _duckScale * duckProj.scale * 1.32)
          .clamp(44.0, viewSize.height * 0.85);
      final duckW = duckH * 0.85;
      final left = duckProj.pos.dx - duckW * 0.5;
      final top = duckProj.pos.dy - duckH * 0.915;

      duckWidget = Positioned(
        left: left,
        top: top,
        width: duckW,
        height: duckH,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _onTapDuck,
          child: CustomPaint(
            painter: MicroDuck3DPainter(
              time: _time,
              actionState: _currentActionState,
              facingAngle: _computeRelativeFacingAngle(),
              tiltAngle: 0,
              flipAngle: _flipAngle,
              squashY: _squashY,
              velY: _duckVelY * 320,
              blinkAmount: _blinkAmount,
              beakOpen: beakOpen,
              accentOrange: widget.accentOrange,
              eyeRingColor: widget.eyeRingColor,
              cameraPitch: dynamicPitch,
              drawGroundShadow: false,
            ),
          ),
        ),
      );

      if (_speechText != null) {
        final bubbleW = math.min(220.0, math.max(90.0, viewSize.width - 16.0));
        speechWidget = Positioned(
          left: (duckProj.pos.dx - bubbleW * 0.5)
              .clamp(8.0, math.max(8.0, viewSize.width - bubbleW - 8.0)),
          top: (top - 38).clamp(56.0, math.max(56.0, viewSize.height - 80)),
          width: bubbleW,
          child: IgnorePointer(
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44000000),
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Text(
                  _speechText!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1F242E),
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildCameraBackdrop(viewSize),

          // World floor grid + grounded 3D contact shadow + tap ripples + dust
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTapDown: (details) => _onTapFloor(details, viewSize),
              onPanUpdate: (details) {
                setState(() {
                  _manualYawOffset += details.delta.dx * 0.005;
                });
              },
              child: CustomPaint(
                painter: _VrFloorOverlayPainter(
                  time: _time,
                  showGrid: _showGrid,
                  duckX: _duckX,
                  duckY: _duckY,
                  duckZ: _duckZ,
                  duckScale: _duckScale,
                  targetX: _targetX,
                  targetZ: _targetZ,
                  tapRippleAt: _tapRippleAt,
                  dustPuffs: _dustPuffs,
                  accentColor: widget.accentOrange,
                  footInFrontOfCamera: footProj != null,
                  project: (wx, wy, wz) => _project3D(
                    wx,
                    wy,
                    wz,
                    viewSize,
                    eyeOffsetX: eyeOffsetX,
                  ),
                ),
              ),
            ),
          ),

          if (duckWidget != null) duckWidget,
          if (speechWidget != null) speechWidget,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final fullSize = Size(constraints.maxWidth, constraints.maxHeight);
        final eyeSize = Size(fullSize.width / 2, fullSize.height);

        return Stack(
          fit: StackFit.expand,
          children: [
            if (!_stereoVrMode)
              _buildEyeViewport(fullSize)
            else
              Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black, width: 2),
                      ),
                      child: _buildEyeViewport(eyeSize, eyeOffsetX: -0.032),
                    ),
                  ),
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black, width: 2),
                      ),
                      child: _buildEyeViewport(eyeSize, eyeOffsetX: 0.032),
                    ),
                  ),
                ],
              ),

            // Top Glassmorphic Controls
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: SafeArea(
                bottom: false,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _HudChip(
                        icon: _stereoVrMode ? Icons.vrpano : Icons.view_in_ar,
                        label: _stereoVrMode ? 'Kính VR (2 mắt)' : 'AR Thế giới thật',
                        active: _stereoVrMode,
                        onTap: () => setState(() => _stereoVrMode = !_stereoVrMode),
                      ),
                      const SizedBox(width: 8),
                      _HudChip(
                        icon: Icons.grid_4x4,
                        label: 'Lưới sàn',
                        active: _showGrid,
                        onTap: () => setState(() => _showGrid = !_showGrid),
                      ),
                      const SizedBox(width: 8),
                      _HudChip(
                        icon: Icons.directions_walk,
                        label: 'Tự đi dạo',
                        active: _autoRoam,
                        onTap: () => setState(() => _autoRoam = !_autoRoam),
                      ),
                      const SizedBox(width: 8),
                      _HudChip(
                        icon: Icons.center_focus_strong,
                        label: 'Định tâm',
                        active: false,
                        onTap: _recenterDuck,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Bottom Action Bar + Size Slider
            if (!_stereoVrMode)
              Positioned(
                bottom: 10,
                left: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xB80F172A),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.straighten, color: Colors.white70, size: 16),
                          const SizedBox(width: 6),
                          const Text(
                            'Cỡ vịt',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                          Expanded(
                            child: Slider(
                              value: _duckScale,
                              min: 0.45,
                              max: 1.75,
                              activeColor: widget.accentOrange,
                              onChanged: (v) => setState(() => _duckScale = v),
                            ),
                          ),
                          Text(
                            '${(_duckScale * 100).round()}%',
                            style: const TextStyle(color: Colors.white70, fontSize: 11),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.center,
                        children: [
                          _ActionPill(
                            icon: Icons.arrow_upward,
                            label: 'Nhảy',
                            onTap: _triggerJump,
                          ),
                          _ActionPill(
                            icon: Icons.rotate_left,
                            label: 'Nhào lộn',
                            onTap: _triggerBackflip,
                          ),
                          _ActionPill(
                            icon: Icons.chat_bubble_outline,
                            label: 'Quack!',
                            onTap: () => _showSpeech('Quack quack! (${widget.themeName}) 🦆'),
                          ),
                          _ActionPill(
                            icon: Icons.my_location,
                            label: 'Gọi lại',
                            onTap: _recenterDuck,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _HudChip extends StatelessWidget {
  const _HudChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? const Color(0xEEEF6C00) : const Color(0xBB0F172A),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: Colors.white),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VrFloorOverlayPainter extends CustomPainter {
  _VrFloorOverlayPainter({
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
  final List<_DustPuff> dustPuffs;
  final Color accentColor;
  final bool footInFrontOfCamera;
  final _ProjectedPoint? Function(double wx, double wy, double wz) project;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Subtle 3D perspective floor grid anchored to gyro/accel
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

    // 2. AR Tap Target Ring & Path on real floor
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

    // 3. True floor-projected 3D contact shadow under MicroDuck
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

    // 4. Landing dust puffs on floor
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
  bool shouldRepaint(covariant _VrFloorOverlayPainter oldDelegate) => true;
}
