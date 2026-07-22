class ReminderItem {
  ReminderItem({
    required this.id,
    required this.title,
    required this.createdAt,
    this.forWhom = 'Я',
    this.timeLabel,
    this.done = false,
    this.isMedicine = false,
  });

  final String id;
  String title;
  final DateTime createdAt;
  String forWhom;
  String? timeLabel;
  bool done;
  bool isMedicine;

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'forWhom': forWhom,
        'timeLabel': timeLabel,
        'done': done,
        'isMedicine': isMedicine,
      };

  factory ReminderItem.fromMap(Map<dynamic, dynamic> map) => ReminderItem(
        id: map['id'] as String,
        title: map['title'] as String,
        createdAt: DateTime.parse(map['createdAt'] as String),
        forWhom: map['forWhom'] as String? ?? 'Я',
        timeLabel: map['timeLabel'] as String?,
        done: map['done'] as bool? ?? false,
        isMedicine: map['isMedicine'] as bool? ?? false,
      );
}
