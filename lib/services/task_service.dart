import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/family_task.dart';

class TaskService {
  static const _boxName = 'family_tasks';
  static const familyMembers = ['Я', 'Мама', 'Папа', 'Ребёнок', 'Бабушка'];

  late Box _box;
  final _uuid = const Uuid();

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  List<FamilyTask> get all {
    return _box.values
        .map((e) => FamilyTask.fromMap(Map<dynamic, dynamic>.from(e as Map)))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  List<FamilyTask> get open => all.where((t) => !t.done).toList();

  List<FamilyTask> get openToday {
    final now = DateTime.now();
    return open.where((t) {
      if (t.dueDate == null) return true;
      return t.dueDate!.year == now.year &&
          t.dueDate!.month == now.month &&
          t.dueDate!.day == now.day;
    }).toList();
  }

  Future<FamilyTask> add({
    required String title,
    required String assignee,
    DateTime? dueDate,
  }) async {
    final task = FamilyTask(
      id: _uuid.v4(),
      title: title.trim(),
      assignee: assignee,
      createdAt: DateTime.now(),
      dueDate: dueDate ?? DateTime.now(),
    );
    await _box.put(task.id, task.toMap());
    return task;
  }

  Future<void> upsert(FamilyTask task) async {
    await _box.put(task.id, task.toMap());
  }

  Future<FamilyTask?> reassign(String id, String assignee) async {
    final raw = _box.get(id);
    if (raw == null) return null;
    final task = FamilyTask.fromMap(Map<dynamic, dynamic>.from(raw as Map));
    task.assignee = assignee;
    await _box.put(id, task.toMap());
    return task;
  }

  Future<void> toggleDone(String id) async {
    final raw = _box.get(id);
    if (raw == null) return;
    final task = FamilyTask.fromMap(Map<dynamic, dynamic>.from(raw as Map));
    task.done = !task.done;
    await _box.put(id, task.toMap());
  }

  Future<void> remove(String id) async => _box.delete(id);

  /// Distribute open tasks round-robin / load-balanced across members.
  Future<List<FamilyTask>> distribute({
    required List<String> members,
    required String Function(List<String> openAssignees) pick,
  }) async {
    final openTasks = open;
    if (openTasks.isEmpty) return [];

    final result = <FamilyTask>[];
    // Sort unassigned-heavy first, then rebalance all open tasks.
    for (final t in openTasks) {
      final openAssignees = open.map((e) => e.assignee).toList();
      final next = pick(openAssignees);
      if (t.assignee != next) {
        t.assignee = next;
        await _box.put(t.id, t.toMap());
      }
      result.add(t);
    }
    return result;
  }

  /// Parse: "добавь задачу купить хлеб маме" / "распредели задачу уборка"
  ({String title, String assignee})? parseAddCommand(String input) {
    var text = input.trim();
    final lower = text.toLowerCase();

    final prefixes = [
      'добавь задачу',
      'добавить задачу',
      'создай задачу',
      'новая задача',
      'распредели задачу',
      'распределить задачу',
      'add task',
      'create task',
      'new task',
      'assign task',
      'distribute task',
    ];
    for (final p in prefixes) {
      if (lower.startsWith(p)) {
        text = text.substring(p.length).trim();
        break;
      } else if (lower.contains(p)) {
        final idx = lower.indexOf(p);
        text = text.substring(idx + p.length).trim();
        break;
      }
    }

    if (text.isEmpty) return null;

    var assignee = 'Я';
    var title = text;
    var explicitAssignee = false;

    final ruAssign = {
      RegExp(r'\s+(маме)$', caseSensitive: false): 'Мама',
      RegExp(r'\s+(мама|мамы)$', caseSensitive: false): 'Мама',
      RegExp(r'\s+(папе|папа|папы)$', caseSensitive: false): 'Папа',
      RegExp(r'\s+(мне|себе)$', caseSensitive: false): 'Я',
      RegExp(r'\s+(ребёнку|ребенку|сыну|дочери|дети)$', caseSensitive: false):
          'Ребёнок',
      RegExp(r'\s+(бабушке|бабушка)$', caseSensitive: false): 'Бабушка',
      RegExp(r'\s+for\s+mom$', caseSensitive: false): 'Мама',
      RegExp(r'\s+for\s+dad$', caseSensitive: false): 'Папа',
      RegExp(r'\s+for\s+me$', caseSensitive: false): 'Я',
      RegExp(r'\s+for\s+child$', caseSensitive: false): 'Ребёнок',
    };

    for (final entry in ruAssign.entries) {
      final m = entry.key.firstMatch(title);
      if (m != null) {
        assignee = entry.value;
        explicitAssignee = true;
        title = title.replaceRange(m.start, m.end, '').trim();
        break;
      }
    }

    final forRu = RegExp(
      r'^(для\s+)?(мамы|маме|папы|папе|меня|ребёнка|ребенка|бабушки)\s*[:\-]?\s*',
      caseSensitive: false,
    );
    final forMatch = forRu.firstMatch(title);
    if (forMatch != null) {
      final who = forMatch.group(2)!.toLowerCase();
      if (who.startsWith('мам')) assignee = 'Мама';
      if (who.startsWith('пап')) assignee = 'Папа';
      if (who.startsWith('мен')) assignee = 'Я';
      if (who.startsWith('реб') || who.startsWith('ребе')) assignee = 'Ребёнок';
      if (who.startsWith('баб')) assignee = 'Бабушка';
      explicitAssignee = true;
      title = title.substring(forMatch.end).trim();
    }

    if (title.isEmpty) return null;
    // Encode whether assignee was explicit via special marker for caller —
    // return assignee; if not explicit caller may rebalance.
    return (
      title: title,
      assignee: explicitAssignee ? assignee : '__auto__',
    );
  }

  String formatList(
    List<FamilyTask> tasks, {
    required bool ru,
    String? header,
  }) {
    if (tasks.isEmpty) {
      return ru ? 'Открытых задач нет.' : 'No open tasks.';
    }
    final buf = StringBuffer(
      header ?? (ru ? 'Задачи:\n' : 'Tasks:\n'),
    );
    for (var i = 0; i < tasks.length; i++) {
      final t = tasks[i];
      final mark = t.done ? '✓ ' : '';
      buf.writeln('${i + 1}. $mark${t.title} — ${t.assignee}');
    }
    return buf.toString().trim();
  }

  String formatByMember({required bool ru}) {
    final openTasks = open;
    if (openTasks.isEmpty) {
      return ru ? 'Открытых задач нет.' : 'No open tasks.';
    }
    final buf = StringBuffer(
      ru ? 'Все задачи по членам семьи:\n' : 'All tasks by family member:\n',
    );
    final grouped = <String, List<FamilyTask>>{};
    for (final t in openTasks) {
      grouped.putIfAbsent(t.assignee, () => []).add(t);
    }
    for (final e in grouped.entries) {
      buf.writeln('• ${e.key}:');
      for (final t in e.value) {
        buf.writeln('   – ${t.title}');
      }
    }
    return buf.toString().trim();
  }
}
