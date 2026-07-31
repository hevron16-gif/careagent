class ReminderItem {
  ReminderItem({
    required this.id,
    required this.title,
    required this.createdAt,
    this.forWhom = 'Я',
    this.timeLabel,
    this.done = false,
    this.isMedicine = false,
    this.scheduledAt,
    this.nagIntervalMinutes = 5,
    this.naggingEnabled = true,
    this.lastFiredAt,
    this.fireCount = 0,
    this.acknowledged = false,
    this.disabled = false,
    this.placeLabel,
    this.recurringDaily = false,
  });

  final String id;
  String title;
  final DateTime createdAt;
  String forWhom;
  String? timeLabel;
  bool done;
  bool isMedicine;

  /// First/next fire in device local time.
  DateTime? scheduledAt;

  /// Re-remind every N minutes until taken / disabled.
  int nagIntervalMinutes;

  /// When true, keeps firing after [scheduledAt] until ack/disable.
  bool naggingEnabled;

  DateTime? lastFiredAt;
  int fireCount;
  bool acknowledged;
  bool disabled;

  /// Optional place context, e.g. kitchen.
  String? placeLabel;

  /// If true, rolls [scheduledAt] to next day after acknowledge.
  bool recurringDaily;

  bool get isActive => !done && !disabled && !acknowledged;

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'forWhom': forWhom,
        'timeLabel': timeLabel,
        'done': done,
        'isMedicine': isMedicine,
        'scheduledAt': scheduledAt?.toIso8601String(),
        'nagIntervalMinutes': nagIntervalMinutes,
        'naggingEnabled': naggingEnabled,
        'lastFiredAt': lastFiredAt?.toIso8601String(),
        'fireCount': fireCount,
        'acknowledged': acknowledged,
        'disabled': disabled,
        'placeLabel': placeLabel,
        'recurringDaily': recurringDaily,
      };

  factory ReminderItem.fromMap(Map<dynamic, dynamic> map) => ReminderItem(
        id: map['id'] as String,
        title: map['title'] as String,
        createdAt: DateTime.parse(map['createdAt'] as String),
        forWhom: map['forWhom'] as String? ?? 'Я',
        timeLabel: map['timeLabel'] as String?,
        done: map['done'] as bool? ?? false,
        isMedicine: map['isMedicine'] as bool? ?? false,
        scheduledAt: map['scheduledAt'] != null
            ? DateTime.tryParse(map['scheduledAt'].toString())
            : null,
        nagIntervalMinutes:
            (map['nagIntervalMinutes'] as num?)?.toInt() ?? 5,
        naggingEnabled: map['naggingEnabled'] as bool? ?? true,
        lastFiredAt: map['lastFiredAt'] != null
            ? DateTime.tryParse(map['lastFiredAt'].toString())
            : null,
        fireCount: (map['fireCount'] as num?)?.toInt() ?? 0,
        acknowledged: map['acknowledged'] as bool? ?? false,
        disabled: map['disabled'] as bool? ?? false,
        placeLabel: map['placeLabel'] as String?,
        recurringDaily: map['recurringDaily'] as bool? ?? false,
      );
}
