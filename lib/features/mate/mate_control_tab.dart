import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:mate_app/core/constants/duck_themes.dart';
import 'package:mate_app/core/engine/micro_duck_3d_engine.dart';

class MateControlTab extends StatefulWidget {
  const MateControlTab({
    super.key,
    required this.selectedThemeIndex,
    required this.onSelectTheme,
  });

  final int selectedThemeIndex;
  final ValueChanged<int> onSelectTheme;

  @override
  State<MateControlTab> createState() => _MateControlTabState();
}

class _MateControlTabState extends State<MateControlTab>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _duckSystemChannel = MethodChannel('com.example.mate_app/duck_system');

  bool _hasPermission = false;
  bool _hasAccessibility = false;
  bool _isOverlayActive = false;
  int _duckSizePreset = 0; // 0 = Nhỏ, 1 = Vừa, 2 = Lớn
  String? _ledgesCachePath;
  String _statusMessage = '';

  static const _sizeLabels = ['Nhỏ', 'Vừa', 'Lớn'];
  static const _sizeScales = [0.78, 0.94, 1.12];

  late final Ticker _previewTicker;
  double _previewTime = 0;
  double _lastPreviewTime = 0;
  double _previewYaw = 0.38;
  double _previewPitch = 0.14;
  double _previewBeakTimer = 0.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _previewTicker = createTicker((elapsed) {
      final now = elapsed.inMicroseconds / 1e6;
      final dt = (now - _lastPreviewTime).clamp(0.0, 0.05);
      _lastPreviewTime = now;
      setState(() {
        _previewTime = now;
        if (_previewBeakTimer > 0) {
          _previewBeakTimer = math.max(0.0, _previewBeakTimer - dt);
        }
      });
    })..start();
    _refreshStatus();
  }

  @override
  void dispose() {
    _previewTicker.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus() async {
    final granted = await FlutterOverlayWindow.isPermissionGranted();
    final active = await FlutterOverlayWindow.isActive();
    bool a11y = false;
    String? cachePath;
    try {
      a11y = await _duckSystemChannel.invokeMethod<bool>('isAccessibilityEnabled') ?? false;
      cachePath = await _duckSystemChannel.invokeMethod<String>('getLedgesCachePath');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _hasPermission = granted;
      _hasAccessibility = a11y;
      _isOverlayActive = active;
      _ledgesCachePath = cachePath;
    });
  }

  Future<void> _requestPermission() async {
    await FlutterOverlayWindow.requestPermission();
    await _refreshStatus();
  }

  Future<void> _openAccessibilitySettings() async {
    try {
      await _duckSystemChannel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  Future<void> _sendConfigToOverlay({
    int? themeIndex,
    int? sizePreset,
    String? command,
  }) async {
    final screen = MediaQuery.of(context).size;
    final preset = sizePreset ?? _duckSizePreset;
    await FlutterOverlayWindow.shareData({
      'theme': themeIndex ?? widget.selectedThemeIndex,
      'duckScale': _sizeScales[preset],
      'screenW': screen.width,
      'screenH': screen.height,
      if (_ledgesCachePath != null) 'ledgesPath': _ledgesCachePath,
      if (command != null) 'cmd': command,
    });
  }

  Future<void> _toggleOverlay() async {
    try {
      final granted = await FlutterOverlayWindow.isPermissionGranted();
      if (!granted) {
        setState(() => _statusMessage = 'Chưa có quyền — đang mở Cài đặt...');
        await FlutterOverlayWindow.requestPermission();
        await _refreshStatus();
        return;
      }

      final active = await FlutterOverlayWindow.isActive();
      if (active) {
        await FlutterOverlayWindow.closeOverlay();
        setState(() => _statusMessage = 'Đã tắt MicroDuck.');
      } else {
        await FlutterOverlayWindow.showOverlay(
          enableDrag: true,
          overlayTitle: 'MicroDuck đang chạy',
          overlayContent: 'Kéo & quăng MicroDuck khắp màn hình!',
          flag: OverlayFlag.defaultFlag,
          visibility: NotificationVisibility.visibilityPublic,
          positionGravity: PositionGravity.none,
          width: 300,
          height: 380,
        );
        await Future.delayed(const Duration(milliseconds: 350));
        await _sendConfigToOverlay();
        setState(() => _statusMessage = 'Đã thả MicroDuck ra màn hình!');
      }
    } catch (e) {
      setState(() => _statusMessage = 'Lỗi: $e');
    }

    await _refreshStatus();
  }

  Future<void> _handleSelectColor(int index) async {
    widget.onSelectTheme(index);
    if (_isOverlayActive) {
      await _sendConfigToOverlay(themeIndex: index);
    }
  }

  Future<void> _handleSelectSize(int preset) async {
    setState(() => _duckSizePreset = preset);
    if (_isOverlayActive) {
      await _sendConfigToOverlay(sizePreset: preset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = duckThemes[widget.selectedThemeIndex];
    final previewBeakOpen = _previewBeakTimer > 0
        ? (0.35 + 0.65 * math.sin(_previewTime * 26).abs())
        : 0.0;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanUpdate: (details) {
                setState(() {
                  _previewYaw += details.delta.dx * 0.014;
                  _previewPitch =
                      (_previewPitch + details.delta.dy * 0.008).clamp(-0.35, 0.55);
                });
              },
              onTap: () => setState(() => _previewBeakTimer = 0.5),
              child: SizedBox(
                width: 190,
                height: 220,
                child: CustomPaint(
                  painter: MicroDuck3DPainter(
                    time: _previewTime,
                    actionState: DuckActionState.idle,
                    facingAngle: _previewYaw,
                    tiltAngle: 0,
                    flipAngle: 0,
                    squashY: 1.0,
                    velY: 0,
                    blinkAmount: 0,
                    beakOpen: previewBeakOpen,
                    accentOrange: selected.orange,
                    eyeRingColor: selected.yellow,
                    cameraPitch: _previewPitch,
                  ),
                ),
              ),
            ),
            const Text(
              'Vuốt để xoay 360° • Chạm để mở mỏ',
              style: TextStyle(fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: List.generate(duckThemes.length, (i) {
                final item = duckThemes[i];
                return ChoiceChip(
                  label: Text(item.name),
                  selected: widget.selectedThemeIndex == i,
                  onSelected: (_) => _handleSelectColor(i),
                );
              }),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text(
                  'Cỡ vịt:',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                for (int i = 0; i < _sizeLabels.length; i++)
                  ChoiceChip(
                    label: Text(_sizeLabels[i]),
                    selected: _duckSizePreset == i,
                    onSelected: (_) => _handleSelectSize(i),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            if (!_hasPermission) ...[
              FilledButton.tonalIcon(
                onPressed: _requestPermission,
                icon: const Icon(Icons.layers_outlined),
                label: const Text('Cấp quyền hiển thị trên app khác'),
              ),
              const SizedBox(height: 10),
            ],
            if (!_hasAccessibility) ...[
              FilledButton.tonalIcon(
                onPressed: _openAccessibilitySettings,
                icon: const Icon(Icons.accessibility_new),
                label: const Text('Bật đứng trên UI app & bàn phím'),
              ),
              const SizedBox(height: 12),
            ] else ...[
              Chip(
                avatar: Icon(Icons.check_circle, color: Colors.green.shade700, size: 18),
                label: const Text(
                  'Đã bật đứng trên UI app & bàn phím',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _toggleOverlay,
                  icon: Icon(
                    _isOverlayActive ? Icons.visibility_off : Icons.smart_toy,
                  ),
                  label: Text(
                    _isOverlayActive ? 'Thu hồi' : 'Thả MicroDuck',
                  ),
                ),
                if (_isOverlayActive)
                  FilledButton.tonalIcon(
                    onPressed: () => _sendConfigToOverlay(command: 'backflip'),
                    icon: const Icon(Icons.rotate_left),
                    label: const Text('Nhào lộn'),
                  ),
              ],
            ),
            if (_statusMessage.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _statusMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _statusMessage.startsWith('Lỗi')
                      ? Colors.red
                      : Colors.green.shade700,
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Text(
              '• Nhấn giữ & kéo: nhấc lên giãy chân & vẫy cánh\n'
              '• Vuốt nhanh thả: quăng đập tường & rơi theo trọng lực\n'
              '• Chạm 1 cái: nhảy kêu Quack! | Chạm đúp: Lộn nhào 360°\n'
              '• Bấm nút "Thu hồi" trong app để ẩn MicroDuck',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }
}
