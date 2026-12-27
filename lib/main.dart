import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'ui/home_screen.dart';
import 'core/services/diagnostic_runtime.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  DiagnosticRuntime.instance.start();
  MediaKit.ensureInitialized();
  runApp(const StreamBoxTvApp());
}

class StreamBoxTvApp extends StatelessWidget {
  const StreamBoxTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Stream Box TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.indigo,
          brightness: Brightness.dark,
        ),
      ),
      home: const HomeScreen(),
    );
  }
}
