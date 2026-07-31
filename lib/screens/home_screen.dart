import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../models/chat_message.dart';
import '../models/document_item.dart';
import '../models/family_task.dart';
import '../l10n/app_strings.dart';
import '../services/agent_service.dart';
import '../services/caregiver_service.dart';
import '../services/device_pairing_service.dart';
import '../services/document_service.dart';
import '../services/family_cloud_service.dart';
import '../services/health_service.dart';
import '../services/location_service.dart';
import '../services/memory_service.dart';
import '../services/payment_service.dart';
import '../services/reminder_service.dart';
import '../services/safety_service.dart';
import '../services/settings_service.dart';
import '../services/smart_home_service.dart';
import '../services/sos_service.dart';
import '../services/task_service.dart';
import '../services/voice_service.dart';
import '../services/wearable_service.dart';
import 'caregiver_screen.dart';
import 'devices_screen.dart';
import 'smart_home_screen.dart';
import 'vault_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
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
    this.familyCloud,
    this.location,
    this.wearable,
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
  final FamilyCloudService? familyCloud;
  final LocationService? location;
  final WearableService? wearable;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final AgentService _agent;
  late final VoiceService _voice;
  late final CaregiverService _caregiver;
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];
  Timer? _wellnessTimer;

  bool _ready = false;
  bool _micAvailable = false;
  bool _voiceEnabled = true;
  /// Smart-speaker: when ON, ignore speech until wake word.
  /// Default OFF = continuous listen (hands-free, no "Talk" needed).
  bool _speakerMode = false;
  bool _awake = true;
  DateTime? _awakeUntil;
  bool _listening = false;
  bool _busy = false;
  DateTime? _busySince;
  bool _sosActive = false;
  String _partial = '';
  late AgentLocale _locale;
  Timer? _listenWatchdog;
  /// Serialize turns so two voice finals cannot nest.
  bool _turnRunning = false;

  AppStrings get s => AppStrings.ofLang(widget.settings.languageCode);

  @override
  void initState() {
    super.initState();
    _locale = widget.settings.isRu ? AgentLocale.ru : AgentLocale.en;
    _voice = VoiceService(settings: widget.settings);
    final sos = SosService(
      widget.safety,
      onCloudSos: widget.familyCloud == null
          ? null
          : ({
              required String messageRu,
              required String messageEn,
              String? locationUrl,
            }) async {
              return widget.familyCloud!.publishSos(
                messageRu: messageRu,
                messageEn: messageEn,
                locationUrl: locationUrl,
              );
            },
    );
    _agent = AgentService(
      memory: widget.memory,
      tasks: widget.tasks,
      documents: widget.documents,
      reminders: widget.reminders,
      payments: widget.payments,
      settings: widget.settings,
      health: widget.health,
      safety: widget.safety,
      location: widget.location,
      wearable: widget.wearable,
      familyCloud: widget.familyCloud,
      sos: sos,
    );
    widget.familyCloud?.startPolling();
    _caregiver = CaregiverService(
      safety: widget.safety,
      health: widget.health,
      memory: widget.memory,
      tasks: widget.tasks,
      reminders: widget.reminders,
    );
    _bootstrap();
    _wellnessTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      unawaited(_checkWellness());
    });
    // Unstick mic/busy if something hangs after TTS or a folder sheet.
    _listenWatchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_ready || !_voiceEnabled || !_micAvailable) return;
      // Stuck busy > ~25s (watchdog fires every 5s; clear after 5 ticks stored)
      if (_busy &&
          _busySince != null &&
          DateTime.now().difference(_busySince!) > const Duration(seconds: 25)) {
        setState(() {
          _busy = false;
          _listening = false;
        });
        unawaited(_voice.recoverAfterAudio());
        unawaited(_ensureListening(force: true));
        return;
      }
      if (_busy || _voice.isSpeaking) return;
      if (!_voice.isListening) {
        if (_listening) {
          setState(() => _listening = false);
        }
        unawaited(_ensureListening(force: true));
      }
    });
  }

  Future<void> _bootstrap() async {
    final ok = await _voice.init();
    await _voice.setLocale(_locale == AgentLocale.ru ? 'ru_RU' : 'en_US');
    if (!mounted) return;

    setState(() {
      _ready = true;
      _micAvailable = ok;
      _voiceEnabled = ok;
    });

    final name = widget.memory.userName;
    final aiOn = widget.settings.hasApiKey;
    final offlineVoice = widget.settings.useOfflineTts;
    final greetName = name != null ? ', $name' : '';
    final welcome = _locale == AgentLocale.ru
        ? (aiOn
            ? 'Здравствуйте$greetName. Я «Рядом». Говорите со мной как с близким. '
                'Могу напомнить про таблетки, записать давление, помочь с делами. '
                'Большая красная кнопка — SOS. Скажите «мне нужна помощь», если страшно. '
                '${offlineVoice ? 'Голос офлайн — без оплаты ElevenLabs. ' : 'Голос ElevenLabs. '}'
                'Это не замена врачу. Чем помочь?'
            : 'Здравствуйте$greetName. Я «Рядом». Нет сети — напоминания и SOS всё равно работают. '
                'SOS, лекарства и напоминания работают и офлайн.')
        : (aiOn
            ? 'Hello$greetName. I am Near. Talk to me like family. '
                'I can remind about meds, log blood pressure, and help with tasks. '
                'Big red button is SOS. Say "I need help" anytime. '
                '${offlineVoice ? 'Offline voice is on (no ElevenLabs fee). ' : 'ElevenLabs voice is on. '}'
                'Not a substitute for a doctor. How can I help?'
            : 'Hello$greetName. I am Near. Offline — reminders and SOS still work. '
                'SOS, meds and reminders still work offline.');

    // Chrome blocks speech without a user gesture — speak after first tap/type.
    final autoSpeak = !kIsWeb;
    // After open, stay "awake" a few minutes so first chat needs no wake word.
    _stayAwake(const Duration(minutes: 3));
    await _addAgentMessage(welcome, speak: autoSpeak);
    await widget.memory.onAgentMessage(welcome);
    if (kIsWeb && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _locale == AgentLocale.ru
                ? 'Напишите или нажмите микрофон — голос включится. '
                    'Для ElevenLabs откройте 🔑.'
                : 'Type or tap mic to enable voice. '
                    'Open 🔑 for ElevenLabs.',
          ),
          duration: const Duration(seconds: 4),
        ),
      );
    }
    // Continuous hands-free listen (no "Talk" needed when speaker mode OFF).
    _voiceEnabled = true;
    unawaited(_ensureListening(force: true));
    // Second kick: Android often needs a delayed re-listen after first TTS.
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted && _voiceEnabled && !_busy && !_turnRunning) {
        unawaited(_ensureListening(force: true));
      }
    });
  }

  @override
  void dispose() {
    _wellnessTimer?.cancel();
    _listenWatchdog?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    _voice.dispose();
    widget.documents.dispose();
    super.dispose();
  }

  Future<void> _checkWellness() async {
    if (!mounted || _busy) return;
    final reply = await _agent.wellnessCheckIfNeeded(locale: _locale);
    if (reply == null || !mounted) return;
    await _addAgentMessage(reply.spoken, speak: true);
  }

  void _addUserMessage(String text) {
    setState(() {
      _messages.add(
        ChatMessage(
          text: text,
          sender: MessageSender.user,
          timestamp: DateTime.now(),
        ),
      );
    });
    _scrollToEnd();
  }

  Future<void> _addAgentMessage(String text, {bool speak = false}) async {
    setState(() {
      _messages.add(
        ChatMessage(
          text: text,
          sender: MessageSender.agent,
          timestamp: DateTime.now(),
        ),
      );
    });
    _scrollToEnd();
    if (speak) {
      await _voice.speak(
        text,
        language: _locale == AgentLocale.ru ? 'ru-RU' : 'en-US',
      );
      // Explain why Care library voice became free Bella (one clear reason).
      if (mounted &&
          _voice.lastElevenFallback &&
          (_voice.lastElevenPrimaryError ?? '')
              .toLowerCase()
              .contains('paid_plan')) {
        final isRu = _locale == AgentLocale.ru;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isRu
                  ? 'Голос «Забота» (library) закрыт: аккаунт ElevenLabs Free. '
                      'Сейчас Bella. Нужен платный план на ТОМ же аккаунте, '
                      'где ключ sk_… → elevenlabs.io/app/subscription'
                  : 'Care library voice locked (Free plan). Using Bella. '
                      'Upgrade the account that owns this API key.',
              style: const TextStyle(fontSize: 14),
            ),
            duration: const Duration(seconds: 8),
            backgroundColor: const Color(0xFF6A1B9A),
          ),
        );
      }
      if (mounted) setState(() {}); // refresh voice status line
      // Restart mic only after TTS fully released the audio session.
      // Mic restart is owned by _handleUserText finally — avoid double races.
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent + 80,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _ensureListening({bool force = false}) async {
    if (!mounted || !_ready || !_voiceEnabled || !_micAvailable) return;
    if ((_busy || _turnRunning) && !force) return;
    if (_voice.isSpeaking) return;

    if (force || _listening || _voice.isListening) {
      try {
        await _voice.stopListening();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _listening = false;
          _partial = '';
        });
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    if (!mounted || _busy || _turnRunning || _voice.isSpeaking) return;
    if (_voice.isListening) {
      if (mounted) setState(() => _listening = true);
      return;
    }

    if (mounted) {
      setState(() {
        _listening = true;
        _partial = '';
      });
    }

    try {
      await _voice.startListening(
        localeId: widget.settings.speechLocaleId,
        onPartial: (text) {
          if (!mounted) return;
          setState(() => _partial = text);
          if (_speakerMode && !_isAwake) {
            for (final re in _wakePatterns) {
              if (re.hasMatch(text)) {
                _stayAwake();
                break;
              }
            }
          }
        },
        onFinal: (text) {
          // Never await here — long async work breaks Android STT after 1–2 turns.
          if (!mounted) return;
          setState(() {
            _listening = false;
            _partial = '';
          });
          unawaited(_handleUserText(text, fromVoice: true));
        },
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' ||
              status == 'notListening' ||
              status == 'unavailable' ||
              status == 'microphone_denied' ||
              status == 'doneNoResult') {
            setState(() => _listening = false);
          }
          if ((status == 'done' || status == 'doneNoResult' || status == 'notListening') &&
              _voiceEnabled &&
              !_busy &&
              !_turnRunning &&
              mounted) {
            Future<void>.delayed(const Duration(milliseconds: 600), () {
              if (mounted &&
                  !_busy &&
                  !_turnRunning &&
                  !_voice.isSpeaking &&
                  !_voice.isListening) {
                unawaited(_ensureListening(force: true));
              }
            });
          }
          if (status == 'microphone_denied' || status == 'unavailable') {
            setState(() {
              _listening = false;
            });
            // Try recover once instead of permanently killing mic
            unawaited(() async {
              final ok = await _voice.recoverAfterAudio();
              if (mounted && ok) {
                setState(() {
                  _micAvailable = true;
                  _voiceEnabled = true;
                });
                unawaited(_ensureListening(force: true));
              }
            }());
          }
        },
      );
    } catch (_) {
      if (mounted) setState(() => _listening = false);
      Future<void>.delayed(const Duration(seconds: 1), () {
        if (mounted && !_busy) unawaited(_ensureListening(force: true));
      });
    }
  }

  bool _looksLikeSmartHome(String text) {
    final t = text.toLowerCase();
    return t.contains('light') ||
        t.contains('lamp') ||
        t.contains('thermostat') ||
        t.contains('temp') ||
        t.contains('lock') ||
        t.contains('unlock') ||
        t.contains('plug') ||
        t.contains('smart home') ||
        t.contains('свет') ||
        t.contains('термостат') ||
        t.contains('замок') ||
        t.contains('luz') ||
        t.contains('termostato') ||
        t.contains('cerradura') ||
        t.contains('turn on') ||
        t.contains('turn off') ||
        t.contains('encender') ||
        t.contains('apagar');
  }

  static final _wakePatterns = <RegExp>[
    RegExp(r'\bрядом\b', caseSensitive: false),
    RegExp(r'\bnear\b', caseSensitive: false),
    RegExp(r'заботлив', caseSensitive: false),
    // Legacy CareAgent wake (still works after rename)
    RegExp(r'\bcare\s*agent\b', caseSensitive: false),
    RegExp(r'\bcareagent\b', caseSensitive: false),
    RegExp(r'кэр\s*эйджент|кир\s*эйджент|кээр\s*агент', caseSensitive: false),
    RegExp(r'кэрагент|керагент|карагент|кирайджент|кэрайджент', caseSensitive: false),
    RegExp(r'\bhey\s+care\b', caseSensitive: false),
    RegExp(r'окей\s+забот', caseSensitive: false),
    RegExp(r'слушай\s+меня', caseSensitive: false),
  ];

  bool get _isAwake {
    if (!_speakerMode) return true;
    if (!_awake) return false;
    if (_awakeUntil == null) return true;
    return DateTime.now().isBefore(_awakeUntil!);
  }

  void _stayAwake([Duration d = const Duration(minutes: 4)]) {
    _awake = true;
    _awakeUntil = DateTime.now().add(d);
  }

  /// Wake filter for **voice only**. Typed text always passes.
  String? _applyWakeFilter(String raw, {required bool fromVoice}) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (!fromVoice || !_speakerMode) {
      _stayAwake();
      return text;
    }
    if (_isAwake) {
      _stayAwake();
      return text;
    }
    for (final re in _wakePatterns) {
      final m = re.firstMatch(text);
      if (m != null) {
        _stayAwake();
        var rest = text.replaceFirst(re, '').trim();
        rest = rest.replaceFirst(RegExp(r'^[,.:;\-–—]\s*'), '');
        return rest;
      }
    }
    return null; // background speech ignored
  }

  Future<void> _handleUserText(
    String raw, {
    bool fromVoice = false,
  }) async {
    final filtered = _applyWakeFilter(raw, fromVoice: fromVoice);
    if (filtered == null) {
      // Voice ignored (no wake) — keep mic open for "CareAgent …"
      if (mounted && _voiceEnabled) {
        unawaited(_ensureListening(force: true));
      }
      return;
    }
    if (filtered.isEmpty) {
      // Wake-only: silent — no "Слушаю" chime (users found it irritating).
      if (_turnRunning) return;
      _stayAwake();
      if (mounted) {
        setState(() {
          _busy = false;
          _listening = false;
          _partial = '';
        });
      }
      try {
        await HapticFeedback.selectionClick();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (mounted && _voiceEnabled) {
        unawaited(_ensureListening(force: true));
      }
      return;
    }

    final text = filtered;
    if (text.isEmpty) return;

    // Serialize turns; typed text can force-clear a stuck turn.
    if (_turnRunning) {
      if (!fromVoice) {
        _turnRunning = false;
        _busy = false;
      } else {
        return;
      }
    }

    _turnRunning = true;
    _busySince = DateTime.now();
    if (mounted) {
      setState(() {
        _busy = true;
        _partial = '';
        _listening = false;
      });
    }
    try {
      await _voice.stopListening();
    } catch (_) {}

    try {
      _addUserMessage(text);

      if (_looksLikeSmartHome(text)) {
        final isRu = _locale == AgentLocale.ru;
        await _addAgentMessage(
          isRu
              ? 'Умный дом в «Рядом» не подключён — фокус на SOS, лекарствах и семье. Скажите «напомни…» или нажмите SOS.'
              : 'Smart home is not part of Near — we focus on SOS, meds, and family. Say "remind me…" or press SOS.',
          speak: true,
        );
        return;
      }

      final reply = await _agent.reply(text).timeout(
            const Duration(seconds: 30),
            onTimeout: () => AgentReply(
              locale: _locale,
              spoken: _locale == AgentLocale.ru
                  ? 'Сеть отвечает долго. Повторите коротко или напишите.'
                  : 'Network is slow. Try a shorter request or type.',
            ),
          );
      if (!mounted) return;
      _locale = reply.locale;
      await _voice.setLocale(widget.settings.speechLocaleId);

      if (reply.isSos) {
        setState(() => _sosActive = true);
        HapticFeedback.heavyImpact();
      }

      // Show text first, free UI, then speak — so chat never looks frozen.
      if (mounted) {
        setState(() {
          _messages.add(
            ChatMessage(
              text: reply.spoken,
              sender: MessageSender.agent,
              timestamp: DateTime.now(),
            ),
          );
          _busy = false;
        });
        _scrollToEnd();
      }

      try {
        await _voice.speak(
          reply.spoken,
          language: _locale == AgentLocale.ru ? 'ru-RU' : 'en-US',
        );
      } catch (_) {}
      if (mounted) {
        setState(() {});
        if (_voice.lastSpeakSilent ||
            _voice.engineLabel == 'elevenlabs-fail' ||
            _voice.engineLabel == 'offline-fail') {
          final isRu = _locale == AgentLocale.ru;
          final offline = widget.settings.useOfflineTts;
          final detail = _voice.lastElevenPlayError ??
              _voice.lastElevenPrimaryError ??
              '';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                offline
                    ? (isRu
                        ? 'Офлайн-голос не сработал. Настройки Android → '
                            'Язык → Синтез речи → скачайте «Русский». '
                            'Громкость — медиа.'
                        : 'Offline TTS failed. Install Russian voice pack in '
                            'Android Settings → Language → Text-to-speech.')
                    : (isRu
                        ? 'Нет голоса ElevenLabs. Громкость медиа + ключ/баланс elevenlabs.io'
                            '${detail.isNotEmpty ? '\n$detail' : ''}'
                        : 'ElevenLabs silent. Check media volume and billing.'
                            '${detail.isNotEmpty ? '\n$detail' : ''}'),
                style: const TextStyle(fontSize: 13),
              ),
              duration: const Duration(seconds: 7),
              backgroundColor: const Color(0xFFC62828),
            ),
          );
        }
      }

      final action = reply.action;
      if (action != AgentAction.none) {
        unawaited(_runAction(action));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages.add(
            ChatMessage(
              text: _locale == AgentLocale.ru
                  ? 'Сбой. Нажмите микрофон или напишите ещё раз.'
                  : 'Error. Tap mic or type again.',
              sender: MessageSender.agent,
              timestamp: DateTime.now(),
            ),
          );
        });
      }
    } finally {
      _turnRunning = false;
      _busySince = null;
      if (mounted) {
        setState(() {
          _busy = false;
          _listening = false;
        });
      }
      // Light STT recover + quick re-listen (continuous hands-free).
      try {
        await _voice.recoverAfterAudio(full: false);
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (mounted && _voiceEnabled && _micAvailable) {
        unawaited(_ensureListening(force: true));
      }
    }
  }

  Future<void> _runAction(AgentAction action) async {
    switch (action) {
      case AgentAction.showTasks:
        await _openTasksSheet();
        return;
      case AgentAction.showDocuments:
        await _openDocumentsSheet();
        return;
      case AgentAction.showReminders:
        await _openRemindersSheet();
        return;
      case AgentAction.showCard:
        // Card demo removed from sellable product.
        break;
        return;
      case AgentAction.pickDocument:
        await _pickDocument();
        return;
      case AgentAction.sos:
        await _showSosDialog();
        return;
      case AgentAction.showCaregiver:
        await _openCaregiver();
        return;
      case AgentAction.showHealth:
        await _openHealthSheet();
        return;
      case AgentAction.showVault:
        await _openVault();
        return;
      case AgentAction.none:
        return;
    }
  }

  Future<void> _openVault({int? folder}) async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VaultScreen(
          reminders: widget.reminders,
          tasks: widget.tasks,
          documents: widget.documents,
          settings: widget.settings,
          initialFolder: folder,
        ),
      ),
    );
  }

  Future<void> _openCaregiver() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CaregiverScreen(
          caregiver: _caregiver,
          safety: widget.safety,
          health: widget.health,
          tasks: widget.tasks,
          isRu: _locale == AgentLocale.ru,
        ),
      ),
    );
  }

  Future<void> _openHealthSheet() async {
    if (!mounted) return;
    final isRu = _locale == AgentLocale.ru;
    final report = widget.health.doctorReport(ru: isRu);
    final vitals = widget.health.vitalsBrief(ru: isRu);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isRu ? 'Здоровье' : 'Health',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 12),
              Text(vitals, style: const TextStyle(fontSize: 16, height: 1.4)),
              const SizedBox(height: 16),
              Text(report, style: const TextStyle(fontSize: 16, height: 1.4)),
              const SizedBox(height: 12),
              Text(
                isRu
                    ? 'Не заменяет врача. При ухудшении — к специалисту или 112.'
                    : 'Not a substitute for a doctor. If worse — see a professional or emergency services.',
                style: TextStyle(
                  color: Colors.black.withValues(alpha: 0.55),
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _onSend() async {
    final text = _inputController.text;
    _inputController.clear();
    // Keyboard must always work — never blocked by wake word / stuck busy
    await _handleUserText(text, fromVoice: false);
  }

  Future<void> _toggleVoiceEnabled() async {
    if (!_micAvailable) return;
    final next = !_voiceEnabled;
    setState(() => _voiceEnabled = next);
    if (!next) {
      await _voice.stopListening();
      setState(() {
        _listening = false;
        _partial = '';
      });
    } else if (!_busy) {
      unawaited(_ensureListening());
    }
  }

  Future<void> _onSos() async {
    if (_busy) return;
    HapticFeedback.vibrate();
    setState(() {
      _sosActive = true;
      _busy = true;
      _listening = false;
    });
    await _voice.stopListening();

    final reply = await _agent.sosPressed(locale: _locale);
    await _addAgentMessage(reply.spoken, speak: true);
    if (!mounted) return;
    setState(() => _busy = false);
    await _showSosDialog();
    if (mounted && _voiceEnabled) unawaited(_ensureListening());
  }

  Future<void> _showSosDialog() async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('SOS'),
        content: Text(
          _locale == AgentLocale.ru
              ? 'Режим тревоги активен.\n\n'
                  '• SMS само не уходит — если открылось «Сообщения», нажмите Отправить.\n'
                  '• Семья (код) получает сигнал в приложении при интернете.\n'
                  '• При реальной опасности наберите 112.'
              : 'Alert mode is active.\n\n'
                  '• SMS is not auto-sent — tap Send if Messages opened.\n'
                  '• Family code devices get an in-app alert online.\n'
                  '• In a real emergency call local services.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              setState(() => _sosActive = false);
            },
            child: Text(
              _locale == AgentLocale.ru ? 'Снять тревогу' : 'Dismiss',
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDocument() async {
    final isRu = _locale == AgentLocale.ru;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(s.gallery),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(s.camera),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    setState(() => _busy = true);
    await _voice.stopListening();

    try {
      final doc = await widget.documents.pickAndAnalyze(
        source: source,
        ru: isRu,
      );
      if (!mounted) return;
      if (doc == null) {
        await _addAgentMessage(
          isRu ? 'Загрузка отменена.' : 'Upload cancelled.',
          speak: true,
        );
      } else {
        final spoken = isRu
            ? 'Сохранил [${doc.kindLabel(true)}] «${doc.title}». ${doc.summary}'
            : 'Saved [${doc.kindLabel(false)}] "${doc.title}". ${doc.summary}';
        await _addAgentMessage(spoken, speak: true);
        await _openDocumentsSheet();
      }
    } catch (e) {
      if (mounted) {
        await _addAgentMessage(
          isRu ? 'Не удалось загрузить документ.' : 'Could not upload document.',
          speak: true,
        );
      }
    }

    if (mounted) {
      setState(() => _busy = false);
      if (_voiceEnabled) unawaited(_ensureListening());
    }
  }

  Future<void> _openCardSheet() async {
    if (!mounted) return;
    final isRu = _locale == AgentLocale.ru;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            final p = widget.payments;
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    s.virtualCard,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1B1B1F), Color(0xFF3A3A42)],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isRu ? 'ДЕМО · БЕЗ РЕАЛЬНОГО API' : 'DEMO · NO REAL API',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 12,
                            letterSpacing: 1,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '**** **** **** ${p.cardLast4}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 2,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          p.holder,
                          style: const TextStyle(fontSize: 16, color: Colors.white70),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${s.balance}: ${p.balance.toStringAsFixed(0)} ${p.currency}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () async {
                      final r = await widget.payments.pay(
                        amount: 100,
                        description: isRu ? 'Тестовая оплата' : 'Test payment',
                      );
                      if (!ctx.mounted) return;
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text(r.message(isRu))),
                      );
                      setModal(() {});
                      if (mounted) setState(() {});
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFE53935),
                      minimumSize: const Size.fromHeight(48),
                    ),
                    child: Text(s.payStub),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () async {
                      await widget.payments.topUp(500);
                      setModal(() {});
                      setState(() {});
                    },
                    child: Text(
                      isRu ? 'Пополнить +500 (демо)' : 'Top up +500 (demo)',
                    ),
                  ),
                  if (p.transactions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(
                      isRu ? 'Последние операции' : 'Recent transactions',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    ...p.transactions.take(5).map((tx) {
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${tx['description']}'),
                        trailing: Text(
                          '-${(tx['amount'] as num).toStringAsFixed(0)}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openTasksSheet() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            final items = widget.tasks.all;
            final isRu = _locale == AgentLocale.ru;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.55,
              minChildSize: 0.35,
              maxChildSize: 0.9,
              builder: (_, scroll) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                      child: Row(
                        children: [
                          Text(
                            isRu ? 'Задачи семьи' : 'Family tasks',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () async {
                              final created = await _promptNewTask();
                              if (created != null) setModal(() {});
                            },
                            icon: const Icon(Icons.add_rounded),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? Center(
                              child: Text(
                                isRu ? 'Пока пусто' : 'Empty',
                                style: TextStyle(
                                  fontSize: 16,
                                  color: Colors.black.withValues(alpha: 0.35),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: scroll,
                              itemCount: items.length,
                              itemBuilder: (_, i) {
                                final t = items[i];
                                return CheckboxListTile(
                                  value: t.done,
                                  onChanged: (_) async {
                                    await widget.tasks.toggleDone(t.id);
                                    setModal(() {});
                                    setState(() {});
                                  },
                                  title: Text(
                                    t.title,
                                    style: TextStyle(
                                      fontSize: 16,
                                      decoration: t.done
                                          ? TextDecoration.lineThrough
                                          : null,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(t.assignee),
                                  secondary: IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      await widget.tasks.remove(t.id);
                                      setModal(() {});
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<FamilyTask?> _promptNewTask() async {
    final titleCtrl = TextEditingController();
    var assignee = widget.memory.preferredAssignee();
    final isRu = _locale == AgentLocale.ru;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isRu ? 'Новая задача' : 'New task'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              autofocus: true,
              decoration: InputDecoration(
                hintText: isRu ? 'Что сделать?' : 'What to do?',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: assignee,
              items: TaskService.familyMembers
                  .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                  .toList(),
              onChanged: (v) {
                if (v != null) assignee = v;
              },
              decoration: InputDecoration(
                labelText: isRu ? 'Кто' : 'Assignee',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(isRu ? 'Отмена' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isRu ? 'Добавить' : 'Add'),
          ),
        ],
      ),
    );

    if (ok != true || titleCtrl.text.trim().isEmpty) return null;
    final task = await widget.tasks.add(
      title: titleCtrl.text.trim(),
      assignee: assignee,
    );
    await widget.memory.learnPreferredAssignee(assignee);
    return task;
  }

  Future<void> _openRemindersSheet() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            final items = widget.reminders.all;
            final isRu = _locale == AgentLocale.ru;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.5,
              minChildSize: 0.35,
              maxChildSize: 0.9,
              builder: (_, scroll) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          isRu ? 'Напоминания' : 'Reminders',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: items.isEmpty
                          ? Center(
                              child: Text(
                                isRu ? 'Пока пусто' : 'Empty',
                                style: TextStyle(
                                  fontSize: 16,
                                  color: Colors.black.withValues(alpha: 0.35),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: scroll,
                              itemCount: items.length,
                              itemBuilder: (_, i) {
                                final r = items[i];
                                return CheckboxListTile(
                                  value: r.done,
                                  onChanged: (_) async {
                                    await widget.reminders.toggle(r.id);
                                    setModal(() {});
                                  },
                                  title: Text(
                                    r.title,
                                    style: TextStyle(
                                      fontSize: 16,
                                      decoration: r.done
                                          ? TextDecoration.lineThrough
                                          : null,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    [
                                      r.forWhom,
                                      if (r.timeLabel != null) r.timeLabel!,
                                      if (r.isMedicine)
                                        (isRu ? 'лекарство' : 'medicine'),
                                    ].join(' · '),
                                  ),
                                  secondary: IconButton(
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      await widget.reminders.remove(r.id);
                                      setModal(() {});
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _openDocumentsSheet() async {
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModal) {
            final docs = widget.documents.all;
            final isRu = _locale == AgentLocale.ru;
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.55,
              minChildSize: 0.35,
              maxChildSize: 0.9,
              builder: (_, scroll) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
                      child: Row(
                        children: [
                          Text(
                            isRu ? 'Документы' : 'Documents',
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _pickDocument();
                            },
                            icon: const Icon(Icons.add_a_photo_outlined),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: docs.isEmpty
                          ? Center(
                              child: Text(
                                isRu ? 'Пока пусто' : 'Empty',
                                style: TextStyle(
                                  fontSize: 16,
                                  color: Colors.black.withValues(alpha: 0.35),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: scroll,
                              itemCount: docs.length,
                              itemBuilder: (_, i) {
                                final d = docs[i];
                                return ListTile(
                                  leading: _DocThumb(path: d.imagePath),
                                  title: Text(
                                    '[${d.kindLabel(isRu)}] ${d.title}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  subtitle: Text(
                                    d.summary.isEmpty
                                        ? (isRu ? 'Без текста' : 'No text')
                                        : d.summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () => _showDocDetail(d),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: () async {
                                          await widget.documents.remove(d.id);
                                          setModal(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _showDocDetail(DocumentItem d) async {
    final isRu = _locale == AgentLocale.ru;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(d.title),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (File(d.imagePath).existsSync())
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.file(File(d.imagePath), fit: BoxFit.cover),
                ),
              const SizedBox(height: 12),
              Text(
                isRu ? 'Распознанный текст' : 'Recognized text',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                d.recognizedText.isEmpty
                    ? (isRu ? 'Пусто' : 'Empty')
                    : d.recognizedText,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(isRu ? 'Закрыть' : 'Close'),
          ),
        ],
      ),
    );
  }

  void _toggleLanguage() {
    // Cycle US-first languages: en → es → ru → en
    final order = ['en', 'es', 'ru'];
    final i = order.indexOf(widget.settings.languageCode);
    final next = order[(i < 0 ? 0 : i + 1) % order.length];
    widget.settings.setLanguageCode(next);
    setState(() {
      _locale = next == 'ru' ? AgentLocale.ru : AgentLocale.en;
    });
    _voice.setLocale(widget.settings.speechLocaleId);
    if (_voiceEnabled && !_busy) {
      unawaited(() async {
        await _voice.stopListening();
        setState(() => _listening = false);
        await _ensureListening();
      }());
    }
  }

  void _openDevices() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DevicesScreen(
          pairing: widget.pairing,
          settings: widget.settings,
          familyCloud: widget.familyCloud,
        ),
      ),
    );
  }

  void _openSmartHome() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SmartHomeScreen(
          smartHome: widget.smartHome,
          settings: widget.settings,
        ),
      ),
    );
  }

  String _statusLine(bool isRu) {
    final ai = widget.settings.hasApiKey
        ? (isRu ? 'Grok вкл' : 'Grok on')
        : (isRu ? 'Grok выкл' : 'Grok off');
    final voice = switch (_voice.engineLabel) {
      'offline' => isRu ? 'офлайн (телефон)' : 'offline (device)',
      'offline-web' => isRu ? 'офлайн (браузер)' : 'offline (browser)',
      'offline-fail' => isRu ? 'офлайн сбой' : 'offline fail',
      'elevenlabs-care' =>
        isRu ? 'ElevenLabs Забота' : 'ElevenLabs Care',
      'elevenlabs-bella' => isRu ? 'ElevenLabs Bella' : 'ElevenLabs Bella',
      'elevenlabs' => isRu ? 'ElevenLabs' : 'ElevenLabs',
      'elevenlabs-fail' => isRu ? 'ElevenLabs ошибка' : 'ElevenLabs fail',
      'web-speech' || 'chrome-neural' => isRu ? 'браузер TTS' : 'browser TTS',
      'system' => isRu ? 'системный TTS' : 'system TTS',
      _ => _voice.statusLine(isRu: isRu),
    };
    final vid = _voice.lastElevenVoiceId;
    final vidShort = (vid != null && vid.length >= 6)
        ? ' · id …${vid.substring(vid.length - 6)}'
        : '';
    return '$ai · $voice$vidShort';
  }

  Future<void> _openApiKeyDialog() async {
    final isRu = _locale == AgentLocale.ru;
    final controller = TextEditingController(text: widget.settings.storedApiKey);
    final modelController =
        TextEditingController(text: widget.settings.grokModel);
    final elevenController =
        TextEditingController(text: widget.settings.storedElevenLabsKey);
    final nameController =
        TextEditingController(text: widget.memory.userName ?? '');
    var voicePreset = widget.settings.elevenVoicePreset;
    if (!const ['care', 'rachel', 'adam', 'bella', 'antoni']
        .contains(voicePreset)) {
      voicePreset = 'care';
    }
    var ttsEngine = widget.settings.ttsEngine;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(isRu ? 'ИИ, голос и имя' : 'AI, voice & name'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isRu ? 'Как к вам обращаться' : 'Your name',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: nameController,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: isRu ? 'Имя' : 'Name',
                    border: const OutlineInputBorder(),
                    hintText: isRu ? 'Например: Анна' : 'e.g. Anna',
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isRu
                      ? 'Или голосом: «зови меня Анна» / «меня зовут Анна»'
                      : 'Or say: "call me Anna" / "my name is Anna"',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black.withValues(alpha: 0.55),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  isRu ? 'Grok (xAI) — умные ответы' : 'Grok (xAI) — smart replies',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: controller,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'XAI_API_KEY',
                    border: OutlineInputBorder(),
                    hintText: 'xai-...',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: modelController,
                  decoration: InputDecoration(
                    labelText: isRu ? 'Модель Grok' : 'Grok model',
                    border: const OutlineInputBorder(),
                    hintText: 'grok-4.5',
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  isRu ? 'Движок голоса' : 'Voice engine',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: ttsEngine,
                  decoration: InputDecoration(
                    labelText: isRu ? 'Режим озвучки' : 'TTS mode',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'offline',
                      child: Text(
                        isRu
                            ? 'Офлайн (телефон, без оплаты)'
                            : 'Offline (device, free)',
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'elevenlabs',
                      child: Text(
                        isRu
                            ? 'ElevenLabs (облако, платно)'
                            : 'ElevenLabs (cloud, paid)',
                      ),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setModal(() => ttsEngine = v);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  isRu
                      ? 'Офлайн: голос Android (установите «Русский» в Настройки → Язык → Синтез речи). '
                          'Баланс ElevenLabs не нужен.'
                      : 'Offline uses Android TTS. Install language pack in system settings.',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black.withValues(alpha: 0.55),
                  ),
                ),
                if (ttsEngine == 'elevenlabs') ...[
                  const SizedBox(height: 16),
                  Text(
                    isRu
                        ? 'ElevenLabs — облачный голос'
                        : 'ElevenLabs — cloud voice',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isRu
                        ? 'Ключ: elevenlabs.io → Profile → API Key (нужен баланс)'
                        : 'Key: elevenlabs.io → API Key (billing required)',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.black.withValues(alpha: 0.55),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: elevenController,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'ELEVENLABS_API_KEY',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    // ignore: deprecated_member_use
                    value: voicePreset,
                    decoration: InputDecoration(
                      labelText: isRu ? 'Голос ElevenLabs' : 'ElevenLabs voice',
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: 'care',
                        child: Text(
                          isRu ? 'Забота (основной)' : 'Care (primary)',
                        ),
                      ),
                      DropdownMenuItem(
                        value: 'rachel',
                        child: const Text('Rachel'),
                      ),
                      DropdownMenuItem(
                        value: 'adam',
                        child: Text(isRu ? 'Adam (муж.)' : 'Adam'),
                      ),
                      DropdownMenuItem(
                        value: 'bella',
                        child: const Text('Bella'),
                      ),
                      DropdownMenuItem(
                        value: 'antoni',
                        child: const Text('Antoni'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setModal(() => voicePreset = v);
                    },
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(s.cancel),
            ),
            FilledButton(
              onPressed: () async {
                final n = nameController.text.trim();
                if (n.isNotEmpty) {
                  await widget.memory.setUserName(n);
                }
                await widget.settings.setApiKey(controller.text);
                await widget.settings.setGrokModel(modelController.text);
                await widget.settings.setTtsEngine(ttsEngine);
                await widget.settings.setElevenLabsApiKey(elevenController.text);
                await widget.settings.setElevenVoicePreset(voicePreset);
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: Text(s.done),
            ),
          ],
        ),
      ),
    );

    controller.dispose();
    modelController.dispose();
    elevenController.dispose();
    nameController.dispose();

    if (saved == true && mounted) {
      setState(() {});
      final grok = widget.settings.hasApiKey;
      final nm = widget.memory.userName;
      final offline = widget.settings.useOfflineTts;
      await _addAgentMessage(
        isRu
            ? 'Готово.${nm != null ? ' Имя: $nm.' : ''} '
                'Grok: ${grok ? 'вкл' : 'выкл'}. '
                'Голос: ${offline ? 'офлайн (телефон, без оплаты)' : 'ElevenLabs (${widget.settings.elevenVoicePreset})'}.'
            : 'Saved.${nm != null ? ' Name: $nm.' : ''} '
                'Grok: ${grok ? 'on' : 'off'}. '
                'Voice: ${offline ? 'offline (device, free)' : 'ElevenLabs (${widget.settings.elevenVoicePreset})'}.',
        speak: true,
      );
    }
  }

  void _onToolbarAction(String id) {
    switch (id) {
      case 'vault':
        // Folders/vault not in primary sales surface.
        break;
        return;
      case 'tasks':
        unawaited(_openTasksSheet());
        return;
      case 'reminders':
        unawaited(_openRemindersSheet());
        return;
      case 'documents':
        unawaited(_openDocumentsSheet());
        return;
      case 'card':
        break;
        return;
      case 'scan':
        if (!_busy) unawaited(_pickDocument());
        return;
      case 'health':
        unawaited(_openHealthSheet());
        return;
      case 'caregiver':
        unawaited(_openCaregiver());
        return;
      case 'devices':
        _openDevices();
        return;
      case 'smart_home':
        break;
        return;
      case 'speaker':
        setState(() {
          _speakerMode = !_speakerMode;
          _busy = false;
          _turnRunning = false;
          if (_speakerMode) {
            // Stay awake a bit after toggle so user can try immediately
            _stayAwake(const Duration(seconds: 20));
          } else {
            _stayAwake(const Duration(hours: 12));
          }
        });
        unawaited(() async {
          await _addAgentMessage(
            _locale == AgentLocale.ru
                ? (_speakerMode
                    ? 'Режим колонки. Скажите «Рядом» или «Заботливый», '
                        'потом просьбу. Или нажмите «Говорить».'
                    : 'Колонка выкл — слушаю всё. Кнопка «Говорить» всегда работает.')
                : (_speakerMode
                    ? 'Speaker mode. Say "Near", then your request. Or tap Talk.'
                    : 'Speaker off — always listening. Talk button always works.'),
            speak: true,
          );
          try {
            await _voice.recoverAfterAudio();
          } catch (_) {}
          if (mounted) unawaited(_ensureListening(force: true));
        }());
        return;
      case 'api':
        unawaited(_openApiKeyDialog());
        return;
      case 'lang':
        _toggleLanguage();
        return;
    }
  }

  /// Top bar that fits phone width: title + keys/lang + overflow menu,
  /// plus a horizontally scrollable strip of tools (never overflows).
  Widget _buildTopBar(BuildContext context, bool isRu) {
    final w = MediaQuery.sizeOf(context).width;
    final compact = w < 420;
    final titleSize = compact ? 22.0 : 26.0;

    // Sales-focused tools only (no demo card / smart home).
    final tools = <({String id, IconData icon, String label})>[
      (id: 'reminders', icon: Icons.alarm_rounded, label: s.reminders),
      (id: 'tasks', icon: Icons.checklist_rounded, label: s.tasks),
      (
        id: 'caregiver',
        icon: Icons.family_restroom_rounded,
        label: isRu ? 'Семья' : 'Family',
      ),
      (id: 'devices', icon: Icons.phonelink_setup_rounded, label: s.devices),
      (
        id: 'health',
        icon: Icons.monitor_heart_outlined,
        label: isRu ? 'Лекарства' : 'Meds',
      ),
      (
        id: 'scan',
        icon: Icons.attach_file_rounded,
        label: isRu ? 'Фото' : 'Scan',
      ),
      (
        id: 'speaker',
        icon: _speakerMode
            ? Icons.record_voice_over_rounded
            : Icons.voice_over_off_rounded,
        label: isRu
            ? (_speakerMode ? 'Колонка вкл' : 'Колонка выкл')
            : (_speakerMode ? 'Speaker on' : 'Speaker off'),
      ),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 16, 6, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.appName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: titleSize,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: const Color(0xFF141418),
                      ),
                    ),
                    Text(
                      s.appSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 13 : 15,
                        color: Colors.black.withValues(alpha: 0.5),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isRu ? 'API и голос' : 'API & voice',
                visualDensity: VisualDensity.compact,
                onPressed: _openApiKeyDialog,
                icon: Icon(
                  widget.settings.hasApiKey
                      ? Icons.key_rounded
                      : Icons.key_off_rounded,
                  color: widget.settings.hasApiKey
                      ? const Color(0xFF2E7D32)
                      : const Color(0xFFE53935),
                ),
              ),
              TextButton(
                onPressed: _toggleLanguage,
                style: TextButton.styleFrom(
                  minimumSize: const Size(40, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  visualDensity: VisualDensity.compact,
                ),
                child: Text(
                  widget.settings.languageCode.toUpperCase(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: isRu ? 'Меню' : 'Menu',
                icon: const Icon(Icons.menu_rounded),
                onSelected: _onToolbarAction,
                itemBuilder: (ctx) => [
                  for (final t in tools)
                    PopupMenuItem(
                      value: t.id,
                      child: ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(t.icon),
                        title: Text(t.label),
                      ),
                    ),
                  PopupMenuItem(
                    value: 'api',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.key_rounded),
                      title: Text(isRu ? 'API и голос' : 'API & voice'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          // Scrollable chip strip — all tools stay reachable without horizontal overflow.
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 8),
              itemCount: tools.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) {
                final t = tools[i];
                return ActionChip(
                  avatar: Icon(t.icon, size: 18),
                  label: Text(
                    t.label,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onPressed: () => _onToolbarAction(t.id),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isRu = _locale == AgentLocale.ru;
    final media = MediaQuery.sizeOf(context);
    final height = media.height;
    final width = media.width;
    // Phone: smaller SOS so chat + tools fit; tablet/web: larger.
    final sosFraction = width < 480
        ? 0.18
        : (width < 800 ? 0.24 : 0.30);
    final sosHeight = (height * sosFraction).clamp(96.0, 220.0);

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFB),
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Column(
              children: [
                _buildTopBar(context, isRu),
                SizedBox(
                  height: sosHeight,
                  width: double.infinity,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      width < 400 ? 12 : 16,
                      8,
                      width < 400 ? 12 : 16,
                      6,
                    ),
                    child: _SosButton(
                      active: _sosActive,
                      enabled: _ready && !_busy,
                      label: s.sos,
                      subtitle: s.sosSubtitle,
                      onPressed: _onSos,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _partial.isNotEmpty
                              ? _partial
                              : (_listening && _voiceEnabled)
                                  ? s.listening
                                  : (_voiceEnabled
                                      ? (_speakerMode && !_isAwake
                                          ? (isRu
                                              ? 'Колонка: «Рядом»…'
                                              : 'Speaker: say "Near"…')
                                          : _statusLine(isRu))
                                      : s.micOff),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontStyle: _partial.isEmpty
                                ? FontStyle.italic
                                : FontStyle.normal,
                            color: Colors.black.withValues(alpha: 0.55),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      // Always-available talk button (does not rely on auto-listen).
                      FilledButton.tonalIcon(
                        onPressed: (!_ready || !_micAvailable)
                            ? null
                            : () async {
                                setState(() {
                                  _voiceEnabled = true;
                                  _busy = false;
                                  _turnRunning = false;
                                  _speakerMode
                                      ? _stayAwake()
                                      : _stayAwake(const Duration(minutes: 10));
                                });
                                try {
                                  await _voice.recoverAfterAudio();
                                } catch (_) {}
                                unawaited(_ensureListening(force: true));
                              },
                        icon: Icon(
                          _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                          color: _listening
                              ? const Color(0xFFE53935)
                              : null,
                        ),
                        label: Text(
                          isRu
                              ? (_listening ? 'Слушаю' : 'Говорить')
                              : (_listening ? 'Listening' : 'Talk'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(10, 4, 10, 0),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFEEEEF0)),
                    ),
                    child: _messages.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                isRu ? 'Чат с агентом' : 'Chat with agent',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 17,
                                  color: Colors.black.withValues(alpha: 0.3),
                                ),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.all(12),
                            itemCount: _messages.length,
                            itemBuilder: (context, index) {
                              return _ChatBubble(message: _messages[index]);
                            },
                          ),
                  ),
                ),
                _ChatInputBar(
                  controller: _inputController,
                  voiceEnabled: _voiceEnabled,
                  listening: _listening,
                  busy: _busy || !_ready,
                  micAvailable: _micAvailable,
                  hint: s.chatHint,
                  onSend: _onSend,
                  onToggleMic: _toggleVoiceEnabled,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DocThumb extends StatelessWidget {
  const _DocThumb({required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    if (!file.existsSync()) {
      return const CircleAvatar(child: Icon(Icons.description_outlined));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.file(file, width: 48, height: 48, fit: BoxFit.cover),
    );
  }
}

class _SosButton extends StatelessWidget {
  const _SosButton({
    required this.active,
    required this.enabled,
    required this.label,
    required this.subtitle,
    required this.onPressed,
  });

  final bool active;
  final bool enabled;
  final String label;
  final String subtitle;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onPressed : null,
        borderRadius: BorderRadius.circular(32),
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: active
                  ? const [Color(0xFF8E0000), Color(0xFFD32F2F)]
                  : const [Color(0xFFFF1744), Color(0xFFC62828)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFE53935).withValues(alpha: 0.4),
                blurRadius: 28,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.sos_rounded,
                      color: Colors.white,
                      size: MediaQuery.sizeOf(context).shortestSide * 0.12,
                    ),
                    Text(
                      label,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize:
                            MediaQuery.sizeOf(context).shortestSide * 0.09,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 6,
                        height: 1,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChatBubble extends StatelessWidget {
  const _ChatBubble({required this.message});
  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    final bg = isUser ? const Color(0xFF141418) : const Color(0xFFF3F3F5);
    final fg = isUser ? Colors.white : const Color(0xFF141418);
    final maxBubble = (MediaQuery.sizeOf(context).width - 48).clamp(200.0, 560.0);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: maxBubble),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(isUser ? 20 : 6),
            bottomRight: Radius.circular(isUser ? 6 : 20),
          ),
        ),
        child: Text(
          message.text,
          softWrap: true,
          style: TextStyle(
            color: fg,
            height: 1.35,
            fontSize: 16,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ChatInputBar extends StatelessWidget {
  const _ChatInputBar({
    required this.controller,
    required this.voiceEnabled,
    required this.listening,
    required this.busy,
    required this.micAvailable,
    required this.hint,
    required this.onSend,
    required this.onToggleMic,
  });

  final TextEditingController controller;
  final bool voiceEnabled;
  final bool listening;
  final bool busy;
  final bool micAvailable;
  final String hint;
  final VoidCallback onSend;
  final VoidCallback onToggleMic;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 380;
    final btn = narrow ? 48.0 : 52.0;
    final iconSize = narrow ? 24.0 : 26.0;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(narrow ? 8 : 12, 8, narrow ? 8 : 12, 10),
        child: Row(
          children: [
            SizedBox(
              width: btn,
              height: btn,
              child: IconButton.filledTonal(
                onPressed: (!micAvailable || busy) ? null : onToggleMic,
                style: IconButton.styleFrom(
                  backgroundColor: voiceEnabled
                      ? const Color(0xFFE53935).withValues(alpha: 0.14)
                      : const Color(0xFFF0F0F2),
                  foregroundColor:
                      voiceEnabled ? const Color(0xFFE53935) : Colors.black54,
                ),
                icon: Icon(
                  voiceEnabled
                      ? (listening
                          ? Icons.mic_rounded
                          : Icons.mic_none_rounded)
                      : Icons.mic_off_rounded,
                  size: iconSize,
                ),
              ),
            ),
            SizedBox(width: narrow ? 6 : 8),
            Expanded(
              child: TextField(
                controller: controller,
                enabled: !busy,
                minLines: 1,
                maxLines: 3,
                style: TextStyle(fontSize: narrow ? 16 : 17),
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(
                  hintText: hint,
                  isDense: narrow,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: narrow ? 14 : 18,
                    vertical: narrow ? 12 : 14,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: const BorderSide(color: Color(0xFFE6E6EA)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: const BorderSide(color: Color(0xFFE6E6EA)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(28),
                    borderSide: const BorderSide(
                      color: Color(0xFFE53935),
                      width: 1.5,
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: narrow ? 6 : 8),
            SizedBox(
              width: btn,
              height: btn,
              child: IconButton.filled(
                onPressed: busy ? null : onSend,
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFF141418),
                ),
                icon: Icon(Icons.send_rounded, size: iconSize),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
