import 'package:flutter/material.dart';

import 'services/analytics_service.dart';
import 'theme/app_theme.dart';
import 'ui/float_overlay.dart';
import 'ui/home_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // The floating orb is rendered by the same web bundle in a tiny transparent
  // Electron window: main.js loads index.html?overlay=1 for it.
  final overlayMode = Uri.base.queryParameters['overlay'] == '1';
  if (overlayMode) {
    runApp(const FloatOverlay());
    return;
  }

  final analytics = AnalyticsService.instance;
  analytics.info('App', '应用启动');

  runApp(const FloatApp());
}

class FloatApp extends StatelessWidget {
  const FloatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Float',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: const HomePage(),
    );
  }
}
