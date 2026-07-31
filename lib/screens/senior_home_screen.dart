import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../models/chat_message.dart';
import '../models/reminder_item.dart';
import '../services/agent_service.dart';
import '../services/caregiver_service.dart';
import '../services/device_pairing_service.dart';
import '../services/document_service.dart';
import '../services/family_cloud_service.dart';
import '../services/health_service.dart';
import '../services/location_service.dart';
import '../services/memory_service.dart';
import '../services/notification_service.dart';
import '../services/payment_service.dart';
import '../services/reminder_service.dart';
import '../services/safety_service.dart';
import '../services/settings_service.dart';
import '../services/smart_home_service.dart';
import '../services/sos_service.dart';
import '../services/task_service.dart';
import '../services/voice_service.dart';
import '../services/wearable_service.dart';
import 'devices_screen.dart';
import 'subscription_screen.dart';

/// Simple sellable shell: Voice · Deals · SOS · Family (like HTML prototype).
class SeniorHomeScreen extends StatefulWidget {
  const SeniorHomeScreen({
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
  final FamilyCloudService familyCloud;
  final LocationService? location;
  final WearableService? wearable;

  @override
  State<SeniorHomeScreen> createState() => _SeniorHomeScreenState();
}

class _SeniorHomeScreenState extends State<SeniorHomeScreen> {
  int _tab = 0;
  bool _sosBusy = false;
  int _tick = 0;
  String _folder = 'all';

  final _addTitle = TextEditingController();
  final _addTime = TextEditingController(text: '09:00');
  final _chatScroll = ScrollController();

  late final VoiceService _voice;
  late final AgentService _agent;
  /// Only current turn is shown (user + agent), then collapses.
  final List<ChatMessage> _messages = [];
  bool _voiceReady = false;
  bool _listening = false;
  bool _busy = false;
  String _partial = '';
  String _voiceStatus = '';
  String _msgTo = 'all'; // 'all' | deviceId
  final _msgText = TextEditingController();
  Timer? _collapseTimer;

  AppStrings get s => AppStrings.ofLang(widget.settings.languageCode);
  bool get ru => widget.settings.isRu;
  AgentLocale get _locale => ru ? AgentLocale.ru : AgentLocale.en;

  @override
  void initState() {
    super.initState();
    widget.familyCloud.startPolling();
    widget.familyCloud.onRemoteSos ??= _onRemoteSos;
    widget.familyCloud.onRemoteMessage ??= _onRemoteMessage;
    _voice = VoiceService(settings: widget.settings);
    final sos = SosService(
      widget.safety,
      onCloudSos: ({
        required String messageRu,
        required String messageEn,
        String? locationUrl,
      }) async {
        if (!widget.pairing.isLinked) return false;
        return widget.familyCloud.publishSos(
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
    unawaited(_initVoice());
  }

  Future<void> _initVoice() async {
    final ok = await _voice.init();
    await _voice.setLocale(ru ? 'ru_RU' : 'en_US');
    if (!mounted) return;
    setState(() {
      _voiceReady = ok;
      _voiceStatus = ok
          ? (ru ? 'Нажмите и говорите' : 'Tap and speak')
          : (ru ? 'Микрофон недоступен' : 'Mic unavailable');
    });
    final name = widget.memory.userName;
    final hi = ru
        ? 'Здравствуйте${name != null ? ', $name' : ''}! Я «Рядом». Говорите — запомню и напомню.'
        : 'Hello${name != null ? ', $name' : ''}! I am Near. Speak — I will remember and remind.';
    _messages.add(
      ChatMessage(
        text: hi,
        sender: MessageSender.agent,
        timestamp: DateTime.now(),
      ),
    );
    setState(() {});
  }

  @override
  void dispose() {
    _collapseTimer?.cancel();
    _addTitle.dispose();
    _addTime.dispose();
    _msgText.dispose();
    _chatScroll.dispose();
    unawaited(_voice.stopListening());
    _voice.dispose();
    super.dispose();
  }

  void _scheduleCollapseChat() {
    _collapseTimer?.cancel();
    _collapseTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      setState(() {
        _messages.clear();
        _partial = '';
        _voiceStatus = ru ? 'Нажмите и говорите' : 'Tap and speak';
      });
    });
  }

  void _onRemoteMessage(Map<String, dynamic> m) {
    if (!mounted) return;
    final text = (m['text'] ?? '').toString();
    if (text.isEmpty) return;
    final from = m['fromDevice'];
    final fromName = from is Map
        ? (from['name'] ?? from['role'] ?? 'семья').toString()
        : 'семья';
    final isVoice = m['isVoice'] == true;
    final isSos = (m['type'] ?? '').toString() == 'sos';
    final title = isSos
        ? (ru ? 'SOS семьи' : 'Family SOS')
        : (ru
            ? (isVoice ? 'Голосовое от $fromName' : 'Сообщение от $fromName')
            : (isVoice ? 'Voice from $fromName' : 'Message from $fromName'));

    setState(() => _tick++);
    NotificationService.instance.showNow(
      reminderId: 'fm-${m['id'] ?? DateTime.now().millisecondsSinceEpoch}',
      title: title,
      body: text,
      highPriority: isSos,
    );
    // Speak message when app is open / just resumed
    unawaited(
      _voice.speak(
        isSos
            ? (ru ? 'Семья: SOS. $text' : 'Family SOS. $text')
            : (ru
                ? '${isVoice ? "Голосовое" : "Сообщение"} от $fromName: $text'
                : '${isVoice ? "Voice" : "Message"} from $fromName: $text'),
        language: ru ? 'ru-RU' : 'en-US',
      ),
    );
    if (_tab != 3) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor:
              isSos ? const Color(0xFFC62828) : const Color(0xFF141418),
          duration: const Duration(seconds: 8),
          content: Text('$title\n$text'),
          action: SnackBarAction(
            label: ru ? 'Семья' : 'Family',
            textColor: Colors.white,
            onPressed: () => setState(() => _tab = 3),
          ),
        ),
      );
    }
  }

