import 'package:flutter/material.dart';
import 'package:mate_app/core/constants/duck_themes.dart';
import 'package:mate_app/features/mate/mate_control_tab.dart';
import 'package:mate_app/features/spatial_pin/spatial_pin_tab.dart';
import 'package:mate_app/features/vr_ar/vr_duck_tab.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedTab = 0;
  int _selectedThemeIndex = 0;
  bool _isSwitchingTab = false;

  Future<void> _onSelectTab(int idx) async {
    if (_selectedTab == idx || _isSwitchingTab) return;
    final needsCameraRelease =
        (_selectedTab == 1 || _selectedTab == 2) || (idx == 1 || idx == 2);

    if (!needsCameraRelease) {
      setState(() => _selectedTab = idx);
      return;
    }

    setState(() => _isSwitchingTab = true);
    // 280ms grace period so CameraController or ARSceneView releases camera cleanly
    await Future.delayed(const Duration(milliseconds: 280));
    if (!mounted) return;
    setState(() {
      _selectedTab = idx;
      _isSwitchingTab = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = duckThemes[_selectedThemeIndex];

    return Scaffold(
      appBar: _selectedTab == 0
          ? AppBar(title: const Text('MicroDuck 3D Desktop Mate'))
          : null,
      body: _isSwitchingTab
          ? const ColoredBox(
              color: Color(0xFF0F172A),
              child: Center(child: CircularProgressIndicator()),
            )
          : switch (_selectedTab) {
              0 => MateControlTab(
                  selectedThemeIndex: _selectedThemeIndex,
                  onSelectTheme: (i) => setState(() => _selectedThemeIndex = i),
                ),
              1 => VrDuckTab(
                  accentOrange: theme.orange,
                  eyeRingColor: theme.yellow,
                  themeName: theme.name,
                ),
              _ => SpatialPinTab(
                  accentOrange: theme.orange,
                  eyeRingColor: theme.yellow,
                  themeName: theme.name,
                ),
            },
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: _onSelectTab,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.smart_toy_outlined),
            selectedIcon: Icon(Icons.smart_toy),
            label: 'Desktop Mate',
          ),
          NavigationDestination(
            icon: Icon(Icons.view_in_ar_outlined),
            selectedIcon: Icon(Icons.view_in_ar),
            label: 'Thế giới VR/AR',
          ),
          NavigationDestination(
            icon: Icon(Icons.pin_drop_outlined),
            selectedIcon: Icon(Icons.pin_drop),
            label: 'Ghim sàn AR',
          ),
        ],
      ),
    );
  }
}
