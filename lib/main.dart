import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/reminder_item.dart';
import 'screens/family_setup_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/senior_home_screen.dart';
import 'services/device_pairing_service.dart';
import 'services/document_service.dart';
import 'services/family_cloud_service.dart';
import 'services/health_service.dart';
import 'services/location_service.dart';
import 'services/memory_service.dart';
import 'services/notification_service.dart';
import 'services/payment_service.dart';
import 'services/reminder_engine.dart';
import 'services/reminder_scheduler.dart';
import 'services/reminder_service.dart';
import 'services/safety_service.dart';
import 'services/secrets_bootstrap.dart';
import 'services/settings_service.dart';
import 'services/smart_home_service.dart';
import 'services/task_service.dart';
import 'services/voice_service.dart';
import 'services/wearable_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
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
  final location = LocationService();
  final wearable = WearableService();
  final reminderScheduler = ReminderScheduler(reminders: reminders);

  await memory.init();
  await tasks.init();
  await documents.init();
  await reminders.init();
  reminders.scheduler = reminderScheduler;
  await payments.init();
  await settings.init();
  await health.init();
  await safety.init();
  await pairing.init();
  await smartHome.init();
  await location.init();
  await wearable.init();
  // OS alarms so reminders fire with screen off / app in background.
  await reminderScheduler.initAndRescheduleAll();
  await bootstrapSecrets(settings);
  await settings.setElevenVoicePreset('care');
  if (settings.ttsEngine != 'elevenlabs') {
    await settings.setTtsEngine('offline');
  }
  await settings.setUseHostedBackend(true);
  if (settings.subscriptionPlan.isEmpty) {
    await settings.setSubscriptionPlan('family_trial');
  }

  final familyCloud = FamilyCloudService(
    pairing: pairing,
    reminders: reminders,
    tasks: tasks,
    safety: safety,
  );
  if (pairing.isLinked) {
    familyCloud.startPolling();
  }

  unawaited(location.refresh());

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
      familyCloud: familyCloud,
      location: location,
      wearable: wearable,
      reminderScheduler: reminderScheduler,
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
    required this.familyCloud,
    required this.location,
    required this.wearable,
    required this.reminderScheduler,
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
  final FamilyCloudService familyCloud;
  final LocationService location;
  final WearableService wearable;
  final ReminderScheduler reminderScheduler;

  @override
  State<CareAgentApp> createState() => _CareAgentAppState();
}

