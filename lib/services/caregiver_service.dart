import 'health_service.dart';
import 'memory_service.dart';
import 'reminder_service.dart';
import 'safety_service.dart';
import 'task_service.dart';

/// Builds caregiver dashboard status + daily/weekly summaries.
class CaregiverService {
  CaregiverService({
    required this.safety,
    required this.health,
    required this.memory,
    required this.tasks,
    required this.reminders,
  });

  final SafetyService safety;
  final HealthService health;
  final MemoryService memory;
  final TaskService tasks;
  final ReminderService reminders;

  String overallStatus({required bool ru}) =>
      safety.statusForCaregiver(ru: ru);

  String dailySummary({required bool ru}) {
    final meds = health.medLogsToday();
    final taken = meds.where((m) => m['taken'] == true).length;
    final skipped = meds.where((m) => m['taken'] != true).length;
    final openTasks = tasks.open.length;
    final openRem = reminders.open.length;
    final inactive = safety.minutesSinceActivity;
    final alerts = safety.alerts.take(5).toList();
    final name = memory.userName ?? (ru ? 'Подопечный' : 'Care recipient');

    if (ru) {
      final buf = StringBuffer('Сводка · $name\n');
      buf.writeln('Статус: ${overallStatus(ru: true)}');
      buf.writeln('Лекарства сегодня: принято $taken, пропущено $skipped');
      buf.writeln('Открытых задач: $openTasks · напоминаний: $openRem');
      buf.writeln('Без активности: $inactive мин.');
      if (alerts.isNotEmpty) {
        buf.writeln('Последние события:');
        for (final a in alerts) {
          buf.writeln('• ${a['messageRu']}');
        }
      }
      buf.writeln(
        'Показаны только согласованные данные. Личные разговоры скрыты.',
      );
      return buf.toString().trim();
    }

    final buf = StringBuffer('Summary · $name\n');
    buf.writeln('Status: ${overallStatus(ru: false)}');
    buf.writeln('Meds today: taken $taken, skipped $skipped');
    buf.writeln('Open tasks: $openTasks · reminders: $openRem');
    buf.writeln('Inactive: $inactive min.');
    if (alerts.isNotEmpty) {
      buf.writeln('Recent events:');
      for (final a in alerts) {
        buf.writeln('• ${a['messageEn']}');
      }
    }
    buf.writeln('Only agreed data is shown. Private chats are hidden.');
    return buf.toString().trim();
  }

  Future<void> addCaregiverTaskHint(String title, {required bool ru}) async {
    await tasks.add(title: title, assignee: 'Я');
    await safety.addAlert(
      type: 'caregiver_task',
      messageRu: 'Ухаживающий добавил: $title',
      messageEn: 'Caregiver added: $title',
      severity: 'info',
    );
  }
}
