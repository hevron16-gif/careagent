class FamilyTask {
  FamilyTask({
    required this.id,
    required this.title,
    required this.assignee,
    required this.createdAt,
    this.done = false,
    this.dueDate,
  });

  final String id;
  String title;
  String assignee;
  final DateTime createdAt;
  bool done;
  DateTime? dueDate;

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'assignee': assignee,
        'createdAt': createdAt.toIso8601String(),
        'done': done,
        'dueDate': dueDate?.toIso8601String(),
      };

  factory FamilyTask.fromMap(Map<dynamic, dynamic> map) => FamilyTask(
        id: map['id'] as String,
        title: map['title'] as String,
        assignee: map['assignee'] as String,
        createdAt: DateTime.parse(map['createdAt'] as String),
        done: map['done'] as bool? ?? false,
        dueDate: map['dueDate'] != null
            ? DateTime.tryParse(map['dueDate'] as String)
            : null,
      );
}
