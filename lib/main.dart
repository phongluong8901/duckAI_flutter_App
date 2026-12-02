import 'package:flutter/material.dart';
import 'package:mate_app/app/mate_app.dart';
import 'package:mate_app/features/mate/overlay_micro_duck.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MateApp());
}

/// Entry point for the Android floating overlay window.
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: OverlayMicroDuckWidget(),
    ),
  );
}
