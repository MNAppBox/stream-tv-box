import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'ui/country_screen.dart';
import 'ui/tv_design_tokens.dart';
import 'core/services/diagnostic_runtime.dart';
import 'core/services/playback_route_pilot.dart';
import 'core/services/ui_performance.dart';
import 'core/services/ui_screen_telemetry.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  UiPerformance.instance.start();
  DiagnosticRuntime.instance.start();
  MediaKit.ensureInitialized();
  runApp(const StreamBoxTvApp());
  unawaited(PlaybackRoutePilot.restore());
}

class StreamBoxTvApp extends StatelessWidget {
  const StreamBoxTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Stream Box TV',
      debugShowCheckedModeBanner: false,
      theme: TvDesignTokens.theme,
      navigatorObservers: [UiScreenTelemetry.instance],
      home: const CountryScreen(),
    );
  }
}
