import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';
import 'services/device_pairing_service.dart';
import 'services/document_service.dart';
import 'services/health_service.dart';
import 'services/memory_service.dart';
import 'services/payment_service.dart';
import 'services/reminder_service.dart';
import 'services/safety_service.dart';
import 'services/secrets_bootstrap.dart';
import 'services/settings_service.dart';
import 'services/smart_home_service.dart';
import 'services/task_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
    ),
  );

  final memory = MemoryService();
  final tasks = TaskService();
  final documents = DocumentService();
  final reminders = ReminderService();
  final payments = PaymentService();
  final settings = SettingsService();
  final health = HealthService();
  final safety = SafetyService();
  final pairing = DevicePairingService();
  final smartHome = SmartHomeService();

  await memory.init();
  await tasks.init();
  await documents.init();
  await reminders.init();
  await payments.init();
  await settings.init();
  await health.init();
  await safety.init();
  await pairing.init();
  await smartHome.init();
  await bootstrapSecrets(settings);
  // Default calm care voice when ElevenLabs is configured.
  await settings.setElevenVoicePreset('care');

  runApp(
    CareAgentApp(
      memory: memory,
      tasks: tasks,
      documents: documents,
      reminders: reminders,
      payments: payments,
      settings: settings,
      health: health,
      safety: safety,
      pairing: pairing,
      smartHome: smartHome,
    ),
  );
}

class CareAgentApp extends StatefulWidget {
  const CareAgentApp({
    super.key,
    required this.memory,
    required this.tasks,
    required this.documents,
    required this.reminders,
    required this.payments,
    required this.settings,
    required this.health,
    required this.safety,
    required this.pairing,
    required this.smartHome,
  });

  final MemoryService memory;
  final TaskService tasks;
  final DocumentService documents;
  final ReminderService reminders;
  final PaymentService payments;
  final SettingsService settings;
  final HealthService health;
  final SafetyService safety;
  final DevicePairingService pairing;
  final SmartHomeService smartHome;

  @override
  State<CareAgentApp> createState() => _CareAgentAppState();
}

class _CareAgentAppState extends State<CareAgentApp> {
  late bool _onboardingDone;

  @override
  void initState() {
    super.initState();
    _onboardingDone = widget.settings.onboardingDone;
  }

  void _finishOnboarding() {
    setState(() => _onboardingDone = true);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CareAgent',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE53935),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFFAFAFB),
        // Explicit sizes everywhere — avoids fontSize == null asserts on web.
        textTheme: const TextTheme(
          displayLarge: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Color(0xFF141418)),
          displayMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: Color(0xFF141418)),
          displaySmall: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF141418)),
          headlineLarge: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF141418)),
          headlineMedium: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Color(0xFF141418)),
          headlineSmall: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Color(0xFF141418)),
          titleLarge: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: Color(0xFF141418)),
          titleMedium: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF141418)),
          titleSmall: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF141418)),
          bodyLarge: TextStyle(fontSize: 17, height: 1.35, color: Color(0xFF141418)),
          bodyMedium: TextStyle(fontSize: 15, height: 1.35, color: Color(0xFF141418)),
          bodySmall: TextStyle(fontSize: 13, height: 1.3, color: Color(0xFF141418)),
          labelLarge: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Color(0xFF141418)),
          labelMedium: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF141418)),
          labelSmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF141418)),
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          titleTextStyle: TextStyle(
            color: Color(0xFF1B1B1F),
            fontSize: 22,
            fontWeight: FontWeight.w700,
          ),
          iconTheme: IconThemeData(color: Color(0xFF1B1B1F)),
        ),
      ),
      home: _onboardingDone
          ? HomeScreen(
              memory: widget.memory,
              tasks: widget.tasks,
              documents: widget.documents,
              reminders: widget.reminders,
              payments: widget.payments,
              settings: widget.settings,
              health: widget.health,
              safety: widget.safety,
              pairing: widget.pairing,
              smartHome: widget.smartHome,
            )
          : OnboardingScreen(
              memory: widget.memory,
              settings: widget.settings,
              safety: widget.safety,
              onFinished: _finishOnboarding,
            ),
    );
  }
}