class _CareAgentAppState extends State<CareAgentApp>
    with WidgetsBindingObserver {
  late bool _onboardingDone;
  late bool _familySetupDone;
  late ReminderEngine _engine;
  late VoiceService _voice;
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  Timer? _geoTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _onboardingDone = widget.settings.onboardingDone;
    _familySetupDone =
        widget.settings.familySetupDone || widget.pairing.isLinked;
    _voice = VoiceService(settings: widget.settings);
    unawaited(_voice.init());
    _engine = ReminderEngine(
      reminders: widget.reminders,
      health: widget.health,
      safety: widget.safety,
      familyCloud: widget.familyCloud,
      onFire: _onReminderFire,
    );
    // In-app catch-up + voice when process is alive (OS still notifies if not).
    _engine.start(every: const Duration(seconds: 20));
    _geoTimer = Timer.periodic(const Duration(minutes: 10), (_) {
      unawaited(_geoTick());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Re-arm OS schedules after OEM kills / battery optimizations.
      unawaited(widget.reminderScheduler.rescheduleAll());
      unawaited(_engine.tick());
      // Pull SOS + family messages that arrived while app was closed.
      if (widget.pairing.isLinked) {
        unawaited(widget.familyCloud.pullAndApply());
        unawaited(widget.familyCloud.pushLocal());
      }
    }
  }

  Future<void> _geoTick() async {
    await widget.location.refresh();
    final alert = widget.location.analyzeForAlert();
    if (alert == null) return;
    if (alert.level == 'warn') {
      await widget.safety.addAlert(
        type: 'geo',
        messageRu: alert.messageRu,
        messageEn: alert.messageEn,
        severity: 'warn',
      );
      await widget.familyCloud.publishAlert(
        type: 'geo',
        messageRu: alert.messageRu,
        messageEn: alert.messageEn,
        severity: 'warn',
        locationUrl: widget.location.mapsUrl(),
      );
    }
  }

  Future<void> _onReminderFire(ReminderItem item) async {
    final ru = widget.settings.isRu;
    final place = item.placeLabel != null
        ? (ru ? ' (${item.placeLabel})' : ' (${item.placeLabel})')
        : '';
    final spoken = item.isMedicine
        ? (ru
            ? 'Пора принять «${item.title}»$place. '
                'Скажите «принял», когда выпьете, или «отключи напоминание». '
                'Я буду напоминать, пока не подтвердите.'
            : 'Time to take "${item.title}"$place. '
                'Say "I took it" when done, or "stop reminder". '
                'I will keep reminding until you confirm.')
        : (ru
            ? 'Напоминание: ${item.title}$place. '
                'Скажите «отключи напоминание», если больше не нужно.'
            : 'Reminder: ${item.title}$place. '
                'Say "stop reminder" if you no longer need it.');

    try {
      await HapticFeedback.heavyImpact();
    } catch (_) {}

    // Also surface a system notification if app is open but screen was off.
    try {
      await NotificationService.instance.showNow(
        reminderId: item.id,
        title: item.isMedicine
            ? (ru ? 'Лекарство: ${item.title}' : 'Medicine: ${item.title}')
            : (ru ? 'Напоминание' : 'Reminder'),
        body: spoken,
        highPriority: item.isMedicine,
      );
    } catch (_) {}

    final ctx = _navKey.currentContext;
    if (ctx != null && ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          content: Text(spoken, style: const TextStyle(fontSize: 16)),
          duration: const Duration(seconds: 8),
          backgroundColor: item.isMedicine
              ? const Color(0xFFC62828)
              : const Color(0xFF141418),
          action: SnackBarAction(
            label: ru ? 'Принял' : 'Took it',
            textColor: Colors.white,
            onPressed: () async {
              await widget.reminders.acknowledgeMedicine(item.id);
              await widget.health.logMedication(
                name: item.title,
                taken: true,
              );
              await widget.health.clearPendingMed();
              await widget.safety.addAlert(
                type: 'med_taken',
                messageRu: 'Лекарство принято: ${item.title}',
                messageEn: 'Medication taken: ${item.title}',
                severity: 'info',
              );
              await widget.familyCloud.publishAlert(
                type: 'med_taken',
                messageRu: 'Лекарство принято: ${item.title}',
                messageEn: 'Medication taken: ${item.title}',
                severity: 'info',
              );
            },
          ),
        ),
      );
    }

    try {
      await _voice.setLocale(ru ? 'ru_RU' : 'en_US');
      await _voice.speak(spoken, language: ru ? 'ru-RU' : 'en-US');
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _engine.stop();
    _geoTimer?.cancel();
    super.dispose();
  }

  void _finishOnboarding() {
    setState(() => _onboardingDone = true);
    // Permissions after first screens — user is more likely to allow.
    unawaited(NotificationService.instance.requestPermissions());
    unawaited(widget.reminderScheduler.rescheduleAll());
  }

  void _finishFamilySetup() {
    setState(() => _familySetupDone = true);
  }

  Widget _home() {
    if (!_onboardingDone) {
      return OnboardingScreen(
        memory: widget.memory,
        settings: widget.settings,
        safety: widget.safety,
        onFinished: _finishOnboarding,
      );
    }
    if (!_familySetupDone) {
      return FamilySetupScreen(
        pairing: widget.pairing,
        settings: widget.settings,
        familyCloud: widget.familyCloud,
        onFinished: _finishFamilySetup,
      );
    }
    return SeniorHomeScreen(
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
      familyCloud: widget.familyCloud,
      location: widget.location,
      wearable: widget.wearable,
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'Рядом',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE53935),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFFAFAFB),
        textTheme: const TextTheme(
          displayLarge: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w800,
            color: Color(0xFF141418),
          ),
          displayMedium: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            color: Color(0xFF141418),
          ),
          bodyLarge:
              TextStyle(fontSize: 18, height: 1.35, color: Color(0xFF141418)),
          bodyMedium:
              TextStyle(fontSize: 16, height: 1.35, color: Color(0xFF141418)),
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          elevation: 0,
          backgroundColor: Color(0xFFFAFAFB),
          foregroundColor: Color(0xFF141418),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 52),
            textStyle:
                const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      home: _home(),
    );
  }
}
