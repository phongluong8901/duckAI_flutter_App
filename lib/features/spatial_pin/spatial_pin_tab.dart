import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:mate_app/core/engine/micro_duck_3d_engine.dart';
import 'package:mate_app/features/spatial_pin/spatial_pin_painter.dart';
import 'package:mate_app/widgets/native_surface_view.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Tab 3: Vision-Pro-style AR surface scanner & spatial pinning.
/// Uses real ARCore 6DoF plane detection & anchors on supported Android devices,
/// with automatic fallback to camera + 3DoF sensor projection.
class SpatialPinTab extends StatefulWidget {
  const SpatialPinTab({
    super.key,
    required this.accentOrange,
    required this.eyeRingColor,
    required this.themeName,
  });

  final Color accentOrange;
  final Color eyeRingColor;
  final String themeName;

  @override
  State<SpatialPinTab> createState() => _SpatialPinTabState();
}

class _SpatialPinTabState extends State<SpatialPinTab>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _arSystemChannel = MethodChannel('com.example.mate_app/ar_system');
  static const _arChannel = MethodChannel('com.example.mate_app/ar_ground_pin');

  late final Ticker _ticker;
  final _rng = math.Random();

  // ARCore 6DoF state
  bool _arCoreMode = false;
  bool _arCoreSupported = false;
  bool _checkingArCore = true;
  bool _syncingModeSwitch = false;
  bool _showScanMesh = true;

  bool _arTracking = false;
  String _arTrackingQuality = 'INITIALIZING';
  int _arPlaneCount = 0;
  int _arPointCount = 0;
  List<double>? _vpMatrix;
  double _projY = 1.73;
  double _arCamX = 0.0;
  double _arCamY = 1.1;
  double _arCamZ = 0.0;
  SpatialAnchor? _arReticleWorld;
  bool _arReticleOnPlane = false;
  double _floorY = 0.0;
  bool _duckPlacedOnArFloor = false;

  // Fallback Camera + 3DoF Sensors
  CameraController? _cameraController;
  bool _cameraReady = false;
  bool _cameraInitializing = false;
  String? _cameraError;

  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;
  final Stopwatch _gyroWatch = Stopwatch()..start();
  int _lastGyroUs = 0;
  double _camYaw = 0.0;
  double _camPitch = 0.42;
  double _camRoll = 0.0;
  double _manualYawOffset = 0.0;
  bool _isFloorMode = true; // true = Nền sàn (1.15m), false = Mặt bàn (0.52m)
  double _lastShakeAt = -10.0;

  // Spatial pins & zone
  final List<SpatialAnchor> _pins = [];
  int _activePinIndex = 0;
  bool _zoneRoamMode = false; // false = Tuần tra ghim, true = Thả tự do trong vùng
  Size _lastViewSize = const Size(400, 760);

  // MicroDuck 3D world state (duckY is height above _floorY)
  double _duckX = 0.0;
  double _duckY = 0.55;
  double _duckZ = 1.65;
  double _duckVelX = 0.0;
  double _duckVelY = 0.0;
  double _duckVelZ = 0.0;
  double _duckWorldYaw = 0.0;
  double _duckTargetYaw = 0.0;
  double _duckScale = 1.0;

  double? _targetX;
  double? _targetY;
  double? _targetZ;
  double _pauseUntil = 0.0;

  // Animation
  double _time = 0.0;
  double _lastTickTime = 0.0;
  double _squashY = 1.0;
  double _backflipProgress = 1.0;
  double _flipAngle = 0.0;
  double _happyUntil = 0.0;
  double _sleepUntil = 0.0;
  double _beakTalkTimer = 0.0;

  double _blinkTimer = 0.0;
  double _nextBlinkDelay = 2.6;
  double _activeBlinkProgress = -1.0;
  bool _queuedSecondBlink = false;
  double _blinkAmount = 0.0;

  String? _speechText;
  Timer? _speechTimer;
  double _lastTapDuckAt = -10.0;
  final List<SpatialDustPuff> _dustPuffs = [];

  double get _camHeight => _isFloorMode ? 1.15 : 0.52;
  double get _effectiveCamYaw => _camYaw + _manualYawOffset;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _arChannel.setMethodCallHandler(_handleArNativeCall);
    _ticker = createTicker(_onTick)..start();
    _initSpatialMode();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _arChannel.setMethodCallHandler(null);
    _ticker.dispose();
    _speechTimer?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    _cameraController?.dispose();
    super.dispose();
  }

  Future<void> _initSpatialMode() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        var support =
            await _arSystemChannel.invokeMethod<String>('checkArCoreSupport');
        if (support == 'transient') {
          await Future.delayed(const Duration(milliseconds: 250));
          if (!mounted) return;
          support =
              await _arSystemChannel.invokeMethod<String>('checkArCoreSupport');
        }
        if (support == 'supported') {
          _arCoreSupported = true;
          final granted = await _arSystemChannel
              .invokeMethod<bool>('requestCameraPermission');
          if (!mounted) return;
          if (granted == true) {
            setState(() {
              _arCoreMode = true;
              _checkingArCore = false;
              _floorY = 0.0;
              _duckX = 0.0;
              _duckY = 0.35;
              _duckZ = -1.35;
              _duckPlacedOnArFloor = false;
            });
            _showSpeech(
              'Di chuyển camera quét mặt sàn/bàn rồi chạm để ghim #1! 📍',
            );
            return;
          }
        }
      } catch (_) {
        // Fall through to sensor + camera fallback
      }
    }

    if (!mounted) return;
    _startFallbackMode();
  }

  void _startFallbackMode() {
    if (!mounted) return;
    setState(() {
      _arCoreMode = false;
      _checkingArCore = false;
      _floorY = 0.0;
      _targetY = null;
      _duckX = 0.0;
      _duckY = 0.55;
      _duckZ = 1.65;
      _duckVelX = 0.0;
      _duckVelY = 0.0;
      _duckVelZ = 0.0;
      _pins.clear();
      _targetX = null;
      _targetZ = null;
      _zoneRoamMode = false;
    });
    _initCamera();
    _initSensors();
    _showSpeech('Chĩa camera xuống sàn rồi chạm để ghim điểm #1! 📍');
  }

  Future<void> _toggleArCoreFallbackMode() async {
    if (!_arCoreSupported || _syncingModeSwitch) return;
    setState(() => _syncingModeSwitch = true);

    if (_arCoreMode) {
      setState(() {
        _arCoreMode = false;
        _vpMatrix = null;
        _arReticleWorld = null;
        _arReticleOnPlane = false;
        _pins.clear();
        _targetX = null;
        _targetY = null;
        _targetZ = null;
        _zoneRoamMode = false;
      });
      // Give ARSceneView time to release the camera before CameraController opens it
      await Future.delayed(const Duration(milliseconds: 260));
      if (!mounted) return;
      _startFallbackMode();
      setState(() => _syncingModeSwitch = false);
    } else {
      await _accelSub?.cancel();
      await _gyroSub?.cancel();
      _accelSub = null;
      _gyroSub = null;
      final ctrl = _cameraController;
      _cameraController = null;
      _cameraReady = false;
      await ctrl?.dispose();
      await Future.delayed(const Duration(milliseconds: 260));
      if (!mounted) return;
      setState(() {
        _arCoreMode = true;
        _syncingModeSwitch = false;
        _floorY = 0.0;
        _duckX = 0.0;
        _duckY = 0.35;
        _duckZ = -1.35;
        _duckPlacedOnArFloor = false;
        _pins.clear();
        _targetX = null;
        _targetY = null;
        _targetZ = null;
        _zoneRoamMode = false;
      });
      _showSpeech('Đã bật ARCore 6DoF! Quét nền rồi chạm để ghim 📍');
    }
  }

  Future<dynamic> _handleArNativeCall(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'onArError':
        if (_arCoreMode) {
          _startFallbackMode();
        }
        break;
      case 'onArFrame':
        final args = call.arguments as Map?;
        if (args == null) break;
        _arTracking = (args['tracking'] as bool?) ?? false;
        _arTrackingQuality =
            (args['trackingQuality'] as String?) ?? 'INITIALIZING';
        _arPlaneCount = (args['planes'] as num?)?.toInt() ?? 0;
        _arPointCount = (args['points'] as num?)?.toInt() ?? 0;

        final vpRaw = args['vp'] as List?;
        if (vpRaw != null && vpRaw.length == 16) {
          _vpMatrix =
              vpRaw.map((e) => (e as num).toDouble()).toList(growable: false);
        }
        _projY = (args['projY'] as num?)?.toDouble() ?? _projY;
        _arCamX = (args['camX'] as num?)?.toDouble() ?? _arCamX;
        _arCamY = (args['camY'] as num?)?.toDouble() ?? _arCamY;
        _arCamZ = (args['camZ'] as num?)?.toDouble() ?? _arCamZ;

        final reticleValid = (args['reticleValid'] as bool?) ?? false;
        _arReticleOnPlane = (args['reticleOnPlane'] as bool?) ?? false;
        if (reticleValid) {
          final rx = (args['reticleX'] as num?)?.toDouble() ?? 0.0;
          final ry = (args['reticleY'] as num?)?.toDouble() ?? _floorY;
          final rz = (args['reticleZ'] as num?)?.toDouble() ?? -1.35;
          _arReticleWorld = SpatialAnchor(rx, rz, y: ry);

          if (_arReticleOnPlane && !_duckPlacedOnArFloor) {
            _duckX = rx;
            _floorY = ry;
            _duckY = 0.35;
            _duckZ = rz;
            _duckVelX = 0.0;
            _duckVelY = 0.0;
            _duckVelZ = 0.0;
            _duckPlacedOnArFloor = true;
            _showSpeech('Đã quét thấy mặt phẳng thật! Chạm để ghim #1 📍');
          }
        }

        final nativePins = args['pins'] as List?;
        if (nativePins != null) {
          _syncPinsFromNative(nativePins);
        }
        break;
    }
    return null;
  }

  void _syncPinsFromNative(List nativePins) {
    final mapped = <SpatialAnchor>[];
    for (final item in nativePins) {
      if (item is Map) {
        mapped.add(
          SpatialAnchor(
            (item['x'] as num).toDouble(),
            (item['z'] as num).toDouble(),
            y: (item['y'] as num?)?.toDouble() ?? _floorY,
            id: item['id'] as String?,
          ),
        );
      }
    }

    if (mapped.length == _pins.length) {
      for (int i = 0; i < mapped.length; i++) {
        _pins[i] = mapped[i];
      }
      if (!_zoneRoamMode && _pins.isNotEmpty) {
        final targetPin = _pins[_activePinIndex.clamp(0, _pins.length - 1)];
        _targetX = targetPin.x;
        _targetY = targetPin.y;
        _targetZ = targetPin.z;
      }
      return;
    }

    final prevLen = _pins.length;
    _pins
      ..clear()
      ..addAll(mapped);

    if (_pins.isEmpty) {
      _activePinIndex = 0;
      _targetX = null;
      _targetY = null;
      _targetZ = null;
      _zoneRoamMode = false;
      return;
    }

    if (_activePinIndex >= _pins.length) {
      _activePinIndex = _pins.length - 1;
    }
    if (_pins.length < 3) {
      _zoneRoamMode = false;
    }

    if (!_zoneRoamMode) {
      final active = _pins[_activePinIndex];
      _targetX = active.x;
      _targetY = active.y;
      _targetZ = active.z;
    }

    if (_pins.length > prevLen) {
      if (_pins.length == 1) {
        _activePinIndex = 0;
        _targetX = _pins[0].x;
        _targetY = _pins[0].y;
        _targetZ = _pins[0].z;
        _pauseUntil = 0;
        if (!_duckPlacedOnArFloor) {
          _duckX = _pins[0].x;
          _floorY = _pins[0].y;
          _duckY = 0.35;
          _duckZ = _pins[0].z;
          _duckPlacedOnArFloor = true;
        }
      }
      if (_pins.length == 3) {
        _showSpeech('Đã khóa vùng 3D thật! Vịt đi tự do trên mặt phẳng 🟦🦆');
      } else {
        _showSpeech('Đã ghim #${_pins.length} lên không gian AR! 📍');
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_arCoreMode || _checkingArCore) return;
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
    if (_cameraInitializing || _arCoreMode) return;
    _cameraInitializing = true;
    try {
      final cameras = await availableCameras();
      if (_arCoreMode || !mounted) return;
      if (cameras.isEmpty) {
        setState(() {
          _cameraError = 'Không tìm thấy camera trên thiết bị';
          _cameraReady = false;
        });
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
      if (!mounted || _arCoreMode) {
        await controller.dispose();
        return;
      }
      _cameraController = controller;
      setState(() {
        _cameraReady = true;
        _cameraError = null;
      });
    } catch (e) {
      if (mounted && !_arCoreMode) {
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
    if (_accelSub != null || _gyroSub != null || _arCoreMode) return;
    _accelSub = accelerometerEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(
      (event) {
        if (_arCoreMode) return;
        final mag = math.sqrt(
          event.x * event.x + event.y * event.y + event.z * event.z,
        );
        if (mag < 1.0) return;

        final rawPitch = math.atan2(event.z, event.y).clamp(-0.22, 1.32);
        final rawRoll = math
            .atan2(event.x, math.sqrt(event.y * event.y + event.z * event.z))
            .clamp(-0.6, 0.6);

        _camPitch = _camPitch * 0.86 + rawPitch * 0.14;
        _camRoll = _camRoll * 0.86 + rawRoll * 0.14;

        if ((mag - 9.81).abs() > 8.5 && (_time - _lastShakeAt) > 1.6) {
          _lastShakeAt = _time;
          if (_duckY <= 0.08) {
            _duckVelY = 1.6;
            _sleepUntil = 0;
            _squashY = 1.22;
            _showSpeech('Sàn rung quá! 😵');
          }
        }
      },
      onError: (_) {},
    );

    _gyroSub = gyroscopeEventStream(
      samplingPeriod: SensorInterval.gameInterval,
    ).listen(
      (event) {
        if (_arCoreMode) return;
        final nowUs = _gyroWatch.elapsedMicroseconds;
        final dtGyro = _lastGyroUs == 0
            ? 0.02
            : ((nowUs - _lastGyroUs) / 1e6).clamp(0.001, 0.08);
        _lastGyroUs = nowUs;

        final yawRate =
            -(event.y * math.cos(_camPitch) + event.z * math.sin(_camPitch));
        if (yawRate.abs() > 0.025) {
          _camYaw += yawRate * dtGyro;
        }
      },
      onError: (_) {},
    );
  }

  SpatialProjectedPoint? _project3D(
    double wx,
    double wy,
    double wz,
    Size viewSize,
  ) {
    if (_arCoreMode) {
      final vp = _vpMatrix;
      if (vp == null || vp.length != 16) return null;
      final cx = vp[0] * wx + vp[4] * wy + vp[8] * wz + vp[12];
      final cy = vp[1] * wx + vp[5] * wy + vp[9] * wz + vp[13];
      final cw = vp[3] * wx + vp[7] * wy + vp[11] * wz + vp[15];
      if (cw <= 0.12) return null;

      final px = (((cx / cw) + 1.0) * 0.5) * viewSize.width;
      final py = ((1.0 - (cy / cw)) * 0.5) * viewSize.height;
      final focalPixels = _projY * 0.5 * viewSize.height;
      return SpatialProjectedPoint(Offset(px, py), focalPixels / cw, cw);
    }

    final yaw = _effectiveCamYaw;
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);
    final cp = math.cos(_camPitch);
    final sp = math.sin(_camPitch);
    final cr = math.cos(_camRoll);
    final sr = math.sin(_camRoll);

    final rx = wx;
    final ry = wy - _camHeight;
    final rz = wz;

    final x1 = rx * cy - rz * sy;
    final y1 = ry;
    final z1 = rx * sy + rz * cy;

    final x2 = x1;
    final y2 = y1 * cp + z1 * sp;
    final z2 = -y1 * sp + z1 * cp;

    final x3 = x2 * cr + y2 * sr;
    final y3 = -x2 * sr + y2 * cr;
    final z3 = z2;

    if (z3 < 0.22) return null;

    final focal = math.min(viewSize.width, viewSize.height) * 1.12;
    final px = viewSize.width * 0.5 + (x3 / z3) * focal;
    final py = viewSize.height * 0.5 - (y3 / z3) * focal;
    return SpatialProjectedPoint(Offset(px, py), focal / z3, z3);
  }

  SpatialAnchor _raycastToFloor(Offset tap, Size viewSize) {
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

    final x2 = x3 * cr - y3 * sr;
    final y2 = x3 * sr + y3 * cr;
    const z2 = z3;

    final x1 = x2;
    final y1 = y2 * cp - z2 * sp;
    final z1 = y2 * sp + z2 * cp;

    final dx = x1 * cy + z1 * sy;
    final dy = y1;
    final dz = -x1 * sy + z1 * cy;

    if (dy >= -0.08) {
      final horizLen = math.max(0.001, math.sqrt(dx * dx + dz * dz));
      return SpatialAnchor((dx / horizLen) * 2.5, (dz / horizLen) * 2.5);
    }

    final t = (-_camHeight / dy).clamp(0.45, 5.2);
    return SpatialAnchor(dx * t, dz * t);
  }

  bool _isPointInPolygon(double x, double z, List<SpatialAnchor> poly) {
    bool inside = false;
    for (int i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i].x;
      final zi = poly[i].z;
      final xj = poly[j].x;
      final zj = poly[j].z;
      final denom = (zj - zi) == 0 ? 1e-9 : (zj - zi);
      final intersect = ((zi > z) != (zj > z)) &&
          (x < (xj - xi) * (z - zi) / denom + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  SpatialAnchor _pickRandomPointInZone() {
    double minX = _pins.first.x, maxX = _pins.first.x;
    double minZ = _pins.first.z, maxZ = _pins.first.z;
    double sumX = 0, sumY = 0, sumZ = 0;

    for (final p in _pins) {
      if (p.x < minX) minX = p.x;
      if (p.x > maxX) maxX = p.x;
      if (p.z < minZ) minZ = p.z;
      if (p.z > maxZ) maxZ = p.z;
      sumX += p.x;
      sumY += p.y;
      sumZ += p.z;
    }
    final avgY = sumY / _pins.length;

    for (int k = 0; k < 24; k++) {
      final rx = minX + _rng.nextDouble() * (maxX - minX);
      final rz = minZ + _rng.nextDouble() * (maxZ - minZ);
      if (_isPointInPolygon(rx, rz, _pins)) {
        return SpatialAnchor(rx, rz, y: avgY);
      }
    }
    return SpatialAnchor(sumX / _pins.length, sumZ / _pins.length, y: avgY);
  }

  void _addPinAt(SpatialAnchor anchor) {
    setState(() {
      _pins.add(anchor);
      if (_pins.length == 1) {
        _activePinIndex = 0;
        _targetX = anchor.x;
        _targetY = anchor.y;
        _targetZ = anchor.z;
        _pauseUntil = 0;
      } else if (!_zoneRoamMode) {
        _targetX = _pins[_activePinIndex].x;
        _targetY = _pins[_activePinIndex].y;
        _targetZ = _pins[_activePinIndex].z;
      }
      if (_pins.length == 3) {
        _showSpeech('Đã khóa vùng 3D! Vịt đi tự do trên sàn này nhé 🟦🦆');
      } else {
        _showSpeech('Đã ghim #${_pins.length} trên mặt phẳng! 📍');
      }
    });
  }

  Future<void> _pinAtNormalized(double normX, double normY) async {
    try {
      await _arChannel.invokeMethod('pinAtNormalized', {
        'normX': normX,
        'normY': normY,
      });
    } catch (_) {}
  }

  void _pinAtCenterReticle() {
    if (_arCoreMode) {
      _pinAtNormalized(0.5, 0.56);
      return;
    }
    final anchor = _raycastToFloor(
      Offset(_lastViewSize.width * 0.5, _lastViewSize.height * 0.56),
      _lastViewSize,
    );
    _addPinAt(anchor);
  }

  Future<void> _undoPin() async {
    if (_pins.isEmpty) return;
    if (_arCoreMode) {
      try {
        await _arChannel.invokeMethod('undoPin');
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      if (_pins.isNotEmpty) {
        _pins.removeLast();
      }
      if (_pins.isEmpty) {
        _activePinIndex = 0;
        _targetX = null;
        _targetY = null;
        _targetZ = null;
        _zoneRoamMode = false;
      } else if (_activePinIndex >= _pins.length) {
        _activePinIndex = _pins.length - 1;
      }
      if (_pins.length < 3) _zoneRoamMode = false;
    });
  }

  Future<void> _clearPins() async {
    if (_arCoreMode) {
      try {
        await _arChannel.invokeMethod('clearPins');
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _pins.clear();
      _activePinIndex = 0;
      _targetX = null;
      _targetY = null;
      _targetZ = null;
      _zoneRoamMode = false;
    });
    _showSpeech('Đã xóa hết ghim! Chạm sàn để ghim mới 📍');
  }

  void _recenterAll() {
    _sleepUntil = 0;
    if (_arCoreMode) {
      final rw = _arReticleWorld;
      if (rw != null) {
        _duckX = rw.x;
        _floorY = rw.y;
        _duckY = 0.35;
        _duckZ = rw.z;
        _duckPlacedOnArFloor = true;
      } else {
        _duckX = _arCamX;
        _duckY = 0.35;
        _duckZ = _arCamZ - 1.2;
      }
      _duckVelX = 0;
      _duckVelY = 0;
      _duckVelZ = 0;
      _showSpeech('Đã đặt lại vịt ngay trước mặt bạn! 👋');
      return;
    }

    _camYaw = 0.0;
    _manualYawOffset = 0.0;
    final spot = _raycastToFloor(
      Offset(_lastViewSize.width * 0.5, _lastViewSize.height * 0.58),
      _lastViewSize,
    );
    _duckX = spot.x;
    _duckY = 0.55;
    _duckZ = spot.z;
    _duckVelX = 0;
    _duckVelY = 0;
    _duckVelZ = 0;
    _showSpeech('Đã đặt lại vịt ngay trước mặt bạn! 👋');
  }

  void _toggleSurfaceMode() {
    setState(() {
      _isFloorMode = !_isFloorMode;
    });
    _recenterAll();
    _showSpeech(
      _isFloorMode
          ? 'Chế độ Nền sàn (1.15m) 🏠'
          : 'Chế độ Mặt bàn (0.52m) 🪑',
    );
  }

  Future<void> _toggleScanMesh() async {
    final next = !_showScanMesh;
    setState(() => _showScanMesh = next);
    try {
      await _arChannel.invokeMethod('setScanVisuals', {'visible': next});
    } catch (_) {}
  }

  void _toggleZoneRoamMode() {
    if (_pins.length < 3) {
      _showSpeech('Ghim từ 3 điểm trở lên để tạo vùng mặt phẳng nhé! 📍');
      return;
    }
    setState(() {
      _zoneRoamMode = !_zoneRoamMode;
      _pauseUntil = 0;
      if (_zoneRoamMode) {
        final p = _pickRandomPointInZone();
        _targetX = p.x;
        _targetY = p.y;
        _targetZ = p.z;
      } else {
        _targetX = _pins[_activePinIndex].x;
        _targetY = _pins[_activePinIndex].y;
        _targetZ = _pins[_activePinIndex].z;
      }
    });
    _showSpeech(
      _zoneRoamMode
          ? 'Thả vịt chạy tự do trong vùng đã quây! 🟦'
          : 'Đi tuần tra theo thứ tự ghim! 📍',
    );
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
      _dustPuffs.add(
        SpatialDustPuff(x, z, math.cos(a) * spd, math.sin(a) * spd, _time),
      );
    }
  }

  void _showSpeech(String text) {
    _speechTimer?.cancel();
    _beakTalkTimer = 0.65;
    setState(() => _speechText = text);
    _speechTimer = Timer(const Duration(milliseconds: 2300), () {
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
    _backflipProgress = 0.0;
    _duckVelY = 2.25;
    _squashY = 1.22;
    _showSpeech('Backflip trên sàn!! 🤸✨');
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
    _dustPuffs.removeWhere((p) => _time - p.bornAt > 0.55);

    if (_backflipProgress < 1.0) {
      _backflipProgress = (_backflipProgress + dt * 1.45).clamp(0.0, 1.0);
      _flipAngle = _backflipProgress * math.pi * 2.0;
      if (_backflipProgress >= 1.0) _flipAngle = 0.0;
    }

    // Smoothly align floor plane height in ARCore mode
    if (_arCoreMode && _targetY != null) {
      _floorY += (_targetY! - _floorY) * (1.0 - math.exp(-10.0 * dt));
    }

    // 3D Gravity & floor landing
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

    // Autonomous walking along pinned anchors or inside pinned zone
    if (_pins.isNotEmpty && _duckY <= 0.05 && _time >= _pauseUntil) {
      _targetX ??= _pins[_activePinIndex].x;
      _targetY ??= _pins[_activePinIndex].y;
      _targetZ ??= _pins[_activePinIndex].z;

      final dx = _targetX! - _duckX;
      final dz = _targetZ! - _duckZ;
      final dist = math.sqrt(dx * dx + dz * dz);

      if (dist > 0.07) {
        final walkSpeed = (_arCoreMode || _isFloorMode) ? 0.72 : 0.46;
        final step = math.min(dist, walkSpeed * dt);
        _duckX += (dx / dist) * step;
        _duckZ += (dz / dist) * step;
        _duckTargetYaw = math.atan2(dx, -dz);
      } else {
        _pauseUntil = _time + 1.1;
        _duckTargetYaw = _arCoreMode
            ? math.atan2(_arCamX - _duckX, -(_arCamZ - _duckZ))
            : math.atan2(-_duckX, _duckZ);

        if (_zoneRoamMode && _pins.length >= 3) {
          final roll = _rng.nextDouble();
          if (roll < 0.70) {
            final nextPt = _pickRandomPointInZone();
            _targetX = nextPt.x;
            _targetY = nextPt.y;
            _targetZ = nextPt.z;
          } else if (roll < 0.88) {
            _triggerJump();
            final nextPt = _pickRandomPointInZone();
            _targetX = nextPt.x;
            _targetY = nextPt.y;
            _targetZ = nextPt.z;
          } else {
            _triggerBackflip();
            final nextPt = _pickRandomPointInZone();
            _targetX = nextPt.x;
            _targetY = nextPt.y;
            _targetZ = nextPt.z;
          }
        } else {
          final arrivedIdx = _activePinIndex + 1;
          _duckVelY = 1.15;
          _squashY = 1.18;
          _happyUntil = _time + 0.8;
          if (_pins.length > 1) {
            _activePinIndex = (_activePinIndex + 1) % _pins.length;
            _targetX = _pins[_activePinIndex].x;
            _targetY = _pins[_activePinIndex].y;
            _targetZ = _pins[_activePinIndex].z;
            _showSpeech('Qua ghim #$arrivedIdx! Quack! 🦆');
          } else {
            _showSpeech('Đang đứng tại ghim #1 📍');
          }
        }
      }
    }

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
    if (_targetX != null &&
        _targetZ != null &&
        _pins.isNotEmpty &&
        _time >= _pauseUntil) {
      return DuckActionState.walking;
    }
    return DuckActionState.idle;
  }

  double _computeRelativeFacingAngle() {
    if (_arCoreMode) {
      final toCamX = _arCamX - _duckX;
      final toCamZ = _arCamZ - _duckZ;
      final len = math.sqrt(toCamX * toCamX + toCamZ * toCamZ);
      if (len < 1e-4) return 0.0;
      final uX = toCamX / len;
      final uZ = toCamZ / len;
      final fx = math.sin(_duckWorldYaw);
      final fz = -math.cos(_duckWorldYaw);
      return math.atan2(fx * uZ - fz * uX, fx * uX + fz * uZ);
    }

    final yaw = _effectiveCamYaw;
    final cy = math.cos(yaw);
    final sy = math.sin(yaw);

    final x1 = _duckX * cy - _duckZ * sy;
    final z1 = _duckX * sy + _duckZ * cy;

    final fx = math.sin(_duckWorldYaw);
    final fz = -math.cos(_duckWorldYaw);

    final fcx = fx * cy - fz * sy;
    final fcz = fx * sy + fz * cy;

    final alongZ = fcx * (-x1) + fcz * (-z1);
    final alongX = fcx * z1 + fcz * (-x1);
    return math.atan2(alongX, alongZ);
  }

  Widget _buildCameraBackdrop(Size viewSize) {
    if (_checkingArCore || _syncingModeSwitch) {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF0F172A), Color(0xFF1E293B), Color(0xFF334155)],
          ),
        ),
        child: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_arCoreMode) {
      return const IgnorePointer(
        child: NativeSurfaceView(viewType: 'ar_ground_pin_view'),
      );
    }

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
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.videocam_off,
                        color: Colors.white70, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        _cameraError!,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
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

  Widget _buildStatusPill() {
    final Color dotColor;
    final String label;
    if (_arCoreMode) {
      if (!_arTracking || _arTrackingQuality == 'INITIALIZING') {
        dotColor = const Color(0xFFFBBF24);
        label = 'Đang khởi tạo ARCore...';
      } else if (_arPlaneCount > 0) {
        dotColor = const Color(0xFF34D399);
        label = 'ARCore 6DoF • $_arPlaneCount mặt phẳng';
      } else {
        dotColor = const Color(0xFF38BDF8);
        label = 'Đang quét nền... ($_arPointCount điểm)';
      }
    } else {
      dotColor = const Color(0xFF94A3B8);
      label = 'Cảm biến 3DoF';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xCC0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: dotColor,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: dotColor.withValues(alpha: 0.7),
                  blurRadius: 6,
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewSize = Size(constraints.maxWidth, constraints.maxHeight);
        _lastViewSize = viewSize;

        final reticleWorld = _arCoreMode
            ? _arReticleWorld
            : _raycastToFloor(
                Offset(viewSize.width * 0.5, viewSize.height * 0.56),
                viewSize,
              );

        double? reticleDistM;
        if (_arCoreMode && reticleWorld != null) {
          final dx = reticleWorld.x - _arCamX;
          final dy = reticleWorld.y - _arCamY;
          final dz = reticleWorld.z - _arCamZ;
          reticleDistM = math.sqrt(dx * dx + dy * dy + dz * dz);
        }

        final duckProj =
            _project3D(_duckX, _floorY + _duckY, _duckZ, viewSize);
        final beakOpen = _beakTalkTimer > 0
            ? (0.35 + 0.65 * math.sin(_time * 26).abs())
            : 0.0;

        final double dynamicPitch;
        final double duckHFactor;
        if (_arCoreMode) {
          final dx = _arCamX - _duckX;
          final dz = _arCamZ - _duckZ;
          final horizDist = math.max(0.25, math.sqrt(dx * dx + dz * dz));
          dynamicPitch = math
              .atan2(_arCamY - (_floorY + _duckY), horizDist)
              .clamp(-0.18, 0.72);
          duckHFactor = 0.34;
        } else {
          final horizDist =
              math.max(0.25, math.sqrt(_duckX * _duckX + _duckZ * _duckZ));
          dynamicPitch =
              math.atan2(_camHeight - _duckY, horizDist).clamp(-0.18, 0.72);
          duckHFactor = (_isFloorMode ? 0.42 : 0.24) * 1.32;
        }

        Widget? duckWidget;
        Widget? speechWidget;
        if (duckProj != null) {
          final rawDuckH = duckHFactor * _duckScale * duckProj.scale;
          final duckH =
              rawDuckH.clamp(_arCoreMode ? 38.0 : 42.0, viewSize.height * 0.82);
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
            final bubbleW =
                math.min(230.0, math.max(100.0, viewSize.width - 16.0));
            speechWidget = Positioned(
              left: (duckProj.pos.dx - bubbleW * 0.5)
                  .clamp(8.0, math.max(8.0, viewSize.width - bubbleW - 8.0)),
              top: (top - 40)
                  .clamp(58.0, math.max(58.0, viewSize.height - 90)),
              width: bubbleW,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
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

        return Stack(
          fit: StackFit.expand,
          children: [
            _buildCameraBackdrop(viewSize),

            // AR spatial surface scanner, pins, highlighted polygon, shadow & dust
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapDown: (details) {
                  if (_arCoreMode) {
                    final nx = (details.localPosition.dx / viewSize.width)
                        .clamp(0.05, 0.95);
                    final ny = (details.localPosition.dy / viewSize.height)
                        .clamp(0.05, 0.95);
                    _pinAtNormalized(nx, ny);
                  } else {
                    final hit =
                        _raycastToFloor(details.localPosition, viewSize);
                    _addPinAt(hit);
                  }
                },
                onPanUpdate: _arCoreMode
                    ? null
                    : (details) {
                        setState(() {
                          _manualYawOffset += details.delta.dx * 0.005;
                        });
                      },
                child: CustomPaint(
                  painter: SpatialPinPainter(
                    time: _time,
                    pins: _pins,
                    activePinIndex: _activePinIndex,
                    reticleWorld: reticleWorld,
                    duckX: _duckX,
                    duckY: _duckY,
                    duckZ: _duckZ,
                    duckScale: _duckScale *
                        (_arCoreMode ? 0.85 : (_isFloorMode ? 1.0 : 0.65)),
                    targetX: _targetX,
                    targetZ: _targetZ,
                    dustPuffs: _dustPuffs,
                    accentColor: widget.accentOrange,
                    eyeRingColor: widget.eyeRingColor,
                    project: (wx, wy, wz) =>
                        _project3D(wx, wy, wz, viewSize),
                    floorY: _floorY,
                    targetY: _targetY,
                    reticleOnPlane: _arCoreMode ? _arReticleOnPlane : true,
                    reticleDistanceMeters: reticleDistM,
                    isArCoreMode: _arCoreMode,
                  ),
                ),
              ),
            ),

            ?duckWidget,
            ?speechWidget,

            // Top Status & Glassmorphic Controls
            Positioned(
              top: 10,
              left: 10,
              right: 10,
              child: SafeArea(
                bottom: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildStatusPill(),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (_arCoreMode) ...[
                            _SpatialChip(
                              icon: _showScanMesh
                                  ? Icons.grid_on
                                  : Icons.grid_off,
                              label: 'Lưới quét',
                              active: _showScanMesh,
                              accent: const Color(0xFF0284C7),
                              onTap: _toggleScanMesh,
                            ),
                            const SizedBox(width: 8),
                          ] else ...[
                            _SpatialChip(
                              icon: _isFloorMode
                                  ? Icons.layers
                                  : Icons.table_restaurant,
                              label: _isFloorMode
                                  ? 'Nền sàn (1.15m)'
                                  : 'Mặt bàn (0.52m)',
                              active: false,
                              accent: widget.accentOrange,
                              onTap: _toggleSurfaceMode,
                            ),
                            const SizedBox(width: 8),
                          ],
                          _SpatialChip(
                            icon: _zoneRoamMode
                                ? Icons.hexagon_outlined
                                : Icons.route,
                            label: _zoneRoamMode
                                ? 'Vùng quây tự do'
                                : 'Tuần tra ghim',
                            active: _zoneRoamMode,
                            accent: widget.accentOrange,
                            onTap: _toggleZoneRoamMode,
                          ),
                          const SizedBox(width: 8),
                          _SpatialChip(
                            icon: Icons.center_focus_strong,
                            label: 'Định tâm',
                            active: false,
                            accent: widget.accentOrange,
                            onTap: _recenterAll,
                          ),
                          if (_arCoreSupported) ...[
                            const SizedBox(width: 8),
                            _SpatialChip(
                              icon: _arCoreMode
                                  ? Icons.view_in_ar
                                  : Icons.screen_rotation,
                              label: _arCoreMode ? 'ARCore' : '3DoF',
                              active: _arCoreMode,
                              accent: const Color(0xFF0EA5E9),
                              onTap: _toggleArCoreFallbackMode,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Bottom Pinning & Duck Controls
            Positioned(
              bottom: 10,
              left: 12,
              right: 12,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xC80F172A),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.straighten,
                            color: Colors.white70, size: 16),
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
                          '${_pins.length} ghim',
                          style: const TextStyle(
                            color: Color(0xFF38BDF8),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        _SpatialActionPill(
                          icon: Icons.add_location_alt,
                          label: 'Ghim tại tâm',
                          accent: widget.accentOrange,
                          onTap: _pinAtCenterReticle,
                        ),
                        _SpatialActionPill(
                          icon: Icons.undo,
                          label: 'Hoàn tác',
                          onTap: _undoPin,
                        ),
                        _SpatialActionPill(
                          icon: Icons.delete_outline,
                          label: 'Xóa ghim',
                          onTap: _clearPins,
                        ),
                        _SpatialActionPill(
                          icon: Icons.rotate_left,
                          label: 'Nhào lộn',
                          onTap: _triggerBackflip,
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

class _SpatialChip extends StatelessWidget {
  const _SpatialChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? accent : const Color(0xC40F172A),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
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

class _SpatialActionPill extends StatelessWidget {
  const _SpatialActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.accent,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: accent ?? Colors.white.withValues(alpha: 0.14),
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