  void _onRemoteSos(Map<String, dynamic> alert) {
    if (!mounted) return;
    final msg =
        (alert['messageRu'] ?? alert['messageEn'] ?? 'SOS семьи').toString();
    setState(() => _tick++);
    NotificationService.instance.showNow(
      reminderId:
          'remote-sos-${alert['id'] ?? DateTime.now().millisecondsSinceEpoch}',
      title: ru ? 'SOS СЕМЬИ' : 'FAMILY SOS',
      body: msg,
      highPriority: true,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFFC62828),
        duration: const Duration(seconds: 10),
        content: Text(
          ru ? '🚨 SOS от семьи:\n$msg' : '🚨 Family SOS:\n$msg',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
      ),
    );
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ru ? 'SOS семьи!' : 'Family SOS!'),
        content: Text(msg),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ru ? 'Понятно' : 'OK'),
          ),
        ],
      ),
    );
  }

  void _scrollChat() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_chatScroll.hasClients) return;
      _chatScroll.animateTo(
        _chatScroll.position.maxScrollExtent + 60,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _toggleVoice() async {
    if (!_voiceReady || _busy) return;
    if (_listening) {
      await _voice.stopListening();
      if (mounted) {
        setState(() {
          _listening = false;
          _partial = '';
          _voiceStatus = ru ? 'Нажмите и говорите' : 'Tap and speak';
        });
      }
      return;
    }
    setState(() {
      _listening = true;
      _partial = '';
      _voiceStatus = ru ? 'Слушаю…' : 'Listening…';
    });
    await _voice.startListening(
      localeId: ru ? 'ru_RU' : 'en_US',
      onPartial: (t) {
        if (mounted) setState(() => _partial = t);
      },
      onFinal: (text) {
        unawaited(_onVoiceFinal(text));
      },
      onStatus: (st) {
        if (!mounted) return;
        if (st == 'done' || st == 'notListening' || st == 'unavailable') {
          setState(() {
            _listening = false;
            if (!_busy) {
              _voiceStatus = ru ? 'Нажмите и говорите' : 'Tap and speak';
            }
          });
        }
      },
    );
  }

  Future<void> _onVoiceFinal(String text) async {
    final t = text.trim();
    if (t.isEmpty || !mounted) return;
    _collapseTimer?.cancel();
    // Only current turn on screen
    setState(() {
      _listening = false;
      _partial = '';
      _busy = true;
      _voiceStatus = ru ? 'Думаю…' : 'Thinking…';
      _messages
        ..clear()
        ..add(
          ChatMessage(
            text: t,
            sender: MessageSender.user,
            timestamp: DateTime.now(),
          ),
        );
    });
    _scrollChat();
    try {
      await _voice.stopListening();
    } catch (_) {}

    final lower = t.toLowerCase();
    if (lower.contains('помощь') ||
        lower.contains('плохо') ||
        lower.contains('sos') ||
        lower.contains('help me') ||
        lower.contains('мне нужна помощь')) {
      setState(() => _tab = 2);
      await _triggerSos();
      if (mounted) {
        setState(() {
          _messages.add(
            ChatMessage(
              text: ru ? 'SOS отправлен семье.' : 'SOS sent to family.',
              sender: MessageSender.agent,
              timestamp: DateTime.now(),
            ),
          );
          _busy = false;
          _voiceStatus = ru ? 'Нажмите и говорите' : 'Tap and speak';
        });
        _scheduleCollapseChat();
      }
      return;
    }

    // Voice: send family message
    // «отправь сообщение всем …» / «скажи семье …» / «передай дочери …»
    final msgMatch = RegExp(
      r'(?:отправь|передай|скажи|напиши)\s+(?:сообщение\s+)?'
      r'(?:всем|семье|маме|папе|дочери|сыну|бабушке|дедушке|'
      r'ухаживающему|всем\s+членам|'
      r'to\s+all|to\s+family|everyone)?\s*:?\s*(.+)$',
      caseSensitive: false,
    ).firstMatch(t);
    final msgMatch2 = RegExp(
      r'(?:отправь|передай|скажи|напиши)\s+(?:сообщение\s+)?'
      r'(?:семье|всем)\s+(.+)',
      caseSensitive: false,
    ).firstMatch(t);
    final body = (msgMatch?.group(1) ?? msgMatch2?.group(1) ?? '').trim();
    if (body.isNotEmpty &&
        RegExp(r'отправь|передай|скажи|напиши|сообщение|семье|всем',
                caseSensitive: false)
            .hasMatch(lower)) {
      final toAll = RegExp(r'всем|семье|everyone|family', caseSensitive: false)
          .hasMatch(lower);
      String to = toAll ? 'all' : _msgTo;
      // Resolve name → device
      if (!toAll) {
        final devices = widget.pairing.devices;
        for (final d in devices) {
          final n = d.name.toLowerCase();
          if (n.isNotEmpty && lower.contains(n)) {
            to = d.id;
            break;
          }
        }
        if (RegExp(r'дочер|дочь|daughter', caseSensitive: false)
            .hasMatch(lower)) {
          for (final d in devices) {
            if (d.role == 'caregiver') {
              to = d.id;
              break;
            }
          }
        }
      }
      final ok = await widget.familyCloud.sendFamilyMessage(
        text: body,
        to: to,
        isVoice: true,
      );
      final spoken = ok
          ? (ru
              ? 'Отправила сообщение ${to == 'all' ? 'всей семье' : 'контакту'}: $body'
              : 'Sent to ${to == 'all' ? 'everyone' : 'contact'}: $body')
          : (ru
              ? 'Не удалось отправить. Проверьте код семьи и интернет.'
              : 'Could not send. Check family code and internet.');
      if (!mounted) return;
      setState(() {
        _messages.add(
          ChatMessage(
            text: spoken,
            sender: MessageSender.agent,
            timestamp: DateTime.now(),
          ),
        );
        _busy = false;
        _voiceStatus = ru ? 'Нажмите и говорите' : 'Tap and speak';
        _tick++;
      });
      try {
        await _voice.speak(spoken, language: ru ? 'ru-RU' : 'en-US');
      } catch (_) {}
      _scheduleCollapseChat();
      return;
    }

    try {
      final reply = await _agent.reply(t).timeout(
            const Duration(seconds: 35),
            onTimeout: () => AgentReply(
              locale: _locale,
              spoken: ru
                  ? 'Сеть отвечает долго. Повторите коротко.'
                  : 'Network is slow. Try a shorter phrase.',
            ),
          );
      if (!mounted) return;
      if (reply.action == AgentAction.showReminders) {
        setState(() => _tab = 1);
      }
      setState(() {
        _messages.add(
          ChatMessage(
            text: reply.spoken,
            sender: MessageSender.agent,
            timestamp: DateTime.now(),
          ),
        );
        _tick++;
      });
      _scrollChat();
      try {
        await _voice.speak(
          reply.spoken,
          language: ru ? 'ru-RU' : 'en-US',
        );
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _messages.add(
          ChatMessage(
            text: ru
                ? 'Не удалось ответить. Проверьте интернет.'
                : 'Could not answer. Check internet.',
            sender: MessageSender.agent,
            timestamp: DateTime.now(),
          ),
        );
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _voiceStatus = ru ? 'Нажмите и говорите' : 'Tap and speak';
        });
        _scheduleCollapseChat();
      }
    }
  }

  Future<void> _sendQuick(String text) async {
    setState(() => _tab = 0);
    await _onVoiceFinal(text);
  }

  Future<void> _triggerSos() async {
    if (_sosBusy) return;
    setState(() => _sosBusy = true);
    try {
      await HapticFeedback.heavyImpact();
      final sos = SosService(
        widget.safety,
        onCloudSos: ({
          required String messageRu,
          required String messageEn,
          String? locationUrl,
        }) async {
          if (!widget.pairing.isLinked) return false;
          return widget.familyCloud.publishSos(
            messageRu: messageRu,
            messageEn: messageEn,
            locationUrl: locationUrl,
          );
        },
      );
      final result = await sos.trigger(ru: ru);
      try {
        await NotificationService.instance.showNow(
          reminderId: 'local-sos-${DateTime.now().millisecondsSinceEpoch}',
          title: ru ? 'SOS · Рядом' : 'SOS · Near',
          body: result.spoken,
          highPriority: true,
        );
      } catch (_) {}
      if (!mounted) return;
      setState(() => _tick++);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('SOS'),
          content: Text(
            result.spoken +
                (ru
                    ? '\n\n• SMS: если открылось «Сообщения» — нажмите Отправить.\n'
                        '• Семья видит сигнал во вкладке «Семья» (~15 сек).'
                    : '\n\n• SMS: tap Send if Messages opened.\n'
                        '• Family sees the alert on the Family tab (~15s).'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ru ? 'Закрыть' : 'Close'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _sosBusy = false);
    }
  }

  String _messageMeta(Map<String, dynamic> m) {
    final from = m['fromDevice'];
    final name =
        from is Map ? (from['name'] ?? from['role'] ?? '').toString() : '';
    final to = (m['to'] ?? 'all').toString();
    final when = (m['createdAt'] ?? '').toString();
    final toLabel = to == 'all' ? (ru ? 'всем' : 'all') : to;
    return '$name → $toLabel · $when';
  }

  String _folderOf(ReminderItem r) {
    final p = (r.placeLabel ?? '').toLowerCase();
    if (p == 'meds' || p == 'buy' || p == 'family' || p == 'other') return p;
    if (r.isMedicine) return 'meds';
    final t = r.title.toLowerCase();
    if (RegExp(r'лекарств|таблет|витамин|доза|pill|medicine').hasMatch(t)) {
      return 'meds';
    }
    if (RegExp(r'купить|магазин|хлеб|молоко|продукт|buy|shop').hasMatch(t)) {
      return 'buy';
    }
    if (RegExp(r'позвон|внук|внуч|сын|дочь|семь|мам|пап|call|family')
        .hasMatch(t)) {
      return 'family';
    }
    return 'other';
  }

  List<ReminderItem> get _filteredReminders {
    final list = widget.reminders.all;
    if (_folder == 'all') return list;
    return list.where((r) => _folderOf(r) == _folder).toList();
  }

  Future<void> _addReminderDialog() async {
    _addTitle.clear();
    _addTime.text = '09:00';
    var folder = _folder == 'all' ? 'other' : _folder;
    var daily = folder == 'meds';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => AlertDialog(
          title: Text(ru ? 'Новое напоминание' : 'New reminder'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: _addTitle,
                  decoration: InputDecoration(
                    labelText: ru ? 'Что напомнить?' : 'What to remind?',
                  ),
                  autofocus: true,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _addTime,
                  decoration: InputDecoration(
                    labelText: ru ? 'Время (ЧЧ:ММ)' : 'Time (HH:MM)',
                  ),
                  keyboardType: TextInputType.datetime,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: folder,
                  items: [
                    DropdownMenuItem(
                      value: 'meds',
                      child: Text(ru ? '💊 Лекарства' : '💊 Meds'),
                    ),
                    DropdownMenuItem(
                      value: 'buy',
                      child: Text(ru ? '🛒 Покупки' : '🛒 Shopping'),
                    ),
                    DropdownMenuItem(
                      value: 'family',
                      child: Text(ru ? '👨‍👩‍👧 Семья' : '👨‍👩‍👧 Family'),
                    ),
                    DropdownMenuItem(
                      value: 'other',
                      child: Text(ru ? '📌 Другое' : '📌 Other'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    setModal(() {
                      folder = v;
                      if (v == 'meds') daily = true;
                    });
                  },
                  decoration: InputDecoration(
                    labelText: ru ? 'Папка' : 'Folder',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(ru ? 'Каждый день' : 'Every day'),
                  value: daily,
                  onChanged: (v) => setModal(() => daily = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ru ? 'Отмена' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ru ? 'Создать' : 'Create'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final title = _addTitle.text.trim();
    if (title.isEmpty) return;
    final time = _addTime.text.trim();
    await widget.reminders.add(
      title: title,
      timeLabel: time.isEmpty ? null : time,
      isMedicine: folder == 'meds',
      placeLabel: folder,
      recurringDaily: daily,
      naggingEnabled: true,
    );
    if (!mounted) return;
    setState(() => _tick++);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ru ? 'Напоминание «$title» создано' : 'Reminder "$title" created',
        ),
      ),
    );
  }

  Future<void> _toggleReminder(ReminderItem r) async {
    if (r.isActive) {
      await widget.reminders.acknowledge(
        r.id,
        rollNextDay: r.recurringDaily || r.isMedicine,
      );
      if (r.isMedicine) {
        await widget.health.logMedication(name: r.title, taken: true);
        await widget.health.clearPendingMed();
        await widget.familyCloud.publishAlert(
          type: 'med_taken',
          messageRu: 'Лекарство принято: ${r.title}',
          messageEn: 'Medication taken: ${r.title}',
          severity: 'info',
        );
      }
    } else {
      await widget.reminders.toggle(r.id);
    }
    if (mounted) setState(() => _tick++);
  }

  // ——— UI building blocks ———

  Widget _header() {
    final name = widget.memory.userName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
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
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF141418),
                  ),
                ),
                Text(
                  name != null
                      ? (ru
                          ? '$name — голос, память, забота'
                          : '$name — voice care')
                      : s.appSubtitle,
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.black.withValues(alpha: 0.5),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: ru ? 'Подписка' : 'Plan',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      SubscriptionScreen(settings: widget.settings),
                ),
              );
            },
            icon: const Icon(Icons.card_membership_outlined,
                color: Color(0xFFE53935)),
          ),
        ],
      ),
    );
  }

  Widget _tabVoice() {
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _chatScroll,
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            children: [
              Center(
                child: Column(
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _busy ? null : _toggleVoice,
                        child: Ink(
                          width: 130,
                          height: 130,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _listening
                                  ? const Color(0xFF2563EB)
                                  : const Color(0xFF141418),
                              width: 3,
                            ),
                            color: _listening
                                ? const Color(0xFF2563EB).withValues(alpha: 0.08)
                                : Colors.white,
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.08),
                                blurRadius: 16,
                                offset: const Offset(0, 8),
                              ),
                            ],
                          ),
                          child: Center(
                            child: _busy
                                ? const SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                    ),
                                  )
                                : Icon(
                                    _listening
                                        ? Icons.mic_rounded
                                        : Icons.mic_none_rounded,
                                    size: 56,
                                    color: _listening
                                        ? const Color(0xFF2563EB)
                                        : const Color(0xFF141418),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _voiceStatus.isEmpty
                          ? (ru ? 'Нажмите и говорите' : 'Tap and speak')
                          : _voiceStatus,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_partial.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        _partial,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 15,
                          color: Colors.black.withValues(alpha: 0.45),
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Text(
                      ru
                          ? '«Напомни…» · «таблетки» · «мне нужна помощь»'
                          : '"Remind me…" · "pills" · "I need help"',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.black.withValues(alpha: 0.4),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              for (final m in _messages)
                Align(
                  alignment: m.isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    constraints: const BoxConstraints(maxWidth: 320),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: m.isUser
                          ? const Color(0xFF141418)
                          : const Color(0xFFF0F0F2),
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(18),
                        topRight: const Radius.circular(18),
                        bottomLeft: Radius.circular(m.isUser ? 18 : 4),
                        bottomRight: Radius.circular(m.isUser ? 4 : 18),
                      ),
                    ),
                    child: Text(
                      m.text,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: m.isUser ? Colors.white : const Color(0xFF141418),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.45,
                children: [
                  _QuickCard(
                    icon: '💊',
                    label: ru ? 'Лекарства' : 'Meds',
                    meta: ru ? 'Напоминание' : 'Reminder',
                    onTap: () {
                      setState(() {
                        _tab = 1;
                        _folder = 'meds';
                      });
                      _addReminderDialog();
                    },
                  ),
                  _QuickCard(
                    icon: '📞',
                    label: ru ? 'Семья' : 'Family',
                    meta: ru ? 'Связь' : 'Connect',
                    onTap: () => setState(() => _tab = 3),
                  ),
                  _QuickCard(
                    icon: '📅',
                    label: ru ? 'Ориентация' : 'Today',
                    meta: ru ? 'Дата и время' : 'Date & time',
                    onTap: () => unawaited(
                      _sendQuick(
                        ru ? 'Какой сегодня день?' : 'What day is it today?',
                      ),
                    ),
                  ),
                  _QuickCard(
                    icon: '🚨',
                    label: ru ? 'Помощь' : 'Help',
                    meta: 'SOS + geo',
                    onTap: () => setState(() => _tab = 2),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tabDeals() {
    final items = _filteredReminders;
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(
            children: [
              _FolderChip(
                label: ru ? 'Все' : 'All',
                selected: _folder == 'all',
                onTap: () => setState(() => _folder = 'all'),
              ),
              _FolderChip(
                label: ru ? '💊 Лекарства' : '💊 Meds',
                selected: _folder == 'meds',
                onTap: () => setState(() => _folder = 'meds'),
              ),
              _FolderChip(
                label: ru ? '🛒 Покупки' : '🛒 Shop',
                selected: _folder == 'buy',
                onTap: () => setState(() => _folder = 'buy'),
              ),
              _FolderChip(
                label: ru ? '👨‍👩‍👧 Семья' : '👨‍👩‍👧 Family',
                selected: _folder == 'family',
                onTap: () => setState(() => _folder = 'family'),
              ),
              _FolderChip(
                label: ru ? '📌 Другое' : '📌 Other',
                selected: _folder == 'other',
                onTap: () => setState(() => _folder = 'other'),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      ru
                          ? 'Нет напоминаний.\nСкажите: «Напомни купить хлеб в 18:00»\nили нажмите ➕'
                          : 'No reminders.\nSay: "Remind me at 6pm to buy bread"\nor tap ➕',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 16,
                        height: 1.4,
                        color: Colors.black.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final r = items[i];
                    final active = r.isActive;
                    final clock = r.scheduledAt != null
                        ? '${r.scheduledAt!.hour.toString().padLeft(2, '0')}:${r.scheduledAt!.minute.toString().padLeft(2, '0')}'
                        : (r.timeLabel ?? '');
                    final folderIcon = {
                      'meds': '💊',
                      'buy': '🛒',
                      'family': '👨‍👩‍👧',
                      'other': '📌',
                    }[_folderOf(r)]!;
                    return Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFEEEEF0)),
                      ),
                      child: Row(
                        children: [
                          // Tap = done / not done (not delete)
                          InkWell(
                            onTap: () => _toggleReminder(r),
                            borderRadius: BorderRadius.circular(20),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: active
                                      ? Colors.transparent
                                      : const Color(0xFF16A34A),
                                  border: Border.all(
                                    color: active
                                        ? const Color(0xFFDDDDDD)
                                        : const Color(0xFF16A34A),
                                    width: 2,
                                  ),
                                ),
                                child: active
                                    ? null
                                    : const Icon(Icons.check,
                                        size: 18, color: Colors.white),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: InkWell(
                              onTap: () => _toggleReminder(r),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '$folderIcon ${r.title}',
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800,
                                      decoration: active
                                          ? null
                                          : TextDecoration.lineThrough,
                                      color: active
                                          ? const Color(0xFF141418)
                                          : Colors.black45,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$clock · ${active ? (ru ? 'Ожидается' : 'Due') : (ru ? 'Готово' : 'Done')}'
                                    '${r.recurringDaily ? (ru ? ' · каждый день' : ' · daily') : ''}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color:
                                          Colors.black.withValues(alpha: 0.45),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Explicit delete — does not use parent InkWell
                          IconButton(
                            tooltip: ru ? 'Удалить' : 'Delete',
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Color(0xFFC62828),
                            ),
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: Text(
                                    ru ? 'Удалить напоминание?' : 'Delete reminder?',
                                  ),
                                  content: Text(r.title),
                                  actions: [
                                    TextButton(
                                      onPressed: () =>
                                          Navigator.pop(ctx, false),
                                      child: Text(ru ? 'Отмена' : 'Cancel'),
                                    ),
                                    FilledButton(
                                      style: FilledButton.styleFrom(
                                        backgroundColor:
                                            const Color(0xFFC62828),
                                      ),
                                      onPressed: () =>
                                          Navigator.pop(ctx, true),
                                      child: Text(ru ? 'Удалить' : 'Delete'),
                                    ),
                                  ],
                                ),
                              );
                              if (ok != true) return;
                              await widget.reminders.remove(r.id);
                              // Sync delete to family cloud immediately.
                              unawaited(widget.familyCloud.pushLocal());
                              if (mounted) setState(() => _tick++);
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
  }

  Widget _tabSos() {
    final contacts = widget.safety.emergencyContacts;
    final geo = widget.location;
    final maps = geo?.mapsUrl() ?? '';
    final geoLine = maps.isNotEmpty
        ? (ru ? '📍 Последняя гео: $maps' : '📍 Last geo: $maps')
        : (ru
            ? '📍 Гео: определится при SOS (нужно разрешение)'
            : '📍 Location: captured on SOS (permission needed)');

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        SizedBox(
          width: double.infinity,
          height: 88,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            onPressed: _sosBusy ? null : _triggerSos,
            child: _sosBusy
                ? const CircularProgressIndicator(color: Colors.white)
                : Text(
                    ru ? '🚨 ВЫЗВАТЬ ПОМОЩЬ' : '🚨 CALL FOR HELP',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF5F5F5),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFEEEEF0)),
          ),
          child: Text(geoLine, style: const TextStyle(fontSize: 15, height: 1.4)),
        ),
        const SizedBox(height: 18),
        Text(
          ru ? '📞 Контакты SOS' : '📞 SOS contacts',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        if (contacts.isEmpty)
          Text(
            ru
                ? 'Добавьте контакт в онбординге или голосом: «контакт дочь 8900…»'
                : 'Add a contact in setup or by voice: "contact daughter 555…"',
            style: TextStyle(color: Colors.black.withValues(alpha: 0.5)),
          ),
        for (final c in contacts)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFEEEEF0)),
              borderRadius: BorderRadius.circular(14),
              color: Colors.white,
            ),
            child: Row(
              children: [
                CircleAvatar(
                  backgroundColor: const Color(0xFFF5F5F5),
                  child: Text(
                    (c['name'] ?? '?').isNotEmpty
                        ? (c['name']![0]).toUpperCase()
                        : '?',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c['name'] ?? '',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        c['phone'] ?? '',
                        style: TextStyle(
                          fontSize: 14,
                          color: Colors.black.withValues(alpha: 0.45),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(
          ru
              ? 'Не 112. SOS уведомляет семью и открывает SMS контакту.'
              : 'Not emergency services. SOS notifies family and opens SMS.',
          style: TextStyle(
            fontSize: 13,
            color: Colors.black.withValues(alpha: 0.4),
          ),
        ),
      ],
    );
  }

  Widget _tabFamily() {
    final cg = CaregiverService(
      safety: widget.safety,
      health: widget.health,
      memory: widget.memory,
      tasks: widget.tasks,
      reminders: widget.reminders,
    );
    final status = cg.overallStatus(ru: ru);
    final summary = cg.dailySummary(ru: ru);
    final alerts = [
      ...widget.familyCloud.cloudAlerts,
      ...widget.safety.alerts,
    ];
    final critical = status.toLowerCase().contains('sos') ||
        status.toLowerCase().contains('вниман') ||
        status.toLowerCase().contains('attention');
    final color =
        critical ? const Color(0xFFC62828) : const Color(0xFF16A34A);
    final code = widget.pairing.householdCode;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: color,
                      ),
                    ),
                    Text(
                      ru
                          ? 'Последняя активность: ${widget.safety.minutesSinceActivity} мин. назад'
                          : 'Last activity: ${widget.safety.minutesSinceActivity} min ago',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.black.withValues(alpha: 0.5),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          ru ? '📊 Сводка' : '📊 Summary',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFEEEEF0)),
          ),
          child: Text(
            summary,
            style: const TextStyle(fontSize: 15, height: 1.45),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          ru ? '🔗 Код семьи' : '🔗 Family code',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFEEEEF0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                code.isEmpty
                    ? (ru ? 'Не подключён' : 'Not linked')
                    : code,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                code.isEmpty
                    ? (ru
                        ? 'Откройте «Устройства» и создайте или введите код'
                        : 'Open Devices to create or join a code')
                    : (ru
                        ? 'Второй телефон: роль «Ухаживающий» + этот код'
                        : 'Second phone: Caregiver role + this code'),
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.black.withValues(alpha: 0.5),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => DevicesScreen(
                        pairing: widget.pairing,
                        settings: widget.settings,
                        familyCloud: widget.familyCloud,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.phonelink_setup_rounded),
                label: Text(ru ? 'Устройства / код' : 'Devices / code'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          ru ? '💬 Сообщение семье' : '💬 Message family',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          ru
              ? 'Голосом: «отправь сообщение всем …» или «передай дочери …»'
              : 'Voice: "send message to everyone …"',
          style: TextStyle(
            fontSize: 13,
            color: Colors.black.withValues(alpha: 0.45),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: Text(ru ? 'Всем' : 'Everyone'),
              selected: _msgTo == 'all',
              onSelected: (_) => setState(() => _msgTo = 'all'),
              selectedColor: const Color(0xFF141418),
              labelStyle: TextStyle(
                color: _msgTo == 'all' ? Colors.white : null,
                fontWeight: FontWeight.w700,
              ),
            ),
            for (final d in widget.pairing.devices
                .where((d) => d.id != widget.pairing.localDeviceId))
              ChoiceChip(
                label: Text(d.name.isEmpty ? d.role : d.name),
                selected: _msgTo == d.id,
                onSelected: (_) => setState(() => _msgTo = d.id),
                selectedColor: const Color(0xFF141418),
                labelStyle: TextStyle(
                  color: _msgTo == d.id ? Colors.white : null,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _msgText,
                decoration: InputDecoration(
                  hintText: ru ? 'Текст сообщения…' : 'Message…',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  isDense: true,
                ),
                minLines: 1,
                maxLines: 3,
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFF141418),
              ),
              onPressed: () async {
                final t = _msgText.text.trim();
                if (t.isEmpty) return;
                final ok = await widget.familyCloud.sendFamilyMessage(
                  text: t,
                  to: _msgTo,
                  isVoice: false,
                );
                if (!mounted) return;
                _msgText.clear();
                setState(() => _tick++);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      ok
                          ? (ru ? 'Отправлено' : 'Sent')
                          : (ru
                              ? 'Не отправлено — код семьи / интернет'
                              : 'Failed — family code / network'),
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.send_rounded),
            ),
            IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
              ),
              tooltip: ru ? 'Голосом' : 'Voice',
              onPressed: () async {
                // Record one utterance and send as voice message
                if (!_voiceReady || _busy) return;
                setState(() {
                  _voiceStatus = ru ? 'Диктуйте сообщение…' : 'Dictate message…';
                  _listening = true;
                });
                await _voice.startListening(
                  localeId: ru ? 'ru_RU' : 'en_US',
                  onFinal: (text) async {
                    await _voice.stopListening();
                    final body = text.trim();
                    if (body.isEmpty) return;
                    final ok = await widget.familyCloud.sendFamilyMessage(
                      text: body,
                      to: _msgTo,
                      isVoice: true,
                    );
                    if (!mounted) return;
                    setState(() {
                      _listening = false;
                      _tick++;
                      _voiceStatus =
                          ru ? 'Нажмите и говорите' : 'Tap and speak';
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? (ru
                                  ? 'Голосовое отправлено: $body'
                                  : 'Voice sent: $body')
                              : (ru ? 'Не отправлено' : 'Not sent'),
                        ),
                      ),
                    );
                  },
                  onStatus: (st) {
                    if (st == 'done' || st == 'notListening') {
                      if (mounted) setState(() => _listening = false);
                    }
                  },
                );
              },
              icon: const Icon(Icons.mic_rounded),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              ru ? '📥 Входящие' : '📥 Inbox',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const Spacer(),
            TextButton(
              onPressed: () async {
                await widget.familyCloud.pullAndApply();
                if (mounted) setState(() => _tick++);
              },
              child: Text(ru ? 'Обновить' : 'Refresh'),
            ),
          ],
        ),
        if (widget.familyCloud.familyMessages.isEmpty && alerts.isEmpty)
          Text(
            ru
                ? 'Пока пусто. SOS и сообщения появятся здесь, даже если app был выключен — после открытия.'
                : 'Empty. SOS and messages appear here after open, even if app was closed.',
            style: TextStyle(color: Colors.black.withValues(alpha: 0.45)),
          ),
        for (final m in widget.familyCloud.familyMessages.take(20))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              (m['type'] ?? '') == 'sos'
                  ? Icons.sos
                  : (m['isVoice'] == true
                      ? Icons.record_voice_over
                      : Icons.chat_bubble_outline),
              color: (m['type'] ?? '') == 'sos'
                  ? const Color(0xFFE53935)
                  : const Color(0xFF141418),
            ),
            title: Text(
              '${m['text'] ?? ''}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _messageMeta(m),
              maxLines: 2,
            ),
            onTap: () {
              final text = (m['text'] ?? '').toString();
              if (text.isEmpty) return;
              unawaited(
                _voice.speak(text, language: ru ? 'ru-RU' : 'en-US'),
              );
            },
          ),
        for (final a in alerts.take(8))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.sos, color: Color(0xFFE53935)),
            title: Text(
              '${a['messageRu'] ?? a['messageEn'] ?? 'SOS'}',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text('${a['createdAt'] ?? a['type'] ?? ''}'),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // touch _tick for rebuilds after async
    final _ = _tick;

    final body = switch (_tab) {
      0 => _tabVoice(),
      1 => _tabDeals(),
      2 => _tabSos(),
      _ => _tabFamily(),
    };

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFB),
      body: SafeArea(
        child: Column(
          children: [
            _header(),
            Expanded(child: body),
          ],
        ),
      ),
      floatingActionButton: _tab == 1
          ? FloatingActionButton.extended(
              onPressed: _addReminderDialog,
              backgroundColor: const Color(0xFF141418),
              icon: const Icon(Icons.add),
              label: Text(ru ? 'Добавить' : 'Add'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.mic_none_rounded),
            selectedIcon: const Icon(Icons.mic_rounded),
            label: ru ? 'Голос' : 'Voice',
          ),
          NavigationDestination(
            icon: const Icon(Icons.checklist_outlined),
            selectedIcon: const Icon(Icons.checklist_rounded),
            label: ru ? 'Дела' : 'Tasks',
          ),
          NavigationDestination(
            icon: const Icon(Icons.sos_outlined),
            selectedIcon: const Icon(Icons.sos_rounded),
            label: 'SOS',
          ),
          NavigationDestination(
            icon: const Icon(Icons.family_restroom_outlined),
            selectedIcon: const Icon(Icons.family_restroom_rounded),
            label: ru ? 'Семья' : 'Family',
          ),
        ],
      ),
    );
  }
}

class _QuickCard extends StatelessWidget {
  const _QuickCard({
    required this.icon,
    required this.label,
    required this.meta,
    required this.onTap,
  });

  final String icon;
  final String label;
  final String meta;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE0E0E0)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(icon, style: const TextStyle(fontSize: 32)),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              Text(
                meta,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.black.withValues(alpha: 0.45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FolderChip extends StatelessWidget {
  const _FolderChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => onTap(),
        selectedColor: const Color(0xFF141418),
        labelStyle: TextStyle(
          color: selected ? Colors.white : const Color(0xFF141418),
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
