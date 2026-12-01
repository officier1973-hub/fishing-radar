import 'dart:async';
import 'package:flutter/material.dart';
import 'pages/features_tour_page.dart';
import 'pages/map_page.dart';
import 'services/api_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: const Color(0xFF041E2B),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'Ошибка интерфейса:\n${details.exceptionAsString()}',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ),
      ),
    );
  };

  runApp(const FishingRadarApp());
  unawaited(ApiService.initSupabase());
}

class FishingRadarApp extends StatelessWidget {
  const FishingRadarApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fishing Radar',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF006D77)),
        useMaterial3: true,
      ),
      home: const _StartupGate(),
    );
  }
}

class _StartupGate extends StatefulWidget {
  const _StartupGate();

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  bool? _showTour;

  @override
  void initState() {
    super.initState();
    _checkTour();
  }

  Future<void> _checkTour() async {
    var shouldShow = true;
    try {
      shouldShow = await FeatureTourService.shouldShowOnStartup();
    } catch (_) {
      shouldShow = false;
    }
    if (!mounted) return;
    setState(() => _showTour = shouldShow);
  }

  @override
  Widget build(BuildContext context) {
    final show = _showTour;
    if (show == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF041E2B),
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF4CC9F0)),
        ),
      );
    }

    if (show) {
      return FeaturesTourPage(
        isStartupFlow: true,
        onFinished: () {
          if (!mounted) return;
          setState(() => _showTour = false);
        },
      );
    }

    return const MapPage();
  }
}
