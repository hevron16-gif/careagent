import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_pairing_service.dart';
import '../services/family_cloud_service.dart';
import '../services/settings_service.dart';

/// Post-onboarding: create or join household (for kids setting up mom's phone).
class FamilySetupScreen extends StatefulWidget {
  const FamilySetupScreen({
    super.key,
    required this.pairing,
    required this.settings,
    required this.familyCloud,
    required this.onFinished,
  });

  final DevicePairingService pairing;
  final SettingsService settings;
  final FamilyCloudService familyCloud;
  final VoidCallback onFinished;

  @override
  State<FamilySetupScreen> createState() => _FamilySetupScreenState();
}

class _FamilySetupScreenState extends State<FamilySetupScreen> {
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  String _role = 'senior';
  bool _busy = false;
  String? _createdCode;
  String? _error;

  bool get _ru => widget.settings.isRu;

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.pairing.localName;
    _role = widget.pairing.localRole;
    if (widget.pairing.isLinked) {
      _createdCode = widget.pairing.householdCode;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await widget.settings.setFamilySetupDone(true);
    widget.onFinished();
  }

  Future<void> _create() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.pairing.setLocalName(_nameCtrl.text);
      await widget.pairing.setLocalRole(_role);
      final code = await widget.pairing.createHousehold();
      final ok = await widget.familyCloud.createOrJoinCloud(create: true);
      widget.familyCloud.startPolling();
      if (!mounted) return;
      setState(() {
        _createdCode = code;
        _busy = false;
        if (!ok) {
          _error = _ru
              ? 'Код создан локально. Облако пока недоступно — повторите позже в «Устройства».'
              : 'Code created locally. Cloud unavailable — retry in Devices later.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _join() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.pairing.setLocalName(_nameCtrl.text);
      await widget.pairing.setLocalRole(_role);
      final ok = await widget.pairing.joinHousehold(_codeCtrl.text);
      if (!ok) {
        setState(() {
          _busy = false;
          _error = _ru ? 'Неверный код' : 'Invalid code';
        });
        return;
      }
      final cloudOk = await widget.familyCloud.createOrJoinCloud(create: false);
      widget.familyCloud.startPolling();
      if (!mounted) return;
      setState(() {
        _createdCode = widget.pairing.householdCode;
        _busy = false;
        if (!cloudOk) {
          _error = _ru
              ? 'Код принят. Облако синхронизируется при сети.'
              : 'Code accepted. Cloud will sync when online.';
        }
      });
      await _finish();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ru = _ru;
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFB),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
          children: [
            Text(
              ru ? 'Семья CareAgent' : 'CareAgent family',
              style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(
              ru
                  ? 'Этот шаг для детей: свяжите телефон мамы с вашим. '
                      'Один код — общие напоминания, задачи и SOS.'
                  : 'For adult children: link mom\'s phone with yours. '
                      'One code shares reminders, tasks and SOS.',
              style: TextStyle(
                fontSize: 16,
                height: 1.4,
                color: Colors.black.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(
                labelText: ru ? 'Имя устройства' : 'Device name',
                hintText: ru ? 'Телефон мамы' : "Mom's phone",
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _role,
              decoration: InputDecoration(
                labelText: ru ? 'Кто это' : 'Role',
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: 'senior',
                  child: Text(ru ? 'Пожилой (основной)' : 'Senior (primary)'),
                ),
                DropdownMenuItem(
                  value: 'caregiver',
                  child: Text(ru ? 'Ухаживающий (сын/дочь)' : 'Caregiver'),
                ),
                DropdownMenuItem(
                  value: 'tablet',
                  child: Text(ru ? 'Планшет дома' : 'Home tablet'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (v) {
                      if (v != null) setState(() => _role = v);
                    },
            ),
            const SizedBox(height: 20),
            if (_createdCode != null) ...[
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFEBEE),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE53935)),
                ),
                child: Column(
                  children: [
                    Text(
                      ru ? 'Код семьи' : 'Family code',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      _createdCode!,
                      style: const TextStyle(
                        fontSize: 36,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 4,
                        color: Color(0xFFE53935),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      ru
                          ? 'Отправьте код сыну/дочери (WhatsApp). '
                              'На их телефоне: CareAgent → Устройства → ввести код.'
                          : 'Send this code to family. On their phone: Devices → enter code.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14, height: 1.35),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _createdCode!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(ru ? 'Код скопирован' : 'Code copied'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy),
                      label: Text(ru ? 'Копировать код' : 'Copy code'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _finish,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: const Color(0xFF141418),
                ),
                child: Text(
                  ru ? 'Готово — открыть CareAgent' : 'Done — open CareAgent',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ] else ...[
              FilledButton(
                onPressed: _busy ? null : _create,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: const Color(0xFFE53935),
                ),
                child: _busy
                    ? const SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        ru
                            ? '1. Создать семью (телефон мамы)'
                            : '1. Create family (senior phone)',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
              ),
              const SizedBox(height: 20),
              Text(
                ru ? 'Или подключить второе устройство' : 'Or join with a code',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _codeCtrl,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: ru ? 'Код семьи' : 'Family code',
                  hintText: 'ABC123',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: _busy ? null : _join,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: Text(
                  ru
                      ? '2. Войти по коду (телефон детей)'
                      : '2. Join with code (caregiver)',
                ),
              ),
              const SizedBox(height: 16),
              TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        await _finish();
                      },
                child: Text(
                  ru ? 'Пропустить — настроить позже' : 'Skip — set up later',
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: Color(0xFFC62828), fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
