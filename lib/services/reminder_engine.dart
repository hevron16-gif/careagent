import 'dart:async';

import '../models/reminder_item.dart';
import 'family_cloud_service.dart';
import 'health_service.dart';
import 'reminder_service.dart';
import 'safety_service.dart';

typedef ReminderFireCallback = Future<void> Function(ReminderItem item);

/// Polls due reminders (local device clock) and re-nags until taken/disabled.
class ReminderEngine {
  ReminderEngine({
    required this.reminders,
    required this.health,
    required this.safety,
    this.familyCloud,
    this.onFire,
  });

  final ReminderService reminders;
  final HealthService health;
  final SafetyService safety;
  final FamilyCloudService? familyCloud;
  ReminderFireCallback? onFire;

  Timer? _timer;
  bool _ticking = false;
  final Set<String> _inFlight = {};

  void start({Duration every = const Duration(seconds: 20)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => unawaited(tick()));
    unawaited(tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> tick() async {
    if (_ticking) return;
    _ticking = true;
    try {
      final now = DateTime.now(); // device local
      final due = reminders.dueForFire(now);
      for (final item in due) {
        if (_inFlight.contains(item.id)) continue;
        _inFlight.add(item.id);
        try {
          await reminders.markFired(item.id, at: now);
          if (item.isMedicine) {
            await health.setPendingMedConfirm(item.title);
            await health.setPendingReminderId(item.id);
          }
          await safety.addAlert(
            type: item.isMedicine ? 'med_due' : 'reminder_due',
            messageRu: item.isMedicine
                ? 'Пора лекарство: ${item.title}'
                : 'Напоминание: ${item.title}',
            messageEn: item.isMedicine
                ? 'Medicine due: ${item.title}'
                : 'Reminder: ${item.title}',
            severity: item.isMedicine ? 'warn' : 'info',
          );
          await familyCloud?.publishAlert(
            type: item.isMedicine ? 'med_due' : 'reminder_due',
            messageRu: item.isMedicine
                ? 'Пора лекарство: ${item.title}'
                : 'Напоминание: ${item.title}',
            messageEn: item.isMedicine
                ? 'Medicine due: ${item.title}'
                : 'Reminder: ${item.title}',
            severity: item.isMedicine ? 'warn' : 'info',
          );
          await onFire?.call(item);
        } finally {
          _inFlight.remove(item.id);
        }
      }
    } finally {
      _ticking = false;
    }
  }
}
