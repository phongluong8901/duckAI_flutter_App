import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:mate_app/core/constants/duck_themes.dart';
import 'package:mate_app/core/engine/micro_duck_3d_engine.dart';

enum _BehaviorKind { walkLeft, walkRight, stand, hop, backflip, sleep, jumpToLedge }

class _UiLedge {
  const _UiLedge({
    required this.left,
    required this.right,
    required this.y,
    required this.kind,
  });

  final double left;
  final double right;
  final double y;
  final String kind;
}

class OverlayMicroDuckWidget extends StatefulWidget {
  const OverlayMicroDuckWidget({super.key});

  @override
  State<OverlayMicroDuckWidget> createState() => _OverlayMicroDuckWidgetState();
}

class _OverlayMicroDuckWidgetState extends State<OverlayMicroDuckWidget>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _rng = math.Random();
  final Battery _battery = Battery();

  // Screen bounds in dp (center-origin coordinate space for Gravity.CENTER)
  double _screenW = 412;
  double _screenH = 860;
  double _actualOverlayW = 105;
  double _actualOverlayH = 126;
  double _sizeScale = 0.78;

  double get _duckWidgetW => 84.0 * _sizeScale;
  double get _duckWidgetH => 102.0 * _sizeScale;
  double get _feetOffsetY => (_actualOverlayH * 0.5) - (_duckWidgetH * 0.085);

  // Physics state (dp & dp/s)
  double _posX = 0;
  double _posY = -120;
  double _velX = 0;
  double _velY = 0;

  static const double _gravity = 1650.0;
  static const double _bounceDamping = 0.55;
  static const double _wallBounce = 0.72;
  static const double _groundFriction = 0.88;

  // Battery & charging reaction state
  int _batteryLevel = 100;
  bool _isCharging = false;
  bool _announcedLowBattery = false;
  bool _announcedFullBattery = false;
  StreamSubscription<BatteryState>? _batterySub;
  Timer? _batteryPollTimer;

  // External app UI & keyboard ledges (from DuckAccessibilityService)
  String _ledgesPath = '/data/user/0/com.example.mate_app/cache/duck_ui_ledges.json';
  DateTime? _lastLedgeFileMod;
  List<_UiLedge> _ledges = const [];
  _UiLedge? _currentLedge;
  Timer? _ledgePollTimer;

  // Animation & 3D orientation state
  double _time = 0;
  double _lastTickTime = 0;
  double _lastRenderTime = 0;
  double _idleStillSec = 0;

  double _facingAngle = 0.35;
  double _targetFacingAngle = 0.35;
  double _squashY = 1.0;
  double _tiltAngle = 0.0;
  double _flipAngle = 0.0;
  double _backflipProgress = 1.0;
  bool _isDragging = false;
  bool _isSleeping = false;
  bool _moveInFlight = false;
  double _walkDir = 0;
  double _nextAiDecisionAt = 2.5;
  double _happyUntil = 0;
  double _beakTalkTimer = 0;

  // Natural biological double-blink state
  double _blinkTimer = 0;
  double _nextBlinkDelay = 2.6;
  double _activeBlinkProgress = -1;
  bool _queuedSecondBlink = false;
  double _blinkAmount = 0;

  // Native drag tracking state (uses Android enableDrag: true + getOverlayPosition)
  int? _activePointer;
  bool _isHolding = false;
  bool _pollInFlight = false;
  bool _pointerCanceledDuringDrag = false;
  double _grabStartPosX = 0.0;
  double _grabStartPosY = 0.0;
  double _dragVelX = 0.0;
  double _dragVelY = 0.0;
  double _lastDragSampleTime = 0.0;
  double _lastPollTime = 0.0;
  double _lastNativeMoveTime = 0.0;
  double _lastTapTime = -10.0;

  // Behavior deck (shuffle bag so actions never repeat back-to-back)
  final List<_BehaviorKind> _behaviorDeck = [];
  _BehaviorKind? _lastBehavior;

  int _colorIndex = 0;
  int _phraseIndex = 0;
  String? _speechText;

  Timer? _speechTimer;
  StreamSubscription<dynamic>? _dataSub;

  static const _tapPhrases = [
    'Quack! 🦆',
    'Quack quack! ✨',
    'Thử chạm đúp để mình nhào lộn xem! 🤸',
    'Thử quăng mình xem! 🚀',
    'Đừng quên uống nước nha 💧',
  ];

  double get _maxX => math.max(30.0, (_screenW - _actualOverlayW) * 0.5);
  double get _maxY => math.max(60.0, (_screenH - _actualOverlayH) * 0.5 - 24.0);
  double get _minY => -math.max(60.0, (_screenH - _actualOverlayH) * 0.5 - 24.0);
  bool get _isLowBattery => _batteryLevel <= 20 && !_isCharging;

  @override
  void initState() {
    super.initState();
    _initPosition();
    _initBatteryWatcher();
    _initLedgeWatcher();

    _dataSub = FlutterOverlayWindow.overlayListener.listen((event) {
      if (!mounted) return;
      if (event is Map) {
        final theme = event['theme'];
        final scale = event['duckScale'];
        final w = event['screenW'];
        final h = event['screenH'];
        final cmd = event['cmd'];
        final lp = event['ledgesPath'];
        setState(() {
          if (theme is int && theme >= 0 && theme < duckThemes.length) {
            _colorIndex = theme;
          }
          if (scale is num) {
            _sizeScale = scale.toDouble().clamp(0.6, 1.35);
          }
          if (w is num && w > 200) _screenW = w.toDouble();
          if (h is num && h > 300) _screenH = h.toDouble();
          if (lp is String && lp.isNotEmpty) _ledgesPath = lp;
        });
        if (cmd == 'backflip') {
          _triggerBackflip();
        }
      }
    });

    _ticker = createTicker(_onTick)..start();
    _showSpeech('Quack! Kéo, quăng hoặc chạm đúp mình xem 🦆');
  }

  Future<void> _initPosition() async {
    final pos = await FlutterOverlayWindow.getOverlayPosition();
    if (pos != null && mounted) {
      _posX = pos.x;
      _posY = pos.y;
    }
  }

  void _initBatteryWatcher() {
    _refreshBatteryLevel();
    _batteryPollTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => _refreshBatteryLevel(),
    );

    try {
      _batterySub = _battery.onBatteryStateChanged.listen((state) {
        if (!mounted) return;
        if (state == BatteryState.charging) {
          final wasCharging = _isCharging;
          _isCharging = true;
          _announcedLowBattery = false;
          if (!wasCharging) {
            _isSleeping = false;
            _idleStillSec = 0;
            _currentLedge = null;
            _velY = -560;
            _squashY = 1.22;
            _happyUntil = _time + 1.4;
            _showSpeech('Đang nạp năng lượng!! ⚡🦆');
          }
        } else if (state == BatteryState.full) {
          _isCharging = true;
          if (!_announcedFullBattery) {
            _announcedFullBattery = true;
            _triggerBackflip();
            _showSpeech('Pin đầy 100% rồi! Chiến thôi! 🔋✨');
          }
        } else {
          _isCharging = false;
          _announcedFullBattery = false;
        }
        _refreshBatteryLevel();
      });
    } catch (_) {}
  }

  Future<void> _refreshBatteryLevel() async {
    try {
      final level = await _battery.batteryLevel;
      if (!mounted) return;
      _batteryLevel = level;
      if (level >= 100 && _isCharging && !_announcedFullBattery) {
        _announcedFullBattery = true;
        _triggerBackflip();
        _showSpeech('Pin đầy 100% rồi! Chiến thôi! 🔋✨');
      } else if (level <= 20 && !_isCharging) {
        if (!_announcedLowBattery) {
          _announcedLowBattery = true;
          _isSleeping = true;
          _showSpeech('Pin yếu quá ($level%)... buồn ngủ Zzz 🪫');
        }
      } else if (level > 25) {
        _announcedLowBattery = false;
      }
      setState(() {});
    } catch (_) {}
  }

  void _initLedgeWatcher() {
    _pollLedgesFile();
    _ledgePollTimer = Timer.periodic(
      const Duration(milliseconds: 400),
      (_) => _pollLedgesFile(),
    );
  }

  void _pollLedgesFile() {
    try {
      final file = File(_ledgesPath);
      if (!file.existsSync()) {
        if (_ledges.isNotEmpty) {
          _ledges = const [];
          _currentLedge = null;
        }
        return;
      }
      final mod = file.lastModifiedSync();
      if (_lastLedgeFileMod != null && mod == _lastLedgeFileMod) return;
      _lastLedgeFileMod = mod;

      final raw = file.readAsStringSync();
      if (raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final sw = (decoded['sw'] as num?)?.toDouble();
      final sh = (decoded['sh'] as num?)?.toDouble();
      if (sw != null && sw > 200) _screenW = sw;
      if (sh != null && sh > 300) _screenH = sh;

      final list = decoded['ledges'];
      if (list is! List) return;

      final parsed = <_UiLedge>[];
      for (final item in list) {
        if (item is Map) {
          final l = (item['l'] as num?)?.toDouble();
          final r = (item['r'] as num?)?.toDouble();
          final y = (item['y'] as num?)?.toDouble();
          final k = item['k']?.toString() ?? 'ui';
          if (l != null && r != null && y != null && r - l > 40) {
            parsed.add(_UiLedge(left: l, right: r, y: y, kind: k));
          }
        }
      }
      _ledges = parsed;
    } catch (_) {}
  }

  _BehaviorKind _drawNextBehavior() {
    if (_behaviorDeck.isEmpty) {
      _behaviorDeck.addAll(_BehaviorKind.values);
      if (_isLowBattery) {
        // Favor sleep when battery <= 20%
        _behaviorDeck.add(_BehaviorKind.sleep);
        _behaviorDeck.add(_BehaviorKind.sleep);
      }
      _behaviorDeck.shuffle(_rng);
      if (_lastBehavior != null &&
          _behaviorDeck.length > 1 &&
          _behaviorDeck.first == _lastBehavior) {
        final first = _behaviorDeck.removeAt(0);
        _behaviorDeck.add(first);
      }
    }
    final picked = _behaviorDeck.removeAt(0);
    _lastBehavior = picked;
    return picked;
  }

  double _stepNaturalBlink(double dt) {
    if (_isSleeping) {
      _activeBlinkProgress = -1;
      _queuedSecondBlink = false;
      return 1.0;
    }
    if (_isDragging) {
      _activeBlinkProgress = -1;
      return 0.0;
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

  void _triggerBackflip() {
    _isSleeping = false;
    _idleStillSec = 0;
    _walkDir = 0;
    _currentLedge = null;
    _backflipProgress = 0.0;
    _velY = -680;
    _velX = _targetFacingAngle >= 0 ? -90 : 90;
    _squashY = 1.22;
    _showSpeech('Backflip!! 🤸✨');
  }

  void _jumpOntoLedge(_UiLedge targetLedge) {
    final currentFeetY = _posY + _feetOffsetY;
    final dh = (currentFeetY - targetLedge.y).clamp(20.0, 420.0);
    final peakH = dh + 42.0;
    final vy = -math.sqrt(2.0 * _gravity * peakH).clamp(480.0, 1280.0);
    final tUp = (-vy) / _gravity;
    final tDown = math.sqrt(2.0 * 42.0 / _gravity);
    final flightTime = math.max(0.18, tUp + tDown);

    final safeLeft = math.max(-_maxX, targetLedge.left + 26.0);
    final safeRight = math.min(_maxX, targetLedge.right - 26.0);
    final landX = safeRight > safeLeft
        ? _posX.clamp(safeLeft, safeRight)
        : (targetLedge.left + targetLedge.right) * 0.5;
    final vx = ((landX - _posX) / flightTime).clamp(-420.0, 420.0);

    _currentLedge = null;
    _velY = vy;
    _velX = vx;
    _targetFacingAngle = vx >= 0 ? 0.85 : -0.85;
    _squashY = 1.22;
  }

  void _onTick(Duration elapsed) {
    final now = elapsed.inMicroseconds / 1e6;
    final dt = (now - _lastTickTime).clamp(0.0, 0.05);
    _lastTickTime = now;
    _time = now;

    if (_beakTalkTimer > 0) {
      _beakTalkTimer = math.max(0.0, _beakTalkTimer - dt);
    }

    // Verify perched ledge still exists in external UI
    if (_currentLedge != null) {
      final match = _ledges.where(
        (l) =>
            (l.y - _currentLedge!.y).abs() < 22 &&
            _posX >= l.left + 10 &&
            _posX <= l.right - 10,
      );
      if (match.isEmpty) {
        _currentLedge = null;
        _velY = 20;
      } else {
        _currentLedge = match.first;
      }
    }

    final onFloor = _posY >= _maxY - 1.5 && _velY.abs() < 35;
    final onSurface = _currentLedge != null || onFloor;
    final isBackflipping = _backflipProgress < 1.0;
    final isActiveMotion = _isHolding ||
        _isDragging ||
        !onSurface ||
        isBackflipping ||
        _walkDir != 0 ||
        _time < _happyUntil ||
        _beakTalkTimer > 0 ||
        (_targetFacingAngle - _facingAngle).abs() > 0.01 ||
        (_squashY - 1.0).abs() > 0.01;

    if (isActiveMotion) {
      _idleStillSec = 0;
    } else {
      _idleStillSec = math.min(30.0, _idleStillSec + dt);
    }

    final double minFrameInterval;
    if (isActiveMotion) {
      minFrameInterval = 0.0;
    } else if (_idleStillSec >= 12.0) {
      minFrameInterval = 0.080;
    } else if (_idleStillSec >= 3.0) {
      minFrameInterval = 0.033;
    } else {
      minFrameInterval = 0.0;
    }

    final smoothFast = 1.0 - math.exp(-14.0 * dt);
    final smoothTurn = 1.0 - math.exp(-10.0 * dt);
    _squashY += (1.0 - _squashY) * smoothFast;
    _facingAngle += (_targetFacingAngle - _facingAngle) * smoothTurn;
    _blinkAmount = _stepNaturalBlink(dt);

    if (isBackflipping) {
      _backflipProgress = (_backflipProgress + dt * 1.45).clamp(0.0, 1.0);
      _flipAngle = _backflipProgress * math.pi * 2.0;
      if (_backflipProgress >= 1.0) {
        _flipAngle = 0.0;
      }
    }

    bool moved = false;

    if (_isHolding || _isDragging) {
      if (_time - _lastPollTime >= 0.03) {
        _lastPollTime = _time;
        _pollNativeOverlayPosition();
      }
      if (_time - _lastNativeMoveTime > 0.07) {
        _tiltAngle += (0.0 - _tiltAngle) * (1.0 - math.exp(-10.0 * dt));
      }
      if (_pointerCanceledDuringDrag && (_time - _lastNativeMoveTime > 0.22)) {
        _finishDragRelease(allowTap: false);
      }
    } else {
      if (!onSurface) {
        _isSleeping = false;
        final prevFeetY = _posY + _feetOffsetY;
        _velY += _gravity * dt;
        _posX += _velX * dt;
        _posY += _velY * dt;
        _velX *= math.pow(0.992, dt * 60).toDouble();
        _tiltAngle = (_velX / 900.0).clamp(-0.55, 0.55);
        moved = true;

        // One-way platform landing on external UI ledge/keyboard while falling gently
        if (_velY > 0 && _velX.abs() < 520 && _ledges.isNotEmpty) {
          final nextFeetY = _posY + _feetOffsetY;
          for (final ledge in _ledges) {
            if (_posX >= ledge.left + 12 &&
                _posX <= ledge.right - 12 &&
                prevFeetY <= ledge.y + 14 &&
                nextFeetY >= ledge.y - 6) {
              _posY = (ledge.y - _feetOffsetY).clamp(_minY, _maxY);
              _currentLedge = ledge;
              _velY = 0;
              _velX = 0;
              _tiltAngle = 0;
              _squashY = 0.78;
              _syncOverlayPosition();
              _showSpeech(
                ledge.kind == 'keyboard'
                    ? 'Đậu lên bàn phím nè! ⌨️🦆'
                    : 'Đậu lên khung app rồi! 🪜🦆',
              );
              break;
            }
          }
        }

        if (_posX < -_maxX) {
          _posX = -_maxX;
          _velX = _velX.abs() * _wallBounce;
          _targetFacingAngle = 0.55;
          _squashY = 1.18;
          if (_velX > 220) _showSpeech('Á! Đập tường! 💥');
        } else if (_posX > _maxX) {
          _posX = _maxX;
          _velX = -_velX.abs() * _wallBounce;
          _targetFacingAngle = -0.55;
          _squashY = 1.18;
          if (_velX.abs() > 220) _showSpeech('Ui da! 💥');
        }

        if (_posY < _minY) {
          _posY = _minY;
          _velY = _velY.abs() * _bounceDamping;
          _squashY = 0.82;
        }

        if (_currentLedge == null && _posY >= _maxY) {
          _posY = _maxY;
          if (_velY > 180) {
            _velY = -_velY * _bounceDamping;
            _velX *= _groundFriction;
            _squashY = 0.76;
          } else {
            _velY = 0;
            _velX = 0;
            _tiltAngle = 0;
          }
        }
      } else {
        // Standing or walking on floor OR on an external UI ledge
        if (_currentLedge != null) {
          _posY = (_currentLedge!.y - _feetOffsetY).clamp(_minY, _maxY);
        } else {
          _posY = _maxY;
        }
        _velY = 0;
        _tiltAngle += (0.0 - _tiltAngle) * (1.0 - math.exp(-12.0 * dt));

        if (_time >= _nextAiDecisionAt) {
          final next = _drawNextBehavior();
          _isSleeping = false;
          _walkDir = 0;

          switch (next) {
            case _BehaviorKind.walkLeft:
              _walkDir = -1;
              _targetFacingAngle = -0.82;
              _nextAiDecisionAt = _time + 2.0 + _rng.nextDouble() * 2.2;
            case _BehaviorKind.walkRight:
              _walkDir = 1;
              _targetFacingAngle = 0.82;
              _nextAiDecisionAt = _time + 2.0 + _rng.nextDouble() * 2.2;
            case _BehaviorKind.stand:
              _targetFacingAngle = _targetFacingAngle >= 0 ? 0.35 : -0.35;
              _nextAiDecisionAt = _time + 2.4 + _rng.nextDouble() * 2.5;
            case _BehaviorKind.hop:
              _currentLedge = null;
              _velY = -440;
              _squashY = 1.18;
              _happyUntil = _time + 0.9;
              _targetFacingAngle = _targetFacingAngle >= 0 ? 0.35 : -0.35;
              _nextAiDecisionAt = _time + 2.2;
            case _BehaviorKind.backflip:
              _triggerBackflip();
              _nextAiDecisionAt = _time + 2.8;
            case _BehaviorKind.sleep:
              _isSleeping = true;
              _targetFacingAngle = _targetFacingAngle >= 0 ? 0.35 : -0.35;
              _showSpeech(
                _isLowBattery
                    ? 'Pin yếu ($_batteryLevel%)... Zzz 🪫'
                    : 'Buồn ngủ quá... Zzz 😴',
              );
              _nextAiDecisionAt = _time + 5.5 + _rng.nextDouble() * 3.0;
            case _BehaviorKind.jumpToLedge:
              final currentFeetY = _posY + _feetOffsetY;
              final higherLedges = _ledges.where(
                (l) => l.y < currentFeetY - 35 && l.y > currentFeetY - 400,
              ).toList();
              if (higherLedges.isNotEmpty) {
                final targetLedge = higherLedges[_rng.nextInt(higherLedges.length)];
                _jumpOntoLedge(targetLedge);
                _nextAiDecisionAt = _time + 3.0;
              } else if (_currentLedge != null && _rng.nextDouble() < 0.45) {
                // Hop down off the current ledge back toward floor
                final dir = _targetFacingAngle >= 0 ? 1.0 : -1.0;
                _currentLedge = null;
                _velY = -280;
                _velX = dir * 110;
                _squashY = 1.16;
                _nextAiDecisionAt = _time + 2.5;
              } else {
                _nextAiDecisionAt = _time + 1.4;
              }
          }
        }

        if (_walkDir != 0) {
          final walkSpeed = _isLowBattery ? 26.0 : 42.0;
          _posX += _walkDir * walkSpeed * dt;
          moved = true;

          final minBoundX =
              _currentLedge != null ? math.max(-_maxX, _currentLedge!.left + 18) : -_maxX;
          final maxBoundX =
              _currentLedge != null ? math.min(_maxX, _currentLedge!.right - 18) : _maxX;

          if (_posX <= minBoundX || _posX >= maxBoundX) {
            final atLeft = _posX <= minBoundX;
            _posX = atLeft ? minBoundX : maxBoundX;
            if (_currentLedge != null && _rng.nextDouble() < 0.25) {
              // 25% chance to hop off the ledge edge instead of turning around
              final hopDir = atLeft ? -1.0 : 1.0;
              _currentLedge = null;
              _walkDir = 0;
              _velY = -280;
              _velX = hopDir * 105;
              _squashY = 1.15;
            } else {
              _walkDir = 0;
              _targetFacingAngle = atLeft ? 0.35 : -0.35;
              _nextAiDecisionAt = _time + 0.65;
            }
          }
        }
      }
    }

    if (moved) {
      _syncOverlayPosition();
    }

    if (mounted && (now - _lastRenderTime >= minFrameInterval)) {
      _lastRenderTime = now;
      setState(() {});
    }
  }

  void _syncOverlayPosition() {
    if (_moveInFlight) return;
    _moveInFlight = true;
    FlutterOverlayWindow.moveOverlay(OverlayPosition(_posX, _posY))
        .whenComplete(() => _moveInFlight = false);
  }

  void _showSpeech(String text) {
    _speechTimer?.cancel();
    _beakTalkTimer = 0.65;
    setState(() => _speechText = text);
    _speechTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _speechText = null);
    });
  }

  void _onTapDuck() {
    _isSleeping = false;
    _idleStillSec = 0;
    _currentLedge = null;
    _velY = -520;
    _velX = (_rng.nextDouble() - 0.5) * 160;
    _squashY = 1.2;
    _happyUntil = _time + 1.1;
    _targetFacingAngle = _targetFacingAngle >= 0 ? 0.35 : -0.35;
    _showSpeech(_tapPhrases[_phraseIndex % _tapPhrases.length]);
    _phraseIndex++;
  }

  Future<void> _pollNativeOverlayPosition() async {
    if (_pollInFlight || (!_isHolding && !_isDragging)) return;
    _pollInFlight = true;
    try {
      final pos = await FlutterOverlayWindow.getOverlayPosition();
      if (pos == null || !mounted || (!_isHolding && !_isDragging)) return;

      final dx = pos.x - _posX;
      final dy = pos.y - _posY;
      if (dx.abs() > 0.5 || dy.abs() > 0.5) {
        final dtSample = (_time - _lastDragSampleTime).clamp(0.012, 0.12);
        final instVx = dx / dtSample;
        final instVy = dy / dtSample;
        _dragVelX = _dragVelX * 0.45 + instVx * 0.55;
        _dragVelY = _dragVelY * 0.45 + instVy * 0.55;
        _lastDragSampleTime = _time;
        _lastNativeMoveTime = _time;

        _posX = pos.x;
        _posY = pos.y;
        _tiltAngle = (-dx * 0.032).clamp(-0.55, 0.55);
        if (dx.abs() > 0.8) {
          _targetFacingAngle = (dx * 0.08).clamp(-0.9, 0.9);
        }

        if (!_isDragging) {
          final movedDist = math.sqrt(
            math.pow(_posX - _grabStartPosX, 2) +
                math.pow(_posY - _grabStartPosY, 2),
          );
          if (movedDist > 8.0) {
            _isDragging = true;
            _squashY = 1.12;
            _showSpeech('Á! Thả mình xuống! 😵');
          }
        }
      }
    } finally {
      _pollInFlight = false;
    }
  }

  Future<void> _finishDragRelease({required bool allowTap}) async {
    final wasDragging = _isDragging;
    _activePointer = null;
    _isHolding = false;
    _isDragging = false;
    _pointerCanceledDuringDrag = false;

    final pos = await FlutterOverlayWindow.getOverlayPosition();
    if (pos != null && mounted) {
      _posX = pos.x.clamp(-_maxX, _maxX);
      _posY = pos.y.clamp(_minY, _maxY);
    }

    if (wasDragging) {
      if (_time - _lastNativeMoveTime > 0.14) {
        _dragVelX = 0.0;
        _dragVelY = 0.0;
      }
      _velX = (_dragVelX * 0.65).clamp(-1400.0, 1400.0);
      _velY = (_dragVelY * 0.65).clamp(-1400.0, 1400.0);
      _nextAiDecisionAt = _time + 2.5;
      _targetFacingAngle = _velX.abs() > 60
          ? (_velX > 0 ? 0.65 : -0.65)
          : (_targetFacingAngle >= 0 ? 0.35 : -0.35);

      if (math.sqrt(_velX * _velX + _velY * _velY) > 650) {
        _showSpeech('Weeeee!! 🛸');
      }
    } else if (allowTap) {
      if (_time - _lastTapTime < 0.28) {
        _lastTapTime = -10.0;
        _triggerBackflip();
      } else {
        _lastTapTime = _time;
        _onTapDuck();
      }
    }
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    _isHolding = true;
    _pointerCanceledDuringDrag = false;
    _currentLedge = null;
    _grabStartPosX = _posX;
    _grabStartPosY = _posY;
    _lastDragSampleTime = _time;
    _lastNativeMoveTime = _time;
    _dragVelX = 0.0;
    _dragVelY = 0.0;
    _velX = 0.0;
    _velY = 0.0;
    _walkDir = 0.0;
    _backflipProgress = 1.0;
    _flipAngle = 0.0;
    _isSleeping = false;
    _idleStillSec = 0;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) return;
    _lastNativeMoveTime = _time;
  }

  void _onPointerUpOrCancel(PointerEvent event, {required bool canceled}) {
    if (event.pointer != _activePointer) return;
    if (canceled) {
      _pointerCanceledDuringDrag = true;
      _lastNativeMoveTime = _time;
      return;
    }
    _finishDragRelease(allowTap: true);
  }

  DuckActionState get _currentActionState {
    if (_isDragging) return DuckActionState.grabbed;
    if (_backflipProgress < 1.0) return DuckActionState.backflip;
    if (_currentLedge == null && (_posY < _maxY - 4 || _velY.abs() > 40)) {
      return DuckActionState.airborne;
    }
    if (_isSleeping) return DuckActionState.sleep;
    if (_time < _happyUntil) return DuckActionState.happy;
    if (_walkDir != 0) return DuckActionState.walking;
    return DuckActionState.idle;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _dataSub?.cancel();
    _batterySub?.cancel();
    _batteryPollTimer?.cancel();
    _ledgePollTimer?.cancel();
    _speechTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = duckThemes[_colorIndex];
    final beakOpen = _beakTalkTimer > 0
        ? (0.35 + 0.65 * math.sin(_time * 26).abs())
        : 0.0;

    return Material(
      color: Colors.transparent,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth > 20 && constraints.maxHeight > 20) {
            _actualOverlayW = constraints.maxWidth;
            _actualOverlayH = constraints.maxHeight;
          }
          return Stack(
            alignment: Alignment.center,
            children: [
              if (_speechText != null)
                Positioned(
                  top: 0,
                  left: 2,
                  right: 2,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.95),
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 5,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Text(
                          _speechText!,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1F242E),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                bottom: 0,
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: _onPointerDown,
                  onPointerMove: _onPointerMove,
                  onPointerUp: (e) => _onPointerUpOrCancel(e, canceled: false),
                  onPointerCancel: (e) =>
                      _onPointerUpOrCancel(e, canceled: true),
                  child: SizedBox(
                    width: _duckWidgetW,
                    height: _duckWidgetH,
                    child: CustomPaint(
                      painter: MicroDuck3DPainter(
                        time: _time,
                        actionState: _currentActionState,
                        facingAngle: _facingAngle,
                        tiltAngle: _tiltAngle,
                        flipAngle: _flipAngle,
                        squashY: _squashY,
                        velY: _velY,
                        blinkAmount: _blinkAmount,
                        beakOpen: beakOpen,
                        accentOrange: theme.orange,
                        eyeRingColor: theme.yellow,
                      ),
                    ),
                  ),
                ),
              ),
              if (_isCharging || _isLowBattery)
                Positioned(
                  bottom: 4,
                  right: 4,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _isCharging
                            ? const Color(0xDD15803D)
                            : const Color(0xDDB91C1C),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        _isCharging ? '⚡$_batteryLevel%' : '🪫$_batteryLevel%',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 8.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
