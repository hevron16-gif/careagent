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
import '../services/health_service.dart';
import '../services/memory_service.dart';
import '../services/payment_service.dart';
import '../services/reminder_service.dart';
import '../services/safety_service.dart';
import '../services/settings_service.dart';
import '../services/smart_home_service.dart';
import '../services/task_service.dart';
import '../services/voice_service.dart';
import 'caregiver_screen.dart';
import 'devices_screen.dart';
import 'smart_home_screen.dart';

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
  bool _listening = false;
  bool _busy = false;
  bool _sosActive = false;
  String _partial = '';
  late AgentLocale _locale;

  AppStrings get s => AppStrings.ofLang(widget.settings.languageCode);

  @override
  void initState() {
    super.initState();
    _locale = widget.settings.isRu ? AgentLocale.ru : AgentLocale.en;
    _voice = VoiceService(settings: widget.settings);
    _agent = AgentService(
      memory: widget.memory,
      tasks: widget.tasks,
      documents: widget.documents,
      reminders: widget.reminders,
      payments: widget.payments,
      settings: widget.settings,
      health: widget.health,
      safety: widget.safety,
    );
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
    final voiceOn = widget.settings.hasElevenLabsKey;
    final greetName = name != null ? ', $name' : '';
    final welcome = _locale == AgentLocale.ru
        ? (aiOn
            ? 'Здравствуйте$greetName. Я CareAgent. Говорите со мной как с близким человеком. '
                'Могу напомнить про таблетки, записать давление, помочь с делами. '
                'Большая красная кнопка — SOS. Скажите «мне нужна помощь», если страшно. '
                '${voiceOn ? 'Голос ElevenLabs включён. ' : ''}'
                'Это не замена врачу. Чем помочь?'
            : 'Здравствуйте$greetName. Я CareAgent. Пока без Grok — нажмите 🔑. '
                'SOS, лекарства и напоминания работают и офлайн.')
        : (aiOn
            ? 'Hello$greetName. I am CareAgent. Talk to me like family. '
                'I can remind about meds, log blood pressure, and help with tasks. '
                'Big red button is SOS. Say "I need help" anytime. '
                '${voiceOn ? 'ElevenLabs voice is on. ' : ''}'
                'Not a substitute for a doctor. How can I help?'
            : 'Hello$greetName. I am CareAgent. Grok is off — open 🔑. '
                'SOS, meds and reminders still work offline.');

    // Chrome blocks speech without a user gesture — speak after first tap/type.
    final autoSpeak = !kIsWeb;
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
    unawaited(_ensureListening());
  }

  @override
  void dispose() {
    _wellnessTimer?.cancel();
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

  Future<void> _ensureListening() async {
    if (!mounted || !_ready || !_voiceEnabled || !_micAvailable || _busy) {
      return;
    }
    // Never open mic while TTS is still playing (causes dual audio)
    if (_voice.isSpeaking || _listening || _voice.isListening) return;

    setState(() {
      _listening = true;
      _partial = '';
    });

    await _voice.startListening(
      localeId: _locale == AgentLocale.ru ? 'ru_RU' : 'en_US',
      onPartial: (text) {
        if (!mounted) return;
        setState(() => _partial = text);
      },
      onFinal: (text) async {
        if (!mounted) return;
        setState(() {
          _listening = false;
          _partial = '';
        });
        await _handleUserText(text);
      },
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'done' ||
            status == 'notListening' ||
            status == 'unavailable' ||
            status == 'microphone_denied') {
          setState(() => _listening = false);
        }
        if (status == 'done' && _voiceEnabled && !_busy && mounted) {
          Future<void>.delayed(const Duration(milliseconds: 400), () {
            if (mounted) unawaited(_ensureListening());
          });
        }
        if (status == 'microphone_denied' || status == 'unavailable') {
          setState(() {
            _voiceEnabled = false;
            _micAvailable = false;
          });
        }
      },
    );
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

  Future<void> _handleUserText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy) return;

    setState(() {
      _busy = true;
      _partial = '';
      _listening = false;
    });
    await _voice.stopListening();

    _addUserMessage(text);

    // Smart-home voice shortcuts (US demo + future cloud providers).
    if (_looksLikeSmartHome(text)) {
      final msg = await widget.smartHome.handleVoiceCommand(text);
      await _addAgentMessage(msg, speak: true);
      if (mounted) setState(() => _busy = false);
      if (_voiceEnabled && !_voice.isSpeaking) {
        unawaited(_ensureListening());
      }
      return;
    }

    final reply = await _agent.reply(text);
    _locale = reply.locale;
    await _voice.setLocale(widget.settings.speechLocaleId);

    if (reply.isSos) {
      setState(() => _sosActive = true);
      HapticFeedback.heavyImpact();
    }

    // If Grok key is set but reply is offline — show real reason
    var spoken = reply.spoken;
    if (!reply.usedAi &&
        widget.settings.hasApiKey &&
        !reply.isSos &&
        mounted) {
      final isRu = reply.locale == AgentLocale.ru;
      final detail = (_agent.lastGrokError ?? '').toLowerCase();
      String msg;
      if (detail.contains('credit') ||
          detail.contains('license') ||
          detail.contains('permission-denied') ||
          detail.contains('403')) {
        msg = isRu
            ? 'Grok: нет кредитов на xAI. Пополните счёт: console.x.ai — без этого агент «глупый» (офлайн).'
            : 'Grok: no xAI credits. Add billing at console.x.ai — otherwise offline limited mode.';
      } else if (detail.contains('failed host') ||
          detail.contains('clientexception') ||
          detail.contains('xmlhttprequest') ||
          detail.contains('cors') ||
          detail.contains('connection refused') ||
          detail.contains('failed to fetch') ||
          detail.contains('networkerror') ||
          detail.contains('127.0.0.1:8787') ||
          detail.contains('clientexception with')) {
        msg = isRu
            ? 'Нет связи с локальным прокси 127.0.0.1:8787 — поэтому нет Grok и голоса. '
                'Запустите Desktop\\create\\careagent\\start_all.bat '
                'или: python tools\\care_proxy.py'
            : 'Local proxy 127.0.0.1:8787 is down — no Grok/voice. '
                'Run start_all.bat or: python tools/care_proxy.py';
      } else {
        msg = isRu
            ? 'Grok офлайн — ограниченный режим.${detail.isNotEmpty ? ' $detail' : ''}'
            : 'Grok offline — limited mode.${detail.isNotEmpty ? ' $detail' : ''}';
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg, style: const TextStyle(fontSize: 14)),
          duration: const Duration(seconds: 8),
          backgroundColor: const Color(0xFFC62828),
        ),
      );
    }

    await _addAgentMessage(spoken, speak: true);
    // Wait a beat after TTS so engines fully release the audio device
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await _runAction(reply.action);
    if (mounted) setState(() {}); // refresh voice status line

    if (mounted) {
      setState(() => _busy = false);
      if (_voiceEnabled && !_voice.isSpeaking) {
        unawaited(_ensureListening());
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
        await _openCardSheet();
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
      case AgentAction.none:
        return;
    }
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
    await _handleUserText(text);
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
                  'При реальной опасности наберите 112.\n'
                  'Это демо: звонок не выполняется автоматически.'
              : 'Alert mode is active.\n\n'
                  'In a real emergency call local services.\n'
                  'This is a demo: no call is placed automatically.',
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
        final payHint = doc.kind == DocumentKind.bill && doc.amount != null
            ? (isRu
                ? ' Можно сказать «оплати ${doc.amount!.toStringAsFixed(0)}» (демо-карта).'
                : ' Say "pay ${doc.amount!.toStringAsFixed(0)}" (demo card).')
            : '';
        final spoken = isRu
            ? 'Сохранил [${doc.kindLabel(true)}] «${doc.title}». ${doc.summary}$payHint'
            : 'Saved [${doc.kindLabel(false)}] "${doc.title}". ${doc.summary}$payHint';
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
                                      if (d.kind == DocumentKind.bill &&
                                          d.amount != null)
                                        IconButton(
                                          tooltip: s.payStub,
                                          icon: const Icon(
                                            Icons.payments_outlined,
                                          ),
                                          onPressed: () async {
                                            final r = await widget.payments.pay(
                                              amount: d.amount!,
                                              description: d.title,
                                            );
                                            if (mounted) {
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                SnackBar(
                                                  content: Text(r.message(isRu)),
                                                ),
                                              );
                                            }
                                          },
                                        ),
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
      'elevenlabs-care' =>
        isRu ? 'ElevenLabs Забота (library)' : 'ElevenLabs Care (library)',
      'elevenlabs-bella' => isRu
          ? 'ElevenLabs Bella (premade)'
          : 'ElevenLabs Bella (premade)',
      'elevenlabs-fallback' =>
        isRu ? 'ElevenLabs запасной' : 'ElevenLabs fallback',
      'elevenlabs' => isRu ? 'ElevenLabs' : 'ElevenLabs',
      'web-natural' => isRu ? 'Chrome free TTS' : 'Chrome free TTS',
      'chrome-neural' => isRu ? 'Chrome free TTS' : 'Chrome free TTS',
      'web-speech' => isRu ? 'Chrome free TTS' : 'Chrome free TTS',
      'system' => isRu ? 'системный free TTS' : 'system free TTS',
      _ => isRu ? 'системный TTS' : 'system TTS',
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
    var voicePreset = widget.settings.elevenVoicePreset;
    if (!const ['care', 'rachel', 'adam', 'bella', 'antoni']
        .contains(voicePreset)) {
      voicePreset = 'care';
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(isRu ? 'ИИ и голос' : 'AI & voice'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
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
                  isRu
                      ? 'ElevenLabs — естественный голос'
                      : 'ElevenLabs — natural voice',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  isRu
                      ? 'Ключ: https://elevenlabs.io → Profile → API Key'
                      : 'Key: https://elevenlabs.io → Profile → API Key',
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
                    labelText: isRu ? 'Голос' : 'Voice',
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'care',
                      child: Text(
                        isRu
                            ? 'Забота (RU, спокойный, основной)'
                            : 'Care (calm RU primary)',
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'rachel',
                      child: Text(
                        isRu
                            ? 'Rachel (EN) + Забота (RU)'
                            : 'Rachel (EN) + Care (RU)',
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'adam',
                      child: Text(isRu ? 'Adam (мужской)' : 'Adam (male)'),
                    ),
                    DropdownMenuItem(
                      value: 'bella',
                      child: Text(
                        isRu ? 'Bella (мягкий, забота)' : 'Bella (soft, caring)',
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'antoni',
                      child: Text(isRu ? 'Antoni (тёплый муж.)' : 'Antoni (warm male)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setModal(() => voicePreset = v);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  isRu
                      ? 'Без ElevenLabs используется системный TTS. '
                          'В Chrome ElevenLabs может блокироваться CORS — '
                          'лучше Windows/Android.'
                      : 'Without ElevenLabs, system TTS is used. '
                          'On Chrome, ElevenLabs may hit CORS — '
                          'prefer Windows/Android.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.black.withValues(alpha: 0.45),
                  ),
                ),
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
                await widget.settings.setApiKey(controller.text);
                await widget.settings.setGrokModel(modelController.text);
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

    if (saved == true && mounted) {
      setState(() {});
      final grok = widget.settings.hasApiKey;
      final eleven = widget.settings.hasElevenLabsKey;
      await _addAgentMessage(
        isRu
            ? 'Готово. Grok: ${grok ? 'вкл' : 'выкл'}. '
                'ElevenLabs: ${eleven ? 'вкл (${widget.settings.elevenVoicePreset})' : 'выкл, системный голос'}.'
            : 'Saved. Grok: ${grok ? 'on' : 'off'}. '
                'ElevenLabs: ${eleven ? 'on (${widget.settings.elevenVoicePreset})' : 'off, system voice'}.',
        speak: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRu = _locale == AgentLocale.ru;
    final height = MediaQuery.sizeOf(context).height;

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFB),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.appName,
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                            color: Color(0xFF141418),
                          ),
                        ),
                        Text(
                          s.appSubtitle,
                          style: TextStyle(
                            fontSize: 15,
                            color: Colors.black.withValues(alpha: 0.5),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: s.tasks,
                    onPressed: _openTasksSheet,
                    icon: const Icon(Icons.checklist_rounded),
                  ),
                  IconButton(
                    tooltip: s.reminders,
                    onPressed: _openRemindersSheet,
                    icon: const Icon(Icons.alarm_rounded),
                  ),
                  IconButton(
                    tooltip: s.documents,
                    onPressed: _openDocumentsSheet,
                    icon: const Icon(Icons.description_outlined),
                  ),
                  IconButton(
                    tooltip: s.card,
                    onPressed: _openCardSheet,
                    icon: const Icon(Icons.credit_card_rounded),
                  ),
                  IconButton(
                    tooltip: isRu ? 'Фото документа' : 'Scan document',
                    onPressed: _busy ? null : _pickDocument,
                    icon: const Icon(Icons.attach_file_rounded),
                  ),
                  IconButton(
                    tooltip: isRu ? 'Здоровье' : 'Health',
                    onPressed: _openHealthSheet,
                    icon: const Icon(Icons.monitor_heart_outlined),
                  ),
                  IconButton(
                    tooltip: isRu ? 'Ухаживающий' : 'Caregiver',
                    onPressed: _openCaregiver,
                    icon: const Icon(Icons.family_restroom_rounded),
                  ),
                  IconButton(
                    tooltip: s.devices,
                    onPressed: _openDevices,
                    icon: const Icon(Icons.phonelink_setup_rounded),
                  ),
                  IconButton(
                    tooltip: s.smartHome,
                    onPressed: _openSmartHome,
                    icon: const Icon(Icons.home_outlined),
                  ),
                  IconButton(
                    tooltip: isRu ? 'API и голос' : 'API & voice',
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
                    child: Text(
                      widget.settings.languageCode.toUpperCase(),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: height * 0.30,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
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
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _partial.isNotEmpty
                      ? _partial
                      : (_listening && _voiceEnabled)
                          ? s.listening
                          : (_voiceEnabled
                              ? _statusLine(isRu)
                              : s.micOff),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontStyle: _partial.isEmpty
                        ? FontStyle.italic
                        : FontStyle.normal,
                    color: Colors.black.withValues(alpha: 0.55),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: const Color(0xFFEEEEF0)),
                ),
                child: _messages.isEmpty
                    ? Center(
                        child: Text(
                          isRu ? 'Чат с агентом' : 'Chat with agent',
                          style: TextStyle(
                            fontSize: 18,
                            color: Colors.black.withValues(alpha: 0.3),
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.all(14),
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
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 14,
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

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            height: 56,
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
                    ? (listening ? Icons.mic_rounded : Icons.mic_none_rounded)
                    : Icons.mic_off_rounded,
                size: 28,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              enabled: !busy,
              minLines: 1,
              maxLines: 3,
              style: const TextStyle(fontSize: 17),
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: InputDecoration(
                hintText: hint,
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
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
          const SizedBox(width: 10),
          SizedBox(
            width: 56,
            height: 56,
            child: IconButton.filled(
              onPressed: busy ? null : onSend,
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFF141418),
              ),
              icon: const Icon(Icons.send_rounded, size: 26),
            ),
          ),
        ],
      ),
    );
  }
}
