import 'package:hive_flutter/hive_flutter.dart';

/// Long-term Hive memory: family, meds, prefs, dialogue, self-learning.
class MemoryService {
  static const _boxName = 'agent_memory_v2';

  late Box _box;

  Future<void> init() async {
    await Hive.initFlutter();
    _box = await Hive.openBox(_boxName);
    await _ensureDefaults();
  }

  Future<void> _ensureDefaults() async {
    if (!_box.containsKey('familyMembers')) {
      await _box.put(
        'familyMembers',
        ['Я', 'Мама', 'Папа', 'Ребёнок', 'Бабушка'],
      );
    }
    if (!_box.containsKey('medications')) {
      await _box.put('medications', <dynamic>[]);
    }
    if (!_box.containsKey('dialogue')) {
      await _box.put('dialogue', <dynamic>[]);
    }
  }

  // ——— user status ———

  bool get isBusy => _box.get('isBusy', defaultValue: false) as bool;

  Future<void> setBusy(bool value) async {
    await _box.put('isBusy', value);
    await rememberFact('busy_state', value ? 'busy' : 'free');
  }

  String? get userName => _box.get('userName') as String?;

  Future<void> setUserName(String name) async {
    await _box.put('userName', name.trim());
    await rememberFact('user_name', name.trim());
  }

  /// warm | short | formal — adapted from how the user speaks.
  String get tonePreference => facts['tone'] ?? 'warm';

  Future<void> setTone(String tone) async {
    await rememberFact('tone', tone);
  }

  bool get likesEmoji => facts['likes_emoji'] == 'true';

  Future<void> setLikesEmoji(bool value) async {
    await rememberFact('likes_emoji', value ? 'true' : 'false');
  }

  // ——— family ———

  List<String> get familyMembers {
    final raw = _box.get('familyMembers');
    if (raw is List && raw.isNotEmpty) {
      return raw.map((e) => e.toString()).toList();
    }
    return ['Я', 'Мама', 'Папа', 'Ребёнок', 'Бабушка'];
  }

  Future<void> setFamilyMembers(List<String> members) async {
    await _box.put('familyMembers', members);
  }

  Future<void> addFamilyMember(String name) async {
    final list = familyMembers;
    if (!list.any((m) => m.toLowerCase() == name.toLowerCase())) {
      list.add(name);
      await setFamilyMembers(list);
    }
  }

  /// Custom display names: role → personal name ("Мама" → "Анна").
  Map<String, String> get memberNames {
    final raw = _box.get('memberNames');
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return {};
  }

  Future<void> setMemberName(String role, String personalName) async {
    final next = Map<String, String>.from(memberNames);
    next[role] = personalName.trim();
    await _box.put('memberNames', next);
    await rememberFact('name_$role', personalName.trim());
  }

  String displayName(String role) {
    final n = memberNames[role];
    if (n == null || n.isEmpty) return role;
    return '$role ($n)';
  }

  Map<String, String> get familyNotes {
    final raw = _box.get('familyNotes');
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return {};
  }

  Future<void> setFamilyNote(String member, String note) async {
    final next = Map<String, String>.from(familyNotes);
    next[member] = note;
    await _box.put('familyNotes', next);
  }

  // ——— medications ———

