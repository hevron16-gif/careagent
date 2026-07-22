import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/reminder_item.dart';

class ReminderService {
  static const _boxName = 'reminders';

  late Box _box;
  final _uuid = const Uuid();

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  List<ReminderItem> get all {
    return _box.values
        .map((e) => ReminderItem.fromMap(Map<dynamic, dynamic>.from(e as Map)))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  List<ReminderItem> get open => all.where((r) => !r.done).toList();

  Future<ReminderItem> add({
    required String title,
    String forWhom = 'Я',
    String? timeLabel,
    bool isMedicine = false,
  }) async {
    final item = ReminderItem(
      id: _uuid.v4(),
      title: title.trim(),
      createdAt: DateTime.now(),
      forWhom: forWhom,
      timeLabel: timeLabel,
      isMedicine: isMedicine,
    );
    await _box.put(item.id, item.toMap());
    return item;
  }

  Future<void> toggle(String id) async {
    final raw = _box.get(id);
    if (raw == null) return;
    final item = ReminderItem.fromMap(Map<dynamic, dynamic>.from(raw as Map));
    item.done = !item.done;
    await _box.put(id, item.toMap());
  }

  Future<void> remove(String id) async => _box.delete(id);

  /// Supports:
  /// - «добавь напоминание на 18:00 позвонить маме»
  /// - «добавь напоминание позвонить маме в 18:00»
  /// - «add reminder at 18:00 call mom»
  ({String title, String forWhom, String? time, bool medicine})? parse(
    String input,
  ) {
    var text = input.trim();
    final lower = text.toLowerCase();

    final prefixes = [
      'добавь напоминание',
      'добавить напоминание',
      'создай напоминание',
      'напомни',
      'напоминание',
      'add reminder',
      'remind me',
      'reminder',
    ];
    for (final p in prefixes) {
      if (lower.contains(p)) {
        final idx = lower.indexOf(p);
        text = text.substring(idx + p.length).trim();
        text = text.replaceFirst(
          RegExp(r'^(мне|me\s+to|me)\s+', caseSensitive: false),
          '',
        );
        break;
      }
    }
    if (text.isEmpty) return null;

    String? time;

    // «на 18:00» / «на 18.00» / «на 18»
    final naTime = RegExp(
      r'(?:^|\s)на\s+(\d{1,2}(?:[:.]\d{2})?)(?:\s|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (naTime != null) {
      time = _normalizeTime(naTime.group(1)!);
      text = text.replaceRange(naTime.start, naTime.end, ' ').trim();
    }

    // «в 18:00» / «at 18:00» / утром
    final timeRu = RegExp(
      r'(?:в|во|at)\s*(\d{1,2}[:.]\d{2}|\d{1,2}\s*час(?:а|ов)?|утром|вечером|днём|днем|ночью)',
      caseSensitive: false,
    ).firstMatch(text);
    if (timeRu != null && time == null) {
      time = _normalizeTime(timeRu.group(1)!);
      text = text.replaceRange(timeRu.start, timeRu.end, ' ').trim();
    }

    // bare time token «18:00»
    final bare = RegExp(r'(?:^|\s)(\d{1,2}[:.]\d{2})(?:\s|$)').firstMatch(text);
    if (bare != null && time == null) {
      time = _normalizeTime(bare.group(1)!);
      text = text.replaceRange(bare.start, bare.end, ' ').trim();
    }

    var forWhom = 'Я';
    final who = RegExp(
      r'\s+(маме|папе|бабушке|мне|себе|for\s+mom|for\s+dad|for\s+me)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (who != null) {
      final w = who.group(1)!.toLowerCase();
      if (w.contains('мам') || w.contains('mom')) forWhom = 'Мама';
      if (w.contains('пап') || w.contains('dad')) forWhom = 'Папа';
      if (w.contains('баб')) forWhom = 'Бабушка';
      if (w.contains('мне') || w.contains('себе') || w.contains('me')) {
        forWhom = 'Я';
      }
      text = text.replaceRange(who.start, who.end, ' ').trim();
    }

    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    // drop leftover prepositions
    text = text.replaceFirst(RegExp(r'^(про|о|to)\s+', caseSensitive: false), '');

    final medicine = RegExp(
      r'лекарств|таблет|medicine|pill|медикамент',
      caseSensitive: false,
    ).hasMatch(input);

    if (text.isEmpty && time != null) {
      text = medicine ? 'лекарство' : 'напоминание';
    }
    if (text.isEmpty) return null;
    return (title: text, forWhom: forWhom, time: time, medicine: medicine);
  }

  String _normalizeTime(String raw) {
    final t = raw.trim().replaceAll('.', ':');
    if (RegExp(r'^\d{1,2}$').hasMatch(t)) {
      return '${t.padLeft(2, '0')}:00';
    }
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t);
    if (m != null) {
      return '${m.group(1)!.padLeft(2, '0')}:${m.group(2)}';
    }
    return raw.trim();
  }

  String formatList({required bool ru}) {
    final items = open;
    if (items.isEmpty) {
      return ru ? 'Активных напоминаний нет.' : 'No active reminders.';
    }
    final buf = StringBuffer(ru ? 'Напоминания:\n' : 'Reminders:\n');
    for (var i = 0; i < items.length; i++) {
      final r = items[i];
      final t = r.timeLabel != null ? ' (${r.timeLabel})' : '';
      final med = r.isMedicine ? ' 💊' : '';
      buf.writeln('${i + 1}. ${r.title}$t — ${r.forWhom}$med');
    }
    return buf.toString().trim();
  }

  /// Parse user text and create a reminder if possible.
  Future<ReminderItem?> tryParseAndAdd(String text, {required bool ru}) async {
    final parsed = parse(text);
    if (parsed == null) return null;
    return add(
      title: parsed.title,
      forWhom: parsed.forWhom,
      timeLabel: parsed.time,
      isMedicine: parsed.medicine,
    );
  }
}
