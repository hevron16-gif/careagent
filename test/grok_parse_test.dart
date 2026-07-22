import 'package:flutter_test/flutter_test.dart';
import 'package:careagent/services/agent_service.dart';
import 'package:careagent/services/document_service.dart';
import 'package:careagent/services/grok_service.dart';
import 'package:careagent/services/health_service.dart';
import 'package:careagent/services/memory_service.dart';
import 'package:careagent/services/payment_service.dart';
import 'package:careagent/services/reminder_service.dart';
import 'package:careagent/services/safety_service.dart';
import 'package:careagent/services/settings_service.dart';
import 'package:careagent/services/task_service.dart';

void main() {
  test('detectLocale russian vs english', () {
    final agent = AgentService(
      memory: MemoryService(),
      tasks: TaskService(),
      documents: DocumentService(),
      reminders: ReminderService(),
      payments: PaymentService(),
      settings: SettingsService(),
      health: HealthService(),
      safety: SafetyService(),
      grok: GrokService(),
    );
    expect(agent.detectLocale('Привет, как дела?'), AgentLocale.ru);
    expect(agent.detectLocale('Hello there'), AgentLocale.en);
  });

  test('GrokResult factories', () {
    final ok = GrokResult.ok('hello');
    expect(ok.ok, isTrue);
    expect(ok.text, 'hello');
    final fail = GrokResult.fail('boom');
    expect(fail.ok, isFalse);
    expect(fail.error, 'boom');
  });
}
