import 'package:flutter/material.dart';
import 'package:mate_app/app/home_shell.dart';

class MateApp extends StatelessWidget {
  const MateApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'MicroDuck Mate',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFEF6C00)),
        useMaterial3: true,
      ),
      home: const HomeShell(),
    );
  }
}