  List<Map<String, String>> get medications {
    final raw = _box.get('medications');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) {
        return e.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
      return <String, String>{};
    }).where((m) => m.isNotEmpty).toList();
  }

  Future<void> addMedication({
    required String name,
    required String forWhom,
    required String schedule,
  }) async {
    final list =
        medications.map((m) => Map<String, dynamic>.from(m)).toList();
    list.add({
      'name': name,
      'forWhom': forWhom,
      'schedule': schedule,
      'addedAt': DateTime.now().toIso8601String(),
    });
    await _box.put('medications', list);
    await rememberFact('last_med', '$name → $forWhom ($schedule)');
  }

  String formatMedications({required bool ru}) {
    final meds = medications;
    if (meds.isEmpty) {
      return ru
          ? 'Расписание лекарств пустое. Скажите: «лекарство витамины маме утром».'
          : 'No medication schedule. Say: "medicine vitamins for mom morning".';
    }
    final buf = StringBuffer(ru ? 'Лекарства:\n' : 'Medications:\n');
    for (final m in meds) {
      final who = displayName(m['forWhom'] ?? 'Я');
      buf.writeln('• ${m['name']} — $who (${m['schedule']})');
    }
    return buf.toString().trim();
  }

  // ——— dialogue context (long-term rolling window) ———

  List<Map<String, String>> get dialogue {
    final raw = _box.get('dialogue');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) {
        return e.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
      return <String, String>{};
    }).where((m) => m.containsKey('role')).toList();
  }

  Future<void> pushTurn({required String role, required String text}) async {
    final list = dialogue.map((m) => Map<String, dynamic>.from(m)).toList();
    list.add({
      'role': role,
      'text': text,
      'at': DateTime.now().toIso8601String(),
    });
    while (list.length > 60) {
      list.removeAt(0);
    }
    await _box.put('dialogue', list);
  }

  /// Last N dialogue lines as a short context string.
  String recentDialogueBrief({int n = 6, required bool ru}) {
    final d = dialogue;
    if (d.isEmpty) return '';
    final slice = d.length <= n ? d : d.sublist(d.length - n);
    final buf = StringBuffer(ru ? 'Недавний диалог: ' : 'Recent chat: ');
    buf.write(
      slice
          .map((m) {
            final who = m['role'] == 'user'
                ? (ru ? 'вы' : 'you')
                : (ru ? 'я' : 'me');
            final t = m['text'] ?? '';
            final short = t.length > 50 ? '${t.substring(0, 50)}…' : t;
            return '$who: «$short»';
          })
          .join('; '),
    );
    return buf.toString();
  }

  List<String> get recentUserLines {
    return dialogue
        .where((m) => m['role'] == 'user')
        .map((m) => m['text'] ?? '')
        .where((t) => t.isNotEmpty)
        .toList();
  }

  // ——— facts & command learning ———

  Map<String, String> get facts {
    final raw = _box.get('facts');
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
    return {};
  }

  Future<void> rememberFact(String key, String value) async {
    final next = Map<String, String>.from(facts);
    next[key] = value;
    await _box.put('facts', next);
  }

  Map<String, int> get phraseHits {
    final raw = _box.get('phraseHits');
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
    }
    return {};
  }

  Future<void> notePhrase(String phrase) async {
    final key = phrase.toLowerCase().trim();
    if (key.isEmpty) return;
    final next = Map<String, int>.from(phraseHits);
    next[key] = (next[key] ?? 0) + 1;
    if (next.length > 250) {
      final sorted = next.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      for (final e in sorted.take(next.length - 250)) {
        next.remove(e.key);
      }
    }
    await _box.put('phraseHits', next);
  }

  /// Intent id → usage count (self-learning popular commands).
  Map<String, int> get commandHits {
    final raw = _box.get('commandHits');
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), (v as num).toInt()));
    }
    return {};
  }

  Future<void> noteCommand(String intent) async {
    final next = Map<String, int>.from(commandHits);
    next[intent] = (next[intent] ?? 0) + 1;
    await _box.put('commandHits', next);
  }

  List<String> topCommands({int limit = 3}) {
    final entries = commandHits.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(limit).map((e) => e.key).toList();
  }

  /// Average user message length → adapt verbosity.
  Future<void> learnStyleFromUserMessage(String text) async {
    final lens = List<int>.from(
      (_box.get('msgLens') as List?)?.map((e) => (e as num).toInt()) ??
          <int>[],
    );
    lens.add(text.trim().length);
    while (lens.length > 30) {
      lens.removeAt(0);
    }
    await _box.put('msgLens', lens);

    final avg = lens.reduce((a, b) => a + b) / lens.length;
    if (avg < 28) {
      await setTone('short');
    } else if (avg > 90) {
      await setTone('warm');
    }

    if (text.contains(':)') ||
        text.contains('😊') ||
        text.contains('❤') ||
        text.contains('♥') ||
        text.contains('😀')) {
      await setLikesEmoji(true);
    }

    // formal markers
    if (RegExp(r'\b(пожалуйста|будьте добры|прошу)\b', caseSensitive: false)
        .hasMatch(text)) {
      await setTone('formal');
    }
  }

  Future<void> onUserMessage(String line) async {
    await pushTurn(role: 'user', text: line);
    await notePhrase(line);
    await learnStyleFromUserMessage(line);
    await _learnFromLine(line);
    await bumpInteraction();
  }

  Future<void> onAgentMessage(String line) async {
    await pushTurn(role: 'agent', text: line);
  }

  Future<void> _learnFromLine(String line) async {
    final lower = line.toLowerCase();

    // "маму зовут Анна"
    final named = RegExp(
      r'(маму|папу|бабушку|сына|дочь)\s+зовут\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})',
      caseSensitive: false,
    ).firstMatch(lower);
    if (named != null) {
      final roleRaw = named.group(1)!;
      final personal = named.group(2)!;
      final role = _normalizeMember(roleRaw);
      // recover original casing from line
      final orig = RegExp(
        r'зовут\s+([a-zA-Zа-яА-ЯёЁ\-]{2,30})',
        caseSensitive: false,
      ).firstMatch(line);
      await setMemberName(role, orig?.group(1) ?? personal);
      await addFamilyMember(role);
    }

    // "мама дома"
    final status = RegExp(
      r'(мама|папа|бабушка|ребёнок|ребенок|сын|дочь)\s+(дома|на работе|в школе|спит|болеет|занят[а]?|свобод(ен|на))',
      caseSensitive: false,
    ).firstMatch(lower);
    if (status != null) {
      await setFamilyNote(
        _normalizeMember(status.group(1)!),
        status.group(2)!,
      );
    }

    if (lower.contains('короче') ||
        lower.contains('кратко') ||
        lower.contains(' briefly')) {
      await setTone('short');
    } else if (lower.contains('подробнее') || lower.contains('детальн')) {
      await setTone('warm');
    }
  }

  String _normalizeMember(String raw) {
    final r = raw.toLowerCase();
    if (r.startsWith('мам')) return 'Мама';
    if (r.startsWith('пап')) return 'Папа';
    if (r.startsWith('баб')) return 'Бабушка';
    if (r.startsWith('реб') ||
        r.startsWith('ребе') ||
        r.startsWith('сын') ||
        r.startsWith('доч')) {
      return 'Ребёнок';
    }
    return raw;
  }

  int get interactionCount =>
      _box.get('interactionCount', defaultValue: 0) as int;

  Future<void> bumpInteraction() async {
    await _box.put('interactionCount', interactionCount + 1);
  }

  String preferredAssignee({String fallback = 'Я'}) {
    return facts['preferred_assignee'] ?? fallback;
  }

  Future<void> learnPreferredAssignee(String name) async {
    await rememberFact('preferred_assignee', name);
    final key = 'assign_count_$name';
    final n = int.tryParse(facts[key] ?? '0') ?? 0;
    await rememberFact(key, '${n + 1}');
  }

  String pickBalancedAssignee(List<String> openAssignees) {
    final members = familyMembers;
    var best = preferredAssignee();
    var bestScore = 1 << 30;
    for (final m in members) {
      final stored = int.tryParse(facts['assign_count_$m'] ?? '0') ?? 0;
      final open = openAssignees.where((a) => a == m).length;
      final score = stored * 2 + open * 3;
      if (score < bestScore) {
        bestScore = score;
        best = m;
      }
    }
    return best;
  }

  String contextBrief({required bool ru}) {
    final parts = <String>[];
    final name = userName;
    if (name != null) {
      parts.add(ru ? 'вас зовут $name' : 'your name is $name');
    }
    if (isBusy) {
      parts.add(ru ? 'сейчас заняты' : 'you are busy');
    }
    final notes = familyNotes;
    if (notes.isNotEmpty) {
      parts.add(
        notes.entries.map((e) => '${displayName(e.key)}: ${e.value}').join(', '),
      );
    }
    if (medications.isNotEmpty) {
      parts.add(
        ru
            ? 'лекарств: ${medications.length}'
            : 'meds: ${medications.length}',
      );
    }
    final tone = tonePreference;
    if (tone == 'short') {
      parts.add(ru ? 'любите коротко' : 'prefer short answers');
    } else if (tone == 'formal') {
      parts.add(ru ? 'предпочитаете вежливый тон' : 'prefer formal tone');
    }
    return parts.join('; ');
  }

  String familyStatusReport({required bool ru}) {
    final members = familyMembers;
    final notes = familyNotes;
    final buf = StringBuffer(
      ru ? 'Как дела в семье:\n' : 'Family status:\n',
    );
    for (final m in members) {
      final label = displayName(m);
      final note = notes[m];
      if (note != null && note.isNotEmpty) {
        buf.writeln('• $label — $note');
      } else {
        buf.writeln(
          ru ? '• $label — без свежих заметок' : '• $label — no recent notes',
        );
      }
    }
    if (isBusy) {
      buf.writeln(ru ? 'Вы сейчас заняты.' : 'You are currently busy.');
    }
    final meds = medications;
    if (meds.isNotEmpty) {
      buf.writeln(ru ? 'Лекарства:' : 'Medications:');
      for (final m in meds.take(5)) {
        buf.writeln(
          '  – ${m['name']} (${displayName(m['forWhom'] ?? 'Я')}, ${m['schedule']})',
        );
      }
    }
    return buf.toString().trim();
  }

  /// Suggest next action based on learned frequent commands.
  String frequentHint({required bool ru}) {
    final top = topCommands(limit: 2);
    if (top.isEmpty) return '';
    final labels = top.map(_intentLabel).where((s) => s.isNotEmpty).toList();
    if (labels.isEmpty) return '';
    return ru
        ? 'Часто вы просите: ${labels.join(', ')}.'
        : 'You often ask: ${labels.join(', ')}.';
  }

  String _intentLabel(String intent) {
    switch (intent) {
      case 'tasks_all':
        return '«покажи все задачи»';
      case 'tasks_today':
        return '«что сегодня нужно»';
      case 'distribute':
        return '«распредели задачу»';
      case 'reminder':
        return '«добавь напоминание»';
      case 'meds':
        return '«лекарства»';
      case 'family':
        return '«как дела в семье»';
      case 'docs':
        return '«документы»';
      default:
        return '';
    }
  }
}
