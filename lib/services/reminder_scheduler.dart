import '../models/reminder_item.dart';
import 'notification_service.dart';
import 'reminder_service.dart';

/// Bridges Hive reminders ↔ OS scheduled notifications.
///
/// Works when the app is backgrounded or the screen is off (Android exact
/// alarms + high-importance channel). In-app [ReminderEngine] still speaks
/// when the process is alive.
class ReminderScheduler {
  ReminderScheduler({
    required this.reminders,
    NotificationService? notifications,
  }) : notifications = notifications ?? NotificationService.instance;

  final ReminderService reminders;
  final NotificationService notifications;

  /// Max re-nags scheduled into the OS (meds need more persistence).
  static const int maxMedSlots = 24;
  static const int maxNormalSlots = 8;

  Future<void> initAndRescheduleAll() async {
    await notifications.init();
    await notifications.requestPermissions();
    await rescheduleAll();
  }

  Future<void> rescheduleAll() async {
    for (final r in reminders.all) {
      await syncReminder(r);
    }
  }

  Future<void> syncReminder(ReminderItem item) async {
    await notifications.cancelReminder(item.id);
    if (!_shouldSchedule(item)) return;

    final start = item.scheduledAt;
    if (start == null) return;

    final now = DateTime.now();
    final intervalMin = item.nagIntervalMinutes.clamp(1, 180);
    final interval = Duration(minutes: intervalMin);
    final slots = item.isMedicine ? maxMedSlots : maxNormalSlots;

    final times = <DateTime>[];
    if (start.isAfter(now.add(const Duration(seconds: 5)))) {
      times.add(start);
      for (var i = 1; i < slots; i++) {
        times.add(start.add(interval * i));
      }
    } else if (item.isActive && item.naggingEnabled) {
      // Overdue / due now: fire ASAP, then keep nagging.
      final last = item.lastFiredAt;
      DateTime next;
      if (last != null) {
        next = last.add(interval);
        if (!next.isAfter(now)) {
          next = now.add(const Duration(seconds: 3));
        }
      } else {
        next = now.add(const Duration(seconds: 3));
      }
      times.add(next);
      for (var i = 1; i < slots; i++) {
        times.add(next.add(interval * i));
      }
    }

    final title = item.isMedicine
        ? (item.title.isEmpty ? 'Лекарство' : 'Лекарство: ${item.title}')
        : (item.title.isEmpty ? 'Напоминание' : item.title);
    final place =
        item.placeLabel != null && item.placeLabel!.trim().isNotEmpty
            ? ' (${item.placeLabel})'
            : '';
    final body = item.isMedicine
        ? 'Пора принять$place. Откройте «Рядом» и скажите «принял» '
            'или нажмите «Принял».'
        : 'Напоминание «Рядом»$place. Откройте приложение.';

    for (var i = 0; i < times.length; i++) {
      await notifications.scheduleAt(
        reminderId: item.id,
        slot: i,
        whenLocal: times[i],
        title: title,
        body: body,
        highPriority: item.isMedicine,
      );
    }
  }

  Future<void> cancel(String id) => notifications.cancelReminder(id);

  bool _shouldSchedule(ReminderItem item) {
    if (!item.isActive) return false;
    if (!item.naggingEnabled) return false;
    if (item.scheduledAt == null) return false;
    return true;
  }
}
