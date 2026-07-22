import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

/// Activity patterns, scam detection, emergency contacts, check-ins.
class SafetyService {
  static const _boxName = 'safety_v1';
  final _uuid = const Uuid();
  late Box _box;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
    await touchActivity();
  }

  // ——— Activity / patterns ———

  DateTime get lastActivityAt {
    final raw = _box.get('lastActivityAt') as String?;
    return DateTime.tryParse(raw ?? '') ?? DateTime.now();
  }

  Future<void> touchActivity() async {
    await _box.put('lastActivityAt', DateTime.now().toIso8601String());
  }

  /// Minutes since last user interaction.
  int get minutesSinceActivity =>
      DateTime.now().difference(lastActivityAt).inMinutes;

  /// True if inactive too long during daytime (default 4h).
  bool get needsWellnessCheck {
    final now = DateTime.now();
    // Daytime 8–21
    if (now.hour < 8 || now.hour >= 21) return false;
    final threshold =
        (_box.get('inactivityMinutes', defaultValue: 240) as num).toInt();
    return minutesSinceActivity >= threshold;
  }

  DateTime? get lastWellnessPromptAt {
    final raw = _box.get('lastWellnessPromptAt') as String?;
    return DateTime.tryParse(raw ?? '');
  }

  Future<void> markWellnessPrompted() async {
    await _box.put('lastWellnessPromptAt', DateTime.now().toIso8601String());
  }

  bool get shouldPromptWellness {
    if (!needsWellnessCheck) return false;
    final last = lastWellnessPromptAt;
    if (last == null) return true;
    return DateTime.now().difference(last).inMinutes >= 90;
  }

  // ——— Emergency contacts ———

  List<Map<String, String>> get emergencyContacts {
    final raw = _box.get('emergencyContacts');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) {
        return e.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
      return <String, String>{};
    }).where((m) => m['name'] != null).toList();
  }

  Future<void> setEmergencyContacts(List<Map<String, String>> list) async {
    await _box.put('emergencyContacts', list);
  }

  Future<void> addEmergencyContact({
    required String name,
    String phone = '',
    String relation = '',
  }) async {
    final list = emergencyContacts.map((e) => Map<String, String>.from(e)).toList();
    list.add({
      'id': _uuid.v4(),
      'name': name.trim(),
      'phone': phone.trim(),
      'relation': relation.trim(),
    });
    await setEmergencyContacts(list);
  }

  Future<void> removeEmergencyContact(String id) async {
    final list = emergencyContacts.where((c) => c['id'] != id).toList();
    await setEmergencyContacts(list);
  }

  // ——— Alerts feed (for caregiver) ———

  List<Map<String, dynamic>> get alerts {
    final raw = _box.get('alerts');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) return Map<String, dynamic>.from(e);
      return <String, dynamic>{};
    }).where((m) => m.isNotEmpty).toList()
      ..sort((a, b) => (b['at'] ?? '').toString().compareTo((a['at'] ?? '').toString()));
  }

  Future<void> addAlert({
    required String type,
    required String messageRu,
    required String messageEn,
    String severity = 'info', // info | warn | critical
  }) async {
    final list = alerts.map((e) => Map<String, dynamic>.from(e)).toList();
    list.insert(0, {
      'id': _uuid.v4(),
      'type': type,
      'messageRu': messageRu,
      'messageEn': messageEn,
      'severity': severity,
      'at': DateTime.now().toIso8601String(),
      'read': false,
    });
    while (list.length > 100) {
      list.removeLast();
    }
    await _box.put('alerts', list);
  }

  Future<void> markAlertsRead() async {
    final list = alerts.map((e) {
      final m = Map<String, dynamic>.from(e);
      m['read'] = true;
      return m;
    }).toList();
    await _box.put('alerts', list);
  }

  int get unreadCritical =>
      alerts.where((a) => a['read'] != true && a['severity'] == 'critical').length;

  // ——— Scam phrases ———

  static const scamPhrasesRu = [
    'срочно переведите',
    'перевод денег',
    'код из смс',
    'назовите код',
    'ваш счёт заблокирован',
    'вы выиграли',
    'пришлите деньги',
    'банковская служба безопасности',
    'переведите на карту',
    'криптовалют',
  ];

  static const scamPhrasesEn = [
    'urgently transfer',
    'send money now',
    'sms code',
    'account locked',
    'you won',
    'gift card',
    'wire transfer',
    'bank security',
    'crypto wallet',
  ];

  /// Returns warning text if scam-like phrases found, else null.
  String? detectScam(String text, {required bool ru}) {
    final lower = text.toLowerCase();
    final phrases = ru ? scamPhrasesRu : scamPhrasesEn;
    for (final p in phrases) {
      if (lower.contains(p)) {
        return ru
            ? 'Осторожно: похоже на мошенничество («$p»). '
                'Не переводите деньги и не называйте коды. '
                'Лучше перезвоните близким или в банк по номеру с карты.'
            : 'Caution: this may be a scam ("$p"). '
                'Do not send money or share codes. '
                'Call family or your bank using the number on your card.';
      }
    }
    return null;
  }

  // ——— Privacy / intervention level ———

  /// minimal | normal | detailed
  String get interventionLevel =>
      (_box.get('interventionLevel', defaultValue: 'normal') as String);

  Future<void> setInterventionLevel(String level) async {
    final l = level.toLowerCase();
    if (l.contains('миним') || l.contains('minimal') || l.contains('важн')) {
      await _box.put('interventionLevel', 'minimal');
    } else if (l.contains('подроб') || l.contains('detail') || l.contains('всё')) {
      await _box.put('interventionLevel', 'detailed');
    } else {
      await _box.put('interventionLevel', 'normal');
    }
  }

  bool get notificationsAllowed =>
      _box.get('notificationsAllowed', defaultValue: true) as bool;

  Future<void> setNotificationsAllowed(bool v) async {
    await _box.put('notificationsAllowed', v);
  }

  bool get caregiverAccessAllowed =>
      _box.get('caregiverAccessAllowed', defaultValue: true) as bool;

  Future<void> setCaregiverAccessAllowed(bool v) async {
    await _box.put('caregiverAccessAllowed', v);
  }

  String statusForCaregiver({required bool ru}) {
    final inactive = minutesSinceActivity;
    final critical = unreadCritical;
    if (critical > 0) {
      return ru ? 'Требуется внимание (SOS/критично)' : 'Needs attention (SOS/critical)';
    }
    if (inactive >= 240 && DateTime.now().hour >= 8 && DateTime.now().hour < 21) {
      return ru ? 'Есть отклонения в активности' : 'Activity pattern unusual';
    }
    return ru ? 'Всё в норме' : 'All good';
  }
}
