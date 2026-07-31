import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

/// Smart band / watch pairing + vitals intake (pulse etc.).
///
/// Full brand BLE (Mi Band, Samsung, Apple) needs Health Connect / vendor SDKs.
/// Here we store a paired device profile and accept HR/steps from:
/// - voice («пульс 72», «браслет 80»)
/// - manual UI
/// - future Health Connect bridge
class WearableService {
  static const _boxName = 'wearable_v1';
  final _uuid = const Uuid();
  late Box _box;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  bool get isPaired => pairedName.trim().isNotEmpty;

  String get pairedName => (_box.get('pairedName') as String?) ?? '';
  String get pairedKind => (_box.get('pairedKind') as String?) ?? 'band';
  String? get pairedId => _box.get('pairedId') as String?;

  Future<void> pair({
    required String name,
    String kind = 'band',
  }) async {
    await _box.put('pairedName', name.trim());
    await _box.put('pairedKind', kind);
    await _box.put('pairedId', _uuid.v4());
    await _box.put('pairedAt', DateTime.now().toIso8601String());
  }

  Future<void> unpair() async {
    await _box.delete('pairedName');
    await _box.delete('pairedKind');
    await _box.delete('pairedId');
    await _box.delete('pairedAt');
  }

  List<Map<String, dynamic>> get heartRateLog {
    final raw = _box.get('hrLog');
    if (raw is! List) return [];
    return raw
        .map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{})
        .where((m) => m.isNotEmpty)
        .toList()
      ..sort((a, b) =>
          (b['at'] ?? '').toString().compareTo((a['at'] ?? '').toString()));
  }

  Future<Map<String, dynamic>> recordHeartRate(
    int bpm, {
    String source = 'manual',
  }) async {
    final entry = {
      'id': _uuid.v4(),
      'bpm': bpm,
      'source': source,
      'device': pairedName.isEmpty ? source : pairedName,
      'at': DateTime.now().toIso8601String(),
    };
    final list = heartRateLog.map((e) => Map<String, dynamic>.from(e)).toList();
    list.insert(0, entry);
    while (list.length > 300) {
      list.removeLast();
    }
    await _box.put('hrLog', list);
    await _box.put('lastBpm', bpm);
    await _box.put('lastBpmAt', entry['at']);
    return entry;
  }

  int? get lastBpm => (_box.get('lastBpm') as num?)?.toInt();

  DateTime? get lastBpmAt {
    final raw = _box.get('lastBpmAt') as String?;
    return DateTime.tryParse(raw ?? '');
  }

  /// Parse «пульс 72», «ЧСС 80», «heart rate 65», «браслет 90».
  int? parseHeartRateSpeech(String text) {
    final lower = text.toLowerCase();
    final m = RegExp(
      r'(?:пульс|чсс|сердц|heart\s*rate|hr|bpm|браслет|часы|band|watch)\s*[:=]?\s*(\d{2,3})',
      caseSensitive: false,
    ).firstMatch(lower);
    if (m != null) {
      final v = int.tryParse(m.group(1)!);
      if (v != null && v >= 30 && v <= 230) return v;
    }
    // bare «пульс семьдесят» is too hard without NLP — skip
    return null;
  }

  /// Simple non-medical analysis.
  ({String severity, String messageRu, String messageEn}) analyzeBpm(int bpm) {
    if (bpm >= 120) {
      return (
        severity: 'warn',
        messageRu:
            'Пульс $bpm — высокий. Это не диагноз. При плохом самочувствии — к врачу или 103.',
        messageEn:
            'Heart rate $bpm is high. Not a diagnosis. If unwell — see a doctor or emergency.',
      );
    }
    if (bpm <= 45) {
      return (
        severity: 'warn',
        messageRu:
            'Пульс $bpm — низкий. Это не диагноз. Если кружится голова — отдохните и вызовите помощь при необходимости.',
        messageEn:
            'Heart rate $bpm is low. Not a diagnosis. If dizzy — rest; seek help if needed.',
      );
    }
    if (bpm >= 100) {
      return (
        severity: 'info',
        messageRu: 'Пульс $bpm — учащённый. Спокойно отдохните, попейте воды.',
        messageEn: 'Heart rate $bpm is elevated. Rest and hydrate.',
      );
    }
    return (
      severity: 'ok',
      messageRu: 'Пульс $bpm — в обычном спокойном диапазоне (не медоценка).',
      messageEn: 'Heart rate $bpm looks in a calm range (not medical advice).',
    );
  }

  String brief({required bool ru}) {
    if (!isPaired && lastBpm == null) {
      return ru
          ? 'Браслет/часы: не сопряжены. Скажите «подключи браслет Mi Band» или «пульс 72».'
          : 'Wearable: not paired. Say "pair band Mi Band" or "heart rate 72".';
    }
    final name = isPaired ? pairedName : (ru ? 'ручной ввод' : 'manual');
    final bpm = lastBpm;
    final at = lastBpmAt;
    final t = at == null
        ? ''
        : ' (${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')})';
    if (bpm == null) {
      return ru
          ? 'Сопряжено: $name. Пульса ещё нет — скажите «пульс 70».'
          : 'Paired: $name. No HR yet — say "heart rate 70".';
    }
    final a = analyzeBpm(bpm);
    return ru
        ? 'Носимое: $name. Последний пульс $bpm$t. ${a.messageRu}'
        : 'Wearable: $name. Last HR $bpm$t. ${a.messageEn}';
  }
}
