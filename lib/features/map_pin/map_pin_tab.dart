import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:mate_app/core/engine/micro_duck_3d_engine.dart';

class _CityPreset {
  const _CityPreset(this.name, this.center);
  final String name;
  final LatLng center;
}

const _cityPresets = [
  _CityPreset('Hà Nội', LatLng(21.0285, 105.8542)),
  _CityPreset('TP.HCM', LatLng(10.7769, 106.7009)),
  _CityPreset('Đà Nẵng', LatLng(16.0544, 108.2022)),
];

/// Tab 3: Pin real-world map locations and watch MicroDuck 3D walk, run, hop,
/// and patrol along the real geographic plane.
class MapPinTab extends StatefulWidget {
  const MapPinTab({
    super.key,
    required this.accentOrange,
    required this.eyeRingColor,
  });

  final Color accentOrange;
  final Color eyeRingColor;

  @override
  State<MapPinTab> createState() => _MapPinTabState();
}

class _MapPinTabState extends State<MapPinTab>
    with SingleTickerProviderStateMixin {
  final MapController _mapController = MapController();
  final Distance _geoDistance = const Distance();
  late final Ticker _ticker;

  LatLng _duckPos = _cityPresets.first.center;
  final List<LatLng> _pins = [];
  int _activePinIndex = 0;

  bool _isPatrolling = true;
  bool _loopRoute = true;
  bool _followDuck = true;
  int _speedPreset = 1; // 0 = slow (12 m/s), 1 = normal (32 m/s), 2 = turbo (85 m/s)

  static const _speedLabels = ['Đi bộ', 'Chạy nhanh', 'Siêu tốc'];
  static const _speedValuesMps = [14.0, 36.0, 95.0];

  double _time = 0.0;
  double _lastTickTime = 0.0;
  double _facingAngle = 0.35;
  double _targetFacingAngle = 0.35;
  double _flipAngle = 0.0;
  double _backflipProgress = 1.0;
  double _happyUntil = 0.0;
  double _pauseUntil = 0.0;
  double _beakTalkTimer = 0.0;
  double _lastCameraFollowAt = 0.0;

  String? _speechText;
  Timer? _speechTimer;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    _showSpeech('Chạm lên bản đồ để ghim điểm cho mình đi tuần! 📍');
  }

  @override
  void dispose() {
    _ticker.dispose();
    _speechTimer?.cancel();
    super.dispose();
  }

  void _showSpeech(String text) {
    _speechTimer?.cancel();
    _beakTalkTimer = 0.65;
    setState(() => _speechText = text);
    _speechTimer = Timer(const Duration(milliseconds: 2300), () {
      if (mounted) setState(() => _speechText = null);
    });
  }

  void _onTapMap(TapPosition tapPosition, LatLng point) {
    setState(() {
      _pins.add(point);
      if (_pins.length == 1) {
        _activePinIndex = 0;
        _isPatrolling = true;
      }
    });
    _showSpeech('Đã ghim điểm #${_pins.length}! Đang chạy tới 📍');
  }

  void _triggerBackflip() {
    _backflipProgress = 0.0;
    _showSpeech('Backflip trên bản đồ!! 🤸🗺️');
  }

  void _undoPin() {
    if (_pins.isEmpty) return;
    setState(() {
      _pins.removeLast();
      if (_activePinIndex >= _pins.length) {
        _activePinIndex = _pins.isEmpty ? 0 : _pins.length - 1;
      }
    });
  }

  void _clearPins() {
    setState(() {
      _pins.clear();
      _activePinIndex = 0;
    });
    _showSpeech('Đã xóa hết ghim! Chạm bản đồ để ghim mới 🗺️');
  }

  void _jumpToCity(_CityPreset preset) {
    setState(() {
      _duckPos = preset.center;
      _pins.clear();
      _activePinIndex = 0;
    });
    _mapController.move(preset.center, 16.5);
    _showSpeech('Bay tới ${preset.name}! ✈️🦆');
  }

  double _totalRouteMeters() {
    if (_pins.isEmpty) return 0;
    double total = _geoDistance.as(LengthUnit.Meter, _duckPos, _pins[_activePinIndex]);
    for (int i = _activePinIndex; i < _pins.length - 1; i++) {
      total += _geoDistance.as(LengthUnit.Meter, _pins[i], _pins[i + 1]);
    }
    return total;
  }

  void _onTick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1e6;
    final dt = (now - _lastTickTime).clamp(0.0, 0.05);
    _lastTickTime = now;
    _time = now;

    if (_beakTalkTimer > 0) {
      _beakTalkTimer = math.max(0.0, _beakTalkTimer - dt);
    }

    if (_backflipProgress < 1.0) {
      _backflipProgress = (_backflipProgress + dt * 1.45).clamp(0.0, 1.0);
      _flipAngle = _backflipProgress * math.pi * 2.0;
      if (_backflipProgress >= 1.0) _flipAngle = 0.0;
    }

    // Move MicroDuck along real geographic coordinates toward active Pin
    if (_isPatrolling && _pins.isNotEmpty && _time >= _pauseUntil) {
      final target = _pins[_activePinIndex];
      final distMeters = _geoDistance.as(LengthUnit.Meter, _duckPos, target);
      final speedMps = _speedValuesMps[_speedPreset];

      if (distMeters > 2.5) {
        final stepRatio = math.min(1.0, (speedMps * dt) / distMeters);
        final dLat = target.latitude - _duckPos.latitude;
        final dLng = target.longitude - _duckPos.longitude;

        _duckPos = LatLng(
          _duckPos.latitude + dLat * stepRatio,
          _duckPos.longitude + dLng * stepRatio,
        );

        // Screen heading: +X east (dLng * cos(lat)), +Y north (dLat)
        final east = dLng * math.cos(_duckPos.latitude * math.pi / 180.0);
        final north = dLat;
        _targetFacingAngle = math.atan2(east, -north);

        if (_followDuck && (_time - _lastCameraFollowAt) > 0.12) {
          _lastCameraFollowAt = _time;
          try {
            _mapController.move(_duckPos, _mapController.camera.zoom);
          } catch (_) {}
        }
      } else {
        // Reached pin!
        _duckPos = target;
        final arrivedNum = _activePinIndex + 1;
        _happyUntil = _time + 1.0;
        _pauseUntil = _time + 1.1;
        _showSpeech('Đã tới Pin #$arrivedNum! Quack! 🦆');

        if (_activePinIndex + 1 < _pins.length) {
          _activePinIndex++;
        } else if (_loopRoute && _pins.length > 1) {
          _activePinIndex = 0;
        } else {
          _isPatrolling = false;
        }
      }
    }

    // Smooth shortest-angle 3D yaw interpolation
    var diff = _targetFacingAngle - _facingAngle;
    while (diff > math.pi) {
      diff -= math.pi * 2;
    }
    while (diff < -math.pi) {
      diff += math.pi * 2;
    }
    _facingAngle += diff * (1.0 - math.exp(-10.0 * dt));

    if (mounted) setState(() {});
  }

  DuckActionState get _currentActionState {
    if (_backflipProgress < 1.0) return DuckActionState.backflip;
    if (_time < _happyUntil) return DuckActionState.happy;
    if (_isPatrolling && _pins.isNotEmpty && _time >= _pauseUntil) {
      return DuckActionState.walking;
    }
    return DuckActionState.idle;
  }

  @override
  Widget build(BuildContext context) {
    final beakOpen = _beakTalkTimer > 0
        ? (0.35 + 0.65 * math.sin(_time * 26).abs())
        : 0.0;
    final routeMeters = _totalRouteMeters();
    final routeLabel = routeMeters >= 1000
        ? '${(routeMeters / 1000).toStringAsFixed(2)} km'
        : '${routeMeters.round()} m';

    final polylinePoints = <LatLng>[
      if (_pins.isNotEmpty) _duckPos,
      ..._pins.skip(_activePinIndex),
      if (_loopRoute && _pins.length > 1) ..._pins.take(_activePinIndex + 1),
    ];

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: _duckPos,
            initialZoom: 16.5,
            onTap: _onTapMap,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.mate_app',
            ),
            if (polylinePoints.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: polylinePoints,
                    strokeWidth: 4.5,
                    color: widget.accentOrange.withValues(alpha: 0.85),
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                // Numbered Pin Markers
                for (int i = 0; i < _pins.length; i++)
                  Marker(
                    point: _pins[i],
                    width: 44,
                    height: 44,
                    alignment: Alignment.bottomCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: i == _activePinIndex
                                ? widget.accentOrange
                                : const Color(0xFF1E293B),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white, width: 1.8),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x55000000),
                                blurRadius: 5,
                                offset: Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Text(
                            '#${i + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.location_on,
                          size: 20,
                          color: i == _activePinIndex
                              ? widget.accentOrange
                              : const Color(0xFF1E293B),
                        ),
                      ],
                    ),
                  ),

                // Live 3D MicroDuck Marker on the real map plane
                Marker(
                  point: _duckPos,
                  width: 112,
                  height: 132,
                  alignment: Alignment.bottomCenter,
                  child: GestureDetector(
                    onTap: _triggerBackflip,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      clipBehavior: Clip.none,
                      children: [
                        if (_speechText != null)
                          Positioned(
                            top: -26,
                            child: Container(
                              constraints: const BoxConstraints(maxWidth: 180),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.95),
                                borderRadius: BorderRadius.circular(10),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x44000000),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                              child: Text(
                                _speechText!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF1F242E),
                                ),
                              ),
                            ),
                          ),
                        SizedBox(
                          width: 96,
                          height: 112,
                          child: CustomPaint(
                            painter: MicroDuck3DPainter(
                              time: _time,
                              actionState: _currentActionState,
                              facingAngle: _facingAngle,
                              tiltAngle: 0,
                              flipAngle: _flipAngle,
                              squashY: 1.0,
                              velY: 0,
                              blinkAmount: 0,
                              beakOpen: beakOpen,
                              accentOrange: widget.accentOrange,
                              eyeRingColor: widget.eyeRingColor,
                              cameraPitch: 0.34,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),

        // Top HUD: Pin count, distance & modes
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
                  _MapChip(
                    icon: Icons.pin_drop,
                    label: '${_pins.length} ghim • $routeLabel',
                    active: true,
                    color: widget.accentOrange,
                    onTap: () {},
                  ),
                  const SizedBox(width: 8),
                  _MapChip(
                    icon: Icons.my_location,
                    label: 'Bám vịt',
                    active: _followDuck,
                    color: widget.accentOrange,
                    onTap: () => setState(() => _followDuck = !_followDuck),
                  ),
                  const SizedBox(width: 8),
                  _MapChip(
                    icon: Icons.loop,
                    label: 'Vòng lặp',
                    active: _loopRoute,
                    color: widget.accentOrange,
                    onTap: () => setState(() => _loopRoute = !_loopRoute),
                  ),
                  const SizedBox(width: 8),
                  _MapChip(
                    icon: Icons.speed,
                    label: _speedLabels[_speedPreset],
                    active: false,
                    color: widget.accentOrange,
                    onTap: () => setState(
                      () => _speedPreset = (_speedPreset + 1) % _speedLabels.length,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Bottom Controls: Play/Pause, Undo, Clear, City Presets
        Positioned(
          bottom: 10,
          left: 12,
          right: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xD60F172A),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    _MapActionBtn(
                      icon: _isPatrolling ? Icons.pause : Icons.play_arrow,
                      label: _isPatrolling ? 'Tạm dừng' : 'Bắt đầu đi',
                      accent: widget.accentOrange,
                      onTap: () {
                        if (_pins.isEmpty) {
                          _showSpeech('Chạm lên bản đồ để ghim ít nhất 1 điểm! 📍');
                          return;
                        }
                        setState(() => _isPatrolling = !_isPatrolling);
                      },
                    ),
                    _MapActionBtn(
                      icon: Icons.undo,
                      label: 'Hoàn tác',
                      onTap: _undoPin,
                    ),
                    _MapActionBtn(
                      icon: Icons.delete_outline,
                      label: 'Xóa ghim',
                      onTap: _clearPins,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final city in _cityPresets)
                      GestureDetector(
                        onTap: () => _jumpToCity(city),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            city.name,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MapChip extends StatelessWidget {
  const _MapChip({
    required this.icon,
    required this.label,
    required this.active,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? color : const Color(0xCC0F172A),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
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

class _MapActionBtn extends StatelessWidget {
  const _MapActionBtn({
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
      color: accent ?? Colors.white.withValues(alpha: 0.16),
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
