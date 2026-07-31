import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

/// Medications log + vitals (pressure, sugar) for elderly care brief.
class HealthService {
  static const _boxName = 'health_v1';
  final _uuid = const Uuid();
  late Box _box;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  // ——— Medication log ———

  List<Map<String, dynamic>> get medLogs {
    final raw = _box.get('medLogs');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) return Map<String, dynamic>.from(e);
      return <String, dynamic>{};
    }).where((m) => m.isNotEmpty).toList()
      ..sort((a, b) => (b['at'] ?? '').toString().compareTo((a['at'] ?? '').toString()));
  }

  Future<void> logMedication({
    required String name,
    required bool taken,
    String? reason,
  }) async {
    final list = medLogs.map((e) => Map<String, dynamic>.from(e)).toList();
    list.insert(0, {
      'id': _uuid.v4(),
      'name': name,
      'taken': taken,
      'reason': reason ?? '',
      'at': DateTime.now().toIso8601String(),
    });
    while (list.length > 200) {
      list.removeLast();
    }
    await _box.put('medLogs', list);
  }

  List<Map<String, dynamic>> medLogsToday() {
    final now = DateTime.now();
    return medLogs.where((m) {
      final at = DateTime.tryParse(m['at']?.toString() ?? '');
      if (at == null) return false;
      return at.year == now.year && at.month == now.month && at.day == now.day;
    }).toList();
  }

  String doctorReport({required bool ru, int days = 7}) {
    final since = DateTime.now().subtract(Duration(days: days));
    final logs = medLogs.where((m) {
      final at = DateTime.tryParse(m['at']?.toString() ?? '');
      return at != null && at.isAfter(since);
    }).toList();
    final taken = logs.where((m) => m['taken'] == true).length;
    final skipped = logs.where((m) => m['taken'] != true).length;
    final vitals = vitalsSince(since);

    if (ru) {
      final buf = StringBuffer(
        'Отчёт за $days дн.: принято $taken, пропущено $skipped.\n',
      );
      for (final m in logs.take(12)) {
        final t = m['taken'] == true ? 'принял' : 'пропустил';
        final why = (m['reason']?.toString().isNotEmpty == true)
            ? ' (${m['reason']})'
            : '';
        buf.writeln('• ${m['name']}: $t$why — ${_shortTime(m['at'])}');
      }
      if (vitals.isNotEmpty) {
        buf.writeln('Показатели:');
        for (final v in vitals.take(8)) {
          buf.writeln('• ${v['label']} — ${_shortTime(v['at'])}');
        }
      }
      buf.writeln(
        'Это не медицинская консультация. При ухудшении — к врачу.',
      );
      return buf.toString().trim();
    }

    final buf = StringBuffer(
      'Report ($days d): taken $taken, skipped $skipped.\n',
    );
    for (final m in logs.take(12)) {
      final t = m['taken'] == true ? 'taken' : 'skipped';
      buf.writeln('• ${m['name']}: $t — ${_shortTime(m['at'])}');
    }
    if (vitals.isNotEmpty) {
      buf.writeln('Vitals:');
      for (final v in vitals.take(8)) {
        buf.writeln('• ${v['label']} — ${_shortTime(v['at'])}');
      }
    }
    buf.writeln('Not medical advice. See a doctor if condition worsens.');
    return buf.toString().trim();
  }

  // ——— Vitals ———

  List<Map<String, dynamic>> get vitals {
    final raw = _box.get('vitals');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) return Map<String, dynamic>.from(e);
      return <String, dynamic>{};
    }).where((m) => m.isNotEmpty).toList()
      ..sort((a, b) => (b['at'] ?? '').toString().compareTo((a['at'] ?? '').toString()));
  }

  List<Map<String, dynamic>> vitalsSince(DateTime since) {
    return vitals.where((m) {
      final at = DateTime.tryParse(m['at']?.toString() ?? '');
      return at != null && at.isAfter(since);
    }).toList();
  }

  Future<Map<String, dynamic>?> recordFromSpeech(
    String text, {
    required bool ru,
  }) async {
    final lower = text.toLowerCase();

    // Pressure: 130/80 or 130 на 80
    final bp = RegExp(
      r'(?:давлен[иьяе]*\s*)?(\d{2,3})\s*(?:на|/|\\)\s*(\d{2,3})',
      caseSensitive: false,
    ).firstMatch(lower);
    if (bp != null ||
        lower.contains('давлен') &&
            RegExp(r'\d{2,3}').hasMatch(lower)) {
      final m = bp ??
          RegExp(r'(\d{2,3})\s*(?:на|/)\s*(\d{2,3})').firstMatch(lower);
      if (m != null) {
        final sys = int.tryParse(m.group(1)!);
        final dia = int.tryParse(m.group(2)!);
        if (sys != null && dia != null) {
          final entry = {
            'id': _uuid.v4(),
            'type': 'bp',
            'systolic': sys,
            'diastolic': dia,
            'label': ru ? 'Давление $sys/$dia' : 'BP $sys/$dia',
            'at': DateTime.now().toIso8601String(),
          };
          await _saveVital(entry);
          return entry;
        }
      }
    }

    // Sugar: сахар 6.5 / sugar 120
    final sugar = RegExp(
      r'(?:сахар|глюкоз|sugar|glucose)\s*[:=]?\s*(\d+[.,]?\d*)',
      caseSensitive: false,
    ).firstMatch(lower);
    if (sugar != null) {
      final val = double.tryParse(sugar.group(1)!.replaceAll(',', '.'));
      if (val != null) {
        final entry = {
          'id': _uuid.v4(),
          'type': 'sugar',
          'value': val,
          'label': ru ? 'Сахар $val' : 'Sugar $val',
          'at': DateTime.now().toIso8601String(),
        };
        await _saveVital(entry);
        return entry;
      }
    }

    return null;
  }

  Future<void> _saveVital(Map<String, dynamic> entry) async {
    final list = vitals.map((e) => Map<String, dynamic>.from(e)).toList();
    list.insert(0, entry);
    while (list.length > 200) {
      list.removeLast();
    }
    await _box.put('vitals', list);
  }

  String vitalsBrief({required bool ru}) {
    final v = vitals;
    if (v.isEmpty) {
      return ru
          ? 'Показателей пока нет. Скажите: «давление 130 на 80».'
          : 'No vitals yet. Say: "blood pressure 130 over 80".';
    }
    final buf = StringBuffer(ru ? 'Последние показатели:\n' : 'Latest vitals:\n');
    for (final e in v.take(5)) {
      buf.writeln('• ${e['label']} (${_shortTime(e['at'])})');
    }
    return buf.toString().trim();
  }

  String _shortTime(dynamic iso) {
    final at = DateTime.tryParse(iso?.toString() ?? '');
    if (at == null) return '';
    final d =
        '${at.day.toString().padLeft(2, '0')}.${at.month.toString().padLeft(2, '0')}';
    final t =
        '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    return '$d $t';
  }

  /// Pending med reminder name waiting for "принял".
  String? get pendingMedConfirm =>
      _box.get('pendingMedConfirm') as String?;

  Future<void> setPendingMedConfirm(String? name) async {
    if (name == null || name.isEmpty) {
      await _box.delete('pendingMedConfirm');
    } else {
      await _box.put('pendingMedConfirm', name);
    }
  }

  /// Linked [ReminderItem.id] currently being nagged.
  String? get pendingReminderId => _box.get('pendingReminderId') as String?;

  Future<void> setPendingReminderId(String? id) async {
    if (id == null || id.isEmpty) {
      await _box.delete('pendingReminderId');
    } else {
      await _box.put('pendingReminderId', id);
    }
  }

  Future<void> clearPendingMed() async {
    await setPendingMedConfirm(null);
    await setPendingReminderId(null);
  }

  /// Pulse / HR from speech or wearable bridge.
  Future<Map<String, dynamic>?> recordPulse(
    int bpm, {
    required bool ru,
    String source = 'voice',
  }) async {
    if (bpm < 30 || bpm > 230) return null;
    final entry = {
      'id': _uuid.v4(),
      'type': 'hr',
      'bpm': bpm,
      'source': source,
      'label': ru ? 'Пульс $bpm' : 'HR $bpm',
      'at': DateTime.now().toIso8601String(),
    };
    await _saveVital(entry);
    return entry;
  }
}
