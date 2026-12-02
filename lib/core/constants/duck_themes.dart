import 'package:flutter/material.dart';

class DuckTheme {
  const DuckTheme({
    required this.name,
    required this.orange,
    required this.yellow,
  });

  final String name;
  final Color orange;
  final Color yellow;
}

const List<DuckTheme> duckThemes = [
  DuckTheme(
    name: 'MicroDuck Cam',
    orange: Color(0xFFEF6C00),
    yellow: Color(0xFFFFD600),
  ),
  DuckTheme(
    name: 'Cyber Xanh',
    orange: Color(0xFF0288D1),
    yellow: Color(0xFF40E0FF),
  ),
  DuckTheme(
    name: 'Sakura Hồng',
    orange: Color(0xFFEC407A),
    yellow: Color(0xFFFFD54F),
  ),
  DuckTheme(
    name: 'Neon Tím',
    orange: Color(0xFF7E57C2),
    yellow: Color(0xFF69F0AE),
  ),
];
