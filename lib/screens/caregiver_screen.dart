import 'package:flutter/material.dart';

import '../services/caregiver_service.dart';
import '../services/health_service.dart';
import '../services/safety_service.dart';
import '../services/task_service.dart';

/// Caregiver dashboard — statuses, meds, alerts (no private chats).
class CaregiverScreen extends StatefulWidget {
  const CaregiverScreen({
    super.key,
    required this.caregiver,
    required this.safety,
    required this.health,
    required this.tasks,
    required this.isRu,
  });

  final CaregiverService caregiver;
  final SafetyService safety;
  final HealthService health;
  final TaskService tasks;
  final bool isRu;

  @override
  State<CaregiverScreen> createState() => _CaregiverScreenState();
}

class _CaregiverScreenState extends State<CaregiverScreen> {
  final _taskCtrl = TextEditingController();

  @override
  void dispose() {
    _taskCtrl.dispose();
    super.dispose();
  }

  Color _statusColor(String status) {
    final s = status.toLowerCase();
    if (s.contains('вниман') || s.contains('attention') || s.contains('sos')) {
      return const Color(0xFFC62828);
    }
    if (s.contains('отклон') || s.contains('unusual')) {
      return const Color(0xFFEF6C00);
    }
    return const Color(0xFF2E7D32);
  }

  @override
  Widget build(BuildContext context) {
    final ru = widget.isRu;
    final status = widget.caregiver.overallStatus(ru: ru);
    final summary = widget.caregiver.dailySummary(ru: ru);
    final alerts = widget.safety.alerts;
    final meds = widget.health.medLogsToday();
    final color = _statusColor(status);

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAFB),
      appBar: AppBar(
        title: Text(ru ? 'Панель ухаживающего' : 'Caregiver panel'),
        actions: [
          TextButton(
            onPressed: () async {
              await widget.safety.markAlertsRead();
              setState(() {});
            },
            child: Text(ru ? 'Прочитано' : 'Mark read'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                Icon(Icons.favorite_rounded, color: color, size: 36),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ru ? 'Статус' : 'Status',
                        style: TextStyle(
                          fontSize: 16,
                          color: Colors.black.withValues(alpha: 0.5),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        status,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: color,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            ru ? 'Сводка' : 'Summary',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.black12),
            ),
            child: Text(summary, style: const TextStyle(fontSize: 15, height: 1.4)),
          ),
          const SizedBox(height: 18),
          Text(
            ru ? 'Лекарства сегодня' : 'Meds today',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (meds.isEmpty)
            Text(ru ? 'Записей нет' : 'No entries')
          else
            ...meds.take(10).map((m) {
              final ok = m['taken'] == true;
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  ok ? Icons.check_circle : Icons.cancel,
                  color: ok ? Colors.green : Colors.orange,
                ),
                title: Text('${m['name']}'),
                subtitle: Text(
                  ok
                      ? (ru ? 'Принято' : 'Taken')
                      : (ru ? 'Пропущено' : 'Skipped'),
                ),
              );
            }),
          const SizedBox(height: 12),
          Text(
            ru ? 'События' : 'Events',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          if (alerts.isEmpty)
            Text(ru ? 'Событий нет' : 'No events')
          else
            ...alerts.take(15).map((a) {
              final sev = a['severity']?.toString() ?? 'info';
              final icon = sev == 'critical'
                  ? Icons.warning_amber_rounded
                  : sev == 'warn'
                      ? Icons.info_outline
                      : Icons.notifications_none;
              return Card(
                child: ListTile(
                  leading: Icon(
                    icon,
                    color: sev == 'critical' ? Colors.red : Colors.blueGrey,
                  ),
                  title: Text(
                    ru ? '${a['messageRu']}' : '${a['messageEn']}',
                  ),
                  subtitle: Text('${a['at']}'.replaceFirst('T', ' ').split('.').first),
                ),
              );
            }),
          const SizedBox(height: 18),
          Text(
            ru ? 'Добавить задачу подопечному' : 'Add task for care recipient',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _taskCtrl,
                  decoration: InputDecoration(
                    hintText: ru
                        ? 'Например: оплати интернет'
                        : 'e.g. pay internet bill',
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () async {
                  final t = _taskCtrl.text.trim();
                  if (t.isEmpty) return;
                  await widget.caregiver.addCaregiverTaskHint(t, ru: ru);
                  _taskCtrl.clear();
                  if (!mounted) return;
                  setState(() {});
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    SnackBar(
                      content: Text(
                        ru ? 'Задача добавлена' : 'Task added',
                      ),
                    ),
                  );
                },
                child: Text(ru ? 'Добавить' : 'Add'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            ru
                ? 'Приватность: личные разговоры не показываются. '
                    'Только статусы, лекарства, задачи и экстренные события.'
                : 'Privacy: private chats are hidden. '
                    'Only status, meds, tasks and emergency events.',
            style: TextStyle(
              fontSize: 13,
              color: Colors.black.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}
