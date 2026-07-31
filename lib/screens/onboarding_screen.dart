import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/memory_service.dart';
import '../services/safety_service.dart';
import '../services/settings_service.dart';
import '../services/voice_service.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.memory,
    required this.settings,
    required this.safety,
    required this.onFinished,
  });

  final MemoryService memory;
  final SettingsService settings;
  final SafetyService safety;
  final VoidCallback onFinished;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _page = PageController();
  final _nameCtrl = TextEditingController();
  final _memberCtrl = TextEditingController();
  final _contactNameCtrl = TextEditingController();
  final _contactPhoneCtrl = TextEditingController();
  late final VoiceService _voice;

  int _index = 0;
  bool _speaking = false;
  late String _lang; // en | es | ru
  late List<String> _members;
  bool _remindersOn = true;

  bool get _isRu => _lang == 'ru';

  @override
  void initState() {
    super.initState();
    _lang = widget.settings.languageCode;
    if (_lang != 'es' && _lang != 'ru') _lang = 'en';
    _members = List<String>.from(widget.memory.familyMembers);
    _voice = VoiceService(settings: widget.settings);
    _voice.init();
    WidgetsBinding.instance.addPostFrameCallback((_) => _speakStep());
  }

  @override
  void dispose() {
    _page.dispose();
    _nameCtrl.dispose();
    _memberCtrl.dispose();
    _contactNameCtrl.dispose();
    _contactPhoneCtrl.dispose();
    _voice.dispose();
    super.dispose();
  }

  AppStrings get s => AppStrings.ofLang(_lang);

  Future<void> _speakStep() async {
    final lines = switch (_lang) {
      'ru' => [
          'Здравствуйте. Я CareAgent. Настроим голосом и крупными кнопками. Сначала язык.',
          'Как вас зовут? Введите имя или пропустите.',
          'Кто в вашей семье? Добавьте близких.',
          'Кого звать при SOS? Имя и телефон экстренного контакта.',
          'Включить мягкие напоминания о делах и лекарствах?',
          'Готово. Скажите «мне нужна помощь» или нажмите SOS. Я рядом.',
        ],
      'es' => [
          'Hola. Soy CareAgent. Configuramos con voz y botones grandes. Primero el idioma.',
          '¿Cómo se llama? Escriba su nombre o omita.',
          '¿Quién está en su familia? Agregue seres queridos.',
          '¿A quién llamar en SOS? Nombre y teléfono de emergencia.',
          '¿Activar recordatorios suaves de tareas y medicamentos?',
          'Listo. Diga «necesito ayuda» o pulse SOS. Estoy aquí.',
        ],
      _ => [
          'Hello. I am CareAgent. We set up with voice and large buttons. First, language.',
          'What is your name? Type it or skip.',
          'Who is in your family? Add loved ones.',
          'Who should we call on SOS? Name and phone of an emergency contact.',
          'Enable gentle reminders for tasks and medications?',
          'Done. Say "I need help" or press SOS. I am here.',
        ],
    };
    if (_index < 0 || _index >= lines.length) return;
    setState(() => _speaking = true);
    await _voice.setLocale(widget.settings.speechLocaleId);
    await _voice.speak(
      lines[_index],
      language: _lang == 'ru'
          ? 'ru-RU'
          : _lang == 'es'
              ? 'es-US'
              : 'en-US',
    );
    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _go(int i) async {
    await _voice.stopSpeaking();
    setState(() => _index = i);
    await _page.animateToPage(
      i,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
    );
    await _speakStep();
  }

  Future<void> _finish() async {
    final name = _nameCtrl.text.trim();
    if (name.isNotEmpty) {
      await widget.memory.setUserName(name);
    }
    await widget.memory.setFamilyMembers(_members);
    final cName = _contactNameCtrl.text.trim();
    final cPhone = _contactPhoneCtrl.text.trim();
    if (cName.isNotEmpty) {
      await widget.safety.addEmergencyContact(name: cName, phone: cPhone);
    }
    await widget.settings.setLanguageCode(_lang);
    await widget.settings.setRemindersEnabled(_remindersOn);
    await widget.settings.setOnboardingDone(true);
    await _voice.stopSpeaking();
    widget.onFinished();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFB),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  const Text(
                    'CareAgent',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  if (_speaking)
                    const Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: Icon(Icons.volume_up_rounded, color: Color(0xFFE53935)),
                    ),
                  TextButton(
                    onPressed: _finish,
                    child: Text(s.skip),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _page,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _langPage(),
                  _namePage(),
                  _familyPage(),
                  _contactPage(),
                  _remindersPage(),
                  _donePage(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Row(
                children: [
                  ...List.generate(6, (i) {
                    return Expanded(
                      child: Container(
                        height: 4,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: i <= _index
                              ? const Color(0xFFE53935)
                              : const Color(0xFFE0E0E4),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required String title, required String body, required Widget child}) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            body,
            style: TextStyle(
              fontSize: 16,
              height: 1.35,
              color: Colors.black.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 28),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _langPage() {
    return _card(
      title: s.language,
      body: s.usMarketHint,
      child: Column(
        children: [
          _choice(
            selected: _lang == 'en',
            label: 'English (US)',
            onTap: () async {
              setState(() => _lang = 'en');
              await widget.settings.setLanguageCode('en');
              await _speakStep();
            },
          ),
          const SizedBox(height: 12),
          _choice(
            selected: _lang == 'es',
            label: 'Español (US)',
            onTap: () async {
              setState(() => _lang = 'es');
              await widget.settings.setLanguageCode('es');
              await _speakStep();
            },
          ),
          const SizedBox(height: 12),
          _choice(
            selected: _lang == 'ru',
            label: 'Русский',
            onTap: () async {
              setState(() => _lang = 'ru');
              await widget.settings.setLanguageCode('ru');
              await _speakStep();
            },
          ),
          const Spacer(),
          FilledButton(
            onPressed: () => _go(1),
            style: _btnStyle,
            child: Text(s.next),
          ),
        ],
      ),
    );
  }

  Widget _namePage() {
    return _card(
      title: _isRu ? 'Как вас зовут?' : 'Your name',
      body: _isRu
          ? 'Агент будет обращаться к вам по имени.'
          : 'The agent will address you by name.',
      child: Column(
        children: [
          TextField(
            controller: _nameCtrl,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(fontSize: 18),
            decoration: InputDecoration(
              hintText: _isRu ? 'Имя' : 'Name',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const Spacer(),
          FilledButton(
            onPressed: () => _go(2),
            style: _btnStyle,
            child: Text(s.next),
          ),
        ],
      ),
    );
  }

  Widget _familyPage() {
    return _card(
      title: _isRu ? 'Семья' : 'Family',
      body: _isRu
          ? 'Добавьте участников — задачи и лекарства можно распределять.'
          : 'Add members — tasks and meds can be shared.',
      child: Column(
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _members.map((m) {
              return Chip(
                label: Text(m),
                deleteIcon: const Icon(Icons.close, size: 16),
                onDeleted: m == 'Я'
                    ? null
                    : () => setState(() => _members.remove(m)),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _memberCtrl,
                  decoration: InputDecoration(
                    hintText: _isRu ? 'Новый участник' : 'New member',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: () {
                  final v = _memberCtrl.text.trim();
                  if (v.isEmpty) return;
                  setState(() {
                    if (!_members.contains(v)) _members.add(v);
                    _memberCtrl.clear();
                  });
                },
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          const Spacer(),
          FilledButton(
            onPressed: () => _go(3),
            style: _btnStyle,
            child: Text(s.next),
          ),
        ],
      ),
    );
  }

  Widget _contactPage() {
    return _card(
      title: _isRu ? 'SOS-контакт' : 'SOS contact',
      body: _isRu
          ? 'Кого звать при тревоге. Можно добавить позже голосом: «контакт дочь 8900…».'
          : 'Who to reach in SOS. You can add later by voice: "contact daughter 555…".',
      child: Column(
        children: [
          TextField(
            controller: _contactNameCtrl,
            textCapitalization: TextCapitalization.words,
            style: const TextStyle(fontSize: 18),
            decoration: InputDecoration(
              hintText: _isRu ? 'Имя (дочь, сын…)' : 'Name (daughter, son…)',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _contactPhoneCtrl,
            keyboardType: TextInputType.phone,
            style: const TextStyle(fontSize: 18),
            decoration: InputDecoration(
              hintText: _isRu ? 'Телефон' : 'Phone',
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          const Spacer(),
          FilledButton(
            onPressed: () => _go(4),
            style: _btnStyle,
            child: Text(s.next),
          ),
        ],
      ),
    );
  }

  Widget _remindersPage() {
    return _card(
      title: _isRu ? 'Напоминания' : 'Reminders',
      body: _isRu
          ? 'Агент может вести напоминания о делах и лекарствах (локально).'
          : 'The agent can keep local reminders for tasks and medications.',
      child: Column(
        children: [
          SwitchListTile(
            value: _remindersOn,
            onChanged: (v) => setState(() => _remindersOn = v),
            title: Text(
              _isRu ? 'Включить напоминания' : 'Enable reminders',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              _isRu
                  ? 'Можно сказать: «добавь напоминание на 18:00 …»'
                  : 'You can say: "add reminder at 18:00 …"',
            ),
          ),
          const Spacer(),
          FilledButton(
            onPressed: () => _go(5),
            style: _btnStyle,
            child: Text(s.next),
          ),
        ],
      ),
    );
  }

  Widget _donePage() {
    return _card(
      title: _isRu ? 'Всё готово' : 'You are ready',
      body: _isRu
          ? 'Большая красная кнопка — SOS. Голос, напоминания, лекарства и код семьи. Готово.'
          : 'Big red button is SOS. Voice, reminders, meds, and family code. You are ready.',
      child: Column(
        children: [
          const Icon(Icons.favorite_rounded, size: 72, color: Color(0xFFE53935)),
          const Spacer(),
          FilledButton(
            onPressed: _finish,
            style: _btnStyle,
            child: Text(s.done),
          ),
        ],
      ),
    );
  }

  Widget _choice({
    required bool selected,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: selected ? const Color(0xFFE53935) : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? const Color(0xFFE53935) : const Color(0xFFE6E6EA),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : const Color(0xFF141418),
            ),
          ),
        ),
      ),
    );
  }

  ButtonStyle get _btnStyle => FilledButton.styleFrom(
        backgroundColor: const Color(0xFF141418),
        minimumSize: const Size.fromHeight(52),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      );
}
