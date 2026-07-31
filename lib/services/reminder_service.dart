import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/reminder_item.dart';
import 'reminder_scheduler.dart';

class ReminderService {
  static const _boxName = 'reminders';
  static const _metaBoxName = 'reminders_meta_v1';

  late Box _box;
  late Box _meta;
  final _uuid = const Uuid();

  /// OS notifications (background / screen off). Set after both are ready.
  ReminderScheduler? scheduler;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
    _meta = await Hive.openBox(_metaBoxName);
  }

  /// Ids removed locally — must not be resurrected by family cloud merge.
  Set<String> get deletedIds {
    final raw = _meta.get('deletedIds');
    if (raw is! List) return {};
    return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet();
  }

  Future<void> _saveDeletedIds(Set<String> ids) async {
    // Cap growth
    final list = ids.toList();
    while (list.length > 500) {
      list.removeAt(0);
    }
    await _meta.put('deletedIds', list);
  }

  Future<void> rememberDeleted(String id) async {
    final s = deletedIds..add(id);
    await _saveDeletedIds(s);
  }

  Future<void> forgetDeleted(Iterable<String> ids) async {
    final s = deletedIds..removeAll(ids);
    await _saveDeletedIds(s);
  }

  /// True if this id was deleted here and should not come back from cloud.
  bool isDeletedId(String id) => deletedIds.contains(id);

  Future<void> _syncOs(ReminderItem item) async {
    try {
      await scheduler?.syncReminder(item);
    } catch (_) {}
  }

  Future<void> _cancelOs(String id) async {
    try {
      await scheduler?.cancel(id);
    } catch (_) {}
  }

  List<ReminderItem> get all {
    return _box.values
        .map((e) => ReminderItem.fromMap(Map<dynamic, dynamic>.from(e as Map)))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  List<ReminderItem> get open =>
      all.where((r) => r.isActive).toList();

  Future<ReminderItem> add({
    required String title,
    String forWhom = 'Я',
    String? timeLabel,
    bool isMedicine = false,
    DateTime? scheduledAt,
    int? nagIntervalMinutes,
    String? placeLabel,
    bool recurringDaily = false,
    bool naggingEnabled = true,
  }) async {
    final resolved = scheduledAt ?? resolveLocalSchedule(timeLabel);
    final item = ReminderItem(
      id: _uuid.v4(),
      title: title.trim(),
      createdAt: DateTime.now(),
      forWhom: forWhom,
      timeLabel: timeLabel ?? _formatClock(resolved),
      isMedicine: isMedicine,
      scheduledAt: resolved,
      nagIntervalMinutes: nagIntervalMinutes ?? (isMedicine ? 5 : 10),
      naggingEnabled: naggingEnabled,
      placeLabel: placeLabel,
      recurringDaily: recurringDaily || isMedicine,
    );
    await _box.put(item.id, item.toMap());
    await _syncOs(item);
    return item;
  }

  Future<void> toggle(String id) async {
    final raw = _box.get(id);
    if (raw == null) return;
    final item = ReminderItem.fromMap(Map<dynamic, dynamic>.from(raw as Map));
    item.done = !item.done;
    if (item.done) {
      item.acknowledged = true;
      item.naggingEnabled = false;
      await _box.put(id, item.toMap());
      await _cancelOs(id);
    } else {
      item.acknowledged = false;
      item.naggingEnabled = true;
      await _box.put(id, item.toMap());
      await _syncOs(item);
    }
  }

  Future<void> upsert(ReminderItem item) async {
    // Never re-create a reminder the user deleted on this device.
    if (isDeletedId(item.id)) return;
    await _box.put(item.id, item.toMap());
    await _syncOs(item);
  }

  Future<void> remove(String id) async {
    await _cancelOs(id);
    await _box.delete(id);
    await rememberDeleted(id);
  }

  /// Replace all reminders from cloud snapshot (after filtering deleted).
  Future<void> replaceAll(List<ReminderItem> items) async {
    final keep = items.where((e) => !isDeletedId(e.id)).toList();
    final keepIds = keep.map((e) => e.id).toSet();
    // Drop locals that cloud no longer has (unless we just created and not pushed — still ok with full replace after our push).
    final localIds = _box.keys.map((e) => e.toString()).toSet();
    for (final id in localIds) {
      if (!keepIds.contains(id)) {
        await _cancelOs(id);
        await _box.delete(id);
      }
    }
    for (final item in keep) {
      await _box.put(item.id, item.toMap());
      await _syncOs(item);
    }
  }

  ReminderItem? byId(String id) {
    final raw = _box.get(id);
    if (raw == null) return null;
    return ReminderItem.fromMap(Map<dynamic, dynamic>.from(raw as Map));
  }

  /// Active meds/reminders whose local time has come and need a (re)fire.
  List<ReminderItem> dueForFire(DateTime now) {
    final list = <ReminderItem>[];
    for (final r in all) {
      if (!r.isActive || !r.naggingEnabled) continue;
      final start = r.scheduledAt;
      if (start == null) continue;
      if (now.isBefore(start)) continue;
      final last = r.lastFiredAt;
      if (last == null) {
        list.add(r);
        continue;
      }
      final mins = r.nagIntervalMinutes.clamp(1, 180);
      if (now.difference(last).inMinutes >= mins) {
        list.add(r);
      }
    }
    return list;
  }

  Future<void> markFired(String id, {DateTime? at}) async {
    final item = byId(id);
    if (item == null) return;
    item.lastFiredAt = at ?? DateTime.now();
    item.fireCount += 1;
    await _box.put(id, item.toMap());
    // Keep remaining OS nags; no full reschedule needed.
  }

  /// User said "принял" / completed.
  Future<ReminderItem?> acknowledge(
    String id, {
    bool rollNextDay = false,
  }) async {
    final item = byId(id);
    if (item == null) return null;
    item.acknowledged = true;
    item.done = true;
    item.naggingEnabled = false;
    await _cancelOs(id);
    if (rollNextDay || item.recurringDaily) {
      // Schedule same clock tomorrow for daily meds.
      final base = item.scheduledAt ?? DateTime.now();
      final next = DateTime(base.year, base.month, base.day, base.hour, base.minute)
          .add(const Duration(days: 1));
      item.scheduledAt = next;
      item.done = false;
      item.acknowledged = false;
      item.naggingEnabled = true;
      item.lastFiredAt = null;
      item.fireCount = 0;
      item.timeLabel = _formatClock(next);
      await _box.put(id, item.toMap());
      await _syncOs(item);
    } else {
      await _box.put(id, item.toMap());
    }
    return item;
  }

  Future<ReminderItem?> disable(String id) async {
    // Permanent remove so it disappears from «Дела» and cloud.
    final item = byId(id);
    if (item == null) return null;
    await remove(id);
    return item;
  }

  /// Delete by title substring (or all active if query empty).
  Future<int> disableMatching(String query) {
    final q = query.toLowerCase().trim()
        .replaceAll(RegExp(r'^(про|о|на)\s+'), '')
        .trim();
    return Future(() async {
      var n = 0;
      final snapshot = List<ReminderItem>.from(open);
      for (final r in snapshot) {
        if (q.isEmpty ||
            r.title.toLowerCase().contains(q) ||
            (r.timeLabel?.toLowerCase().contains(q) ?? false) ||
            (r.placeLabel?.toLowerCase().contains(q) ?? false)) {
          await remove(r.id);
          n++;
        }
      }
      // If nothing matched a fuzzy query, still try partial tokens
      if (n == 0 && q.isNotEmpty) {
        final tokens = q.split(RegExp(r'\s+')).where((t) => t.length > 2);
        for (final r in List<ReminderItem>.from(open)) {
          final title = r.title.toLowerCase();
          if (tokens.any(title.contains)) {
            await remove(r.id);
            n++;
          }
        }
      }
      return n;
    });
  }

  /// Hard-delete all active reminders.
  Future<int> removeAllActive() async {
    var n = 0;
    for (final r in List<ReminderItem>.from(open)) {
      await remove(r.id);
      n++;
    }
    return n;
  }

  Future<ReminderItem?> acknowledgeMedicine(String? nameOrId) async {
    if (nameOrId != null && nameOrId.isNotEmpty) {
      final by = byId(nameOrId);
      if (by != null && by.isMedicine) {
        return acknowledge(by.id, rollNextDay: by.recurringDaily);
      }
    }
    // Prefer currently nagging medicine
    final activeMeds = open.where((r) => r.isMedicine).toList();
    if (activeMeds.isEmpty) return null;
    ReminderItem? pick;
    if (nameOrId != null && nameOrId.isNotEmpty) {
      final q = nameOrId.toLowerCase();
      for (final r in activeMeds) {
        if (r.title.toLowerCase().contains(q)) {
          pick = r;
          break;
        }
      }
    }
    pick ??= activeMeds.firstWhere(
      (r) => r.lastFiredAt != null,
      orElse: () => activeMeds.first,
    );
    return acknowledge(pick.id, rollNextDay: pick.recurringDaily);
  }

  /// Map time labels to next local DateTime.
  DateTime? resolveLocalSchedule(String? timeLabel, {DateTime? now}) {
    if (timeLabel == null || timeLabel.trim().isEmpty) {
      // Default: 2 minutes from now so a quick test works; engine still nags.
      final n = now ?? DateTime.now();
      return n.add(const Duration(minutes: 2));
    }
    final n = now ?? DateTime.now();
    final label = timeLabel.toLowerCase().trim();

    // «через 5 минут» / «in 10 minutes» / «через 1 час»
    final inMin = RegExp(
      r'(?:через|in)\s+(\d{1,3})\s*(?:мин(?:ут[уы]?)?|min(?:ute)?s?)',
      caseSensitive: false,
    ).firstMatch(label);
    if (inMin != null) {
      final m = int.tryParse(inMin.group(1)!) ?? 2;
      return n.add(Duration(minutes: m.clamp(1, 24 * 60)));
    }
    final inHour = RegExp(
      r'(?:через|in)\s+(\d{1,2})\s*(?:час(?:а|ов)?|hours?)',
      caseSensitive: false,
    ).firstMatch(label);
    if (inHour != null) {
      final h = int.tryParse(inHour.group(1)!) ?? 1;
      return n.add(Duration(hours: h.clamp(1, 48)));
    }
    if (RegExp(r'через\s+минуту|in\s+a\s+minute', caseSensitive: false)
        .hasMatch(label)) {
      return n.add(const Duration(minutes: 1));
    }

    var dayOffset = 0;
    if (label.contains('послезавтра') || label.contains('day after')) {
      dayOffset = 2;
    } else if (label.contains('завтра') || label.contains('tomorrow')) {
      dayOffset = 1;
    }

    int hour = n.hour;
    int minute = n.minute;

    final clock = RegExp(r'(\d{1,2})[:.](\d{2})').firstMatch(label);
    final hourOnly = RegExp(r'(?:^|\s)(\d{1,2})(?:\s|$)').firstMatch(label);
    if (clock != null) {
      hour = int.parse(clock.group(1)!);
      minute = int.parse(clock.group(2)!);
    } else if (RegExp(r'утром|morning').hasMatch(label)) {
      hour = 9;
      minute = 0;
    } else if (RegExp(r'днём|днем|afternoon').hasMatch(label)) {
      hour = 14;
      minute = 0;
    } else if (RegExp(r'вечером|evening').hasMatch(label)) {
      hour = 19;
      minute = 0;
    } else if (RegExp(r'ночью|night').hasMatch(label)) {
      hour = 22;
      minute = 0;
    } else if (hourOnly != null &&
        !label.contains('завтра') &&
        !label.contains('через')) {
      final h = int.tryParse(hourOnly.group(1)!);
      if (h != null && h <= 23) {
        hour = h;
        minute = 0;
      }
    }

    hour = hour.clamp(0, 23);
    minute = minute.clamp(0, 59);

    var target = DateTime(n.year, n.month, n.day, hour, minute)
        .add(Duration(days: dayOffset));
    // If clock time already passed today and no explicit day word — tomorrow.
    if (dayOffset == 0 &&
        !label.contains('через') &&
        target.isBefore(n)) {
      target = target.add(const Duration(days: 1));
    }
    return target;
  }

  String? _formatClock(DateTime? dt) {
    if (dt == null) return null;
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  /// Supports:
  /// - «добавь напоминание на 18:00 позвонить маме»
  /// - «напомни в 9:00 принять лекарство»
  /// - «add reminder at 18:00 call mom»
  ({String title, String forWhom, String? time, bool medicine, String? place})?
      parse(String input) {
    var text = input.trim();
    var lower = text.toLowerCase();

    text = text.replaceAll(
      RegExp(r'в\s+папк[ауие]?\s+напоминани[яйе]?', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'папк[ауие]?\s+напоминани[яйе]?', caseSensitive: false),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'\b(folder|reminders?\s+folder)\b', caseSensitive: false),
      ' ',
    );
    lower = text.toLowerCase();

    final prefixes = [
      'добавь напоминание',
      'добавить напоминание',
      'создай напоминание',
      'запиши напоминание',
      'записать напоминание',
      'сохрани напоминание',
      'сохранить напоминание',
      'запиши задание',
      'записать задание',
      'сохрани задание',
      'запиши',
      'записать',
      'сохрани',
      'сохранить',
      'положи',
      'напомни',
      'напоминание',
      'задание',
      'add reminder',
      'remind me',
      'reminder',
      'save reminder',
      'note for me',
    ];
    for (final p in prefixes) {
      if (lower.contains(p)) {
        final idx = lower.indexOf(p);
        text = text.substring(idx + p.length).trim();
        text = text.replaceFirst(
          RegExp(r'^(мне|me\s+to|me|что|чтобы)\s+', caseSensitive: false),
          '',
        );
        lower = text.toLowerCase();
        break;
      }
    }

    String? time;
    String? place;

    if (RegExp(r'\bзавтра\b', caseSensitive: false).hasMatch(text) ||
        RegExp(r'\btomorrow\b', caseSensitive: false).hasMatch(text)) {
      time = RegExp(r'[а-яё]', caseSensitive: false).hasMatch(text)
          ? 'завтра'
          : 'tomorrow';
      text = text
          .replaceAll(RegExp(r'\bзавтра\b', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\btomorrow\b', caseSensitive: false), ' ')
          .trim();
    }
    if (RegExp(r'послезавтра', caseSensitive: false).hasMatch(text)) {
      time = 'послезавтра';
      text = text
          .replaceAll(RegExp(r'послезавтра', caseSensitive: false), ' ')
          .trim();
    }

    // «через 5 минут» / «in 10 minutes»
    final through = RegExp(
      r'(?:через|in)\s+(\d{1,3})\s*(?:мин(?:ут[уы]?)?|min(?:ute)?s?|час(?:а|ов)?|hours?)|'
      r'через\s+минуту|in\s+a\s+minute',
      caseSensitive: false,
    ).firstMatch(text);
    if (through != null) {
      time = through.group(0)!.trim();
      text = text.replaceRange(through.start, through.end, ' ').trim();
    }

    final naTime = RegExp(
      r'(?:^|\s)на\s+(\d{1,2}(?:[:.]\d{2})?)(?:\s|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (naTime != null) {
      final clock = _normalizeTime(naTime.group(1)!);
      time = time == null ? clock : '$time $clock';
      text = text.replaceRange(naTime.start, naTime.end, ' ').trim();
    }

    final timeRu = RegExp(
      r'(?:в|во|at)\s*(\d{1,2}[:.]\d{2}|\d{1,2}\s*час(?:а|ов)?|утром|вечером|днём|днем|ночью)',
      caseSensitive: false,
    ).firstMatch(text);
    if (timeRu != null) {
      final clock = _normalizeTime(timeRu.group(1)!);
      time = time == null ? clock : '$time $clock';
      text = text.replaceRange(timeRu.start, timeRu.end, ' ').trim();
    }

    final bare = RegExp(r'(?:^|\s)(\d{1,2}[:.]\d{2})(?:\s|$)').firstMatch(text);
    if (bare != null && (time == null || !time.contains(':'))) {
      final clock = _normalizeTime(bare.group(1)!);
      time = time == null ? clock : '$time $clock';
      text = text.replaceRange(bare.start, bare.end, ' ').trim();
    }

    final placeM = RegExp(
      r'(?:на|в)\s+(кухн\w*|сто\w*|спальн\w*|ванной|гостин\w*|kitchen|bedroom|bathroom)',
      caseSensitive: false,
    ).firstMatch(text);
    if (placeM != null) {
      place = placeM.group(1);
      text = text.replaceRange(placeM.start, placeM.end, ' ').trim();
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
    for (var i = 0; i < 4; i++) {
      final next = text
          .replaceFirst(
            RegExp(
              r'^(про|о|to|что|чтобы|задание|задачу|дело|на|в|и|принять|выпить)\s+',
              caseSensitive: false,
            ),
            '',
          )
          .replaceAll(
            RegExp(
              r'\b(папк[ауие]?|folder|напоминани[яйе]?|задание|задачу)\b',
              caseSensitive: false,
            ),
            ' ',
          )
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (next == text) break;
      text = next;
    }

    final medicine = RegExp(
      r'лекарств|таблет|medicine|pill|медикамент|витамин',
      caseSensitive: false,
    ).hasMatch(input);

    final softSave = RegExp(
      r'запиш|сохран|папк|напомн|задани|remind|save|note|добав',
      caseSensitive: false,
    ).hasMatch(input);

    if (text.isEmpty || text.length < 2) {
      if (softSave || time != null) {
        text = medicine ? 'лекарство' : 'дело';
      } else {
        return null;
      }
    }
    // «напомни» / «напоминание» / remind / meds
    if (!softSave &&
        !RegExp(
          r'напомн|remind|лекарств|таблет',
          caseSensitive: false,
        ).hasMatch(input)) {
      return null;
    }
    return (
      title: text,
      forWhom: forWhom,
      time: time,
      medicine: medicine,
      place: place,
    );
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
    if (RegExp(r'утром|morning', caseSensitive: false).hasMatch(t)) {
      return '09:00';
    }
    if (RegExp(r'вечером|evening', caseSensitive: false).hasMatch(t)) {
      return '19:00';
    }
    if (RegExp(r'днём|днем|afternoon', caseSensitive: false).hasMatch(t)) {
      return '14:00';
    }
    if (RegExp(r'ночью|night', caseSensitive: false).hasMatch(t)) {
      return '22:00';
    }
    final h = RegExp(r'(\d{1,2})\s*час').firstMatch(t);
    if (h != null) {
      return '${h.group(1)!.padLeft(2, '0')}:00';
    }
    return raw.trim();
  }

  String formatList({required bool ru}) {
    final items = open;
    if (items.isEmpty) {
      return ru ? 'Активных напоминаний нет.' : 'No active reminders.';
    }
    final buf = StringBuffer(ru ? 'Напоминания:\n' : 'Reminders:\n');
    final now = DateTime.now();
    for (var i = 0; i < items.length; i++) {
      final r = items[i];
      final when = _formatWhenHuman(r.scheduledAt, now: now, ru: ru) ??
          (r.timeLabel != null ? ' (${r.timeLabel})' : '');
      final med = r.isMedicine ? ' 💊' : '';
      final nag = r.naggingEnabled && r.lastFiredAt != null
          ? (ru ? ' [ждёт подтверждения]' : ' [awaiting confirm]')
          : '';
      final place =
          r.placeLabel != null ? ' @${r.placeLabel}' : '';
      buf.writeln(
        '${i + 1}. ${r.title}$when$place — ${r.forWhom}$med$nag',
      );
    }
    return buf.toString().trim();
  }

  /// e.g. «сегодня 15:00 · через 8 мин» / «завтра 09:00»
  String? _formatWhenHuman(
    DateTime? dt, {
    required DateTime now,
    required bool ru,
  }) {
    if (dt == null) return null;
    final clock = _formatClock(dt)!;
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final diffDays = day.difference(today).inDays;
    String dayLabel;
    if (diffDays == 0) {
      dayLabel = ru ? 'сегодня' : 'today';
    } else if (diffDays == 1) {
      dayLabel = ru ? 'завтра' : 'tomorrow';
    } else if (diffDays == -1) {
      dayLabel = ru ? 'вчера' : 'yesterday';
    } else {
      dayLabel =
          '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}';
    }
    final mins = dt.difference(now).inMinutes;
    String eta = '';
    if (mins > 0 && mins < 24 * 60) {
      eta = ru ? ' · через $mins мин' : ' · in $mins min';
    } else if (mins <= 0 && mins > -120) {
      eta = ru ? ' · сейчас' : ' · now';
    }
    return ' $dayLabel $clock$eta';
  }

  Future<ReminderItem?> tryParseAndAdd(String text, {required bool ru}) async {
    final parsed = parse(text);
    if (parsed == null) return null;
    final scheduled = resolveLocalSchedule(parsed.time);
    return add(
      title: parsed.title,
      forWhom: parsed.forWhom,
      timeLabel: parsed.time ?? _formatClock(scheduled),
      isMedicine: parsed.medicine,
      scheduledAt: scheduled,
      placeLabel: parsed.place,
      naggingEnabled: true,
      recurringDaily: parsed.medicine,
    );
  }
}
