import 'dart:io';

import 'package:careagent/services/reminder_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ReminderService service;

  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('careagent_hive_');
    Hive.init(dir.path);
  });

  setUp(() async {
    service = ReminderService();
    await service.init();
  });

  test('через 1 минуту → ~1 min from now', () {
    final now = DateTime(2026, 7, 26, 12, 0, 0);
    final t = service.resolveLocalSchedule('через 1 минуту', now: now)!;
    expect(t.difference(now).inMinutes, 1);
  });

  test('через 10 минут', () {
    final now = DateTime(2026, 7, 26, 12, 0, 0);
    final t = service.resolveLocalSchedule('через 10 минут', now: now)!;
    expect(t.difference(now).inMinutes, 10);
  });

  test('18:00 today if still ahead', () {
    final now = DateTime(2026, 7, 26, 10, 0, 0);
    final t = service.resolveLocalSchedule('18:00', now: now)!;
    expect(t.hour, 18);
    expect(t.day, 26);
  });

  test('18:00 rolls to tomorrow if past', () {
    final now = DateTime(2026, 7, 26, 19, 0, 0);
    final t = service.resolveLocalSchedule('18:00', now: now)!;
    expect(t.hour, 18);
    expect(t.day, 27);
  });

  test('parse «напомни через 1 минуту воду»', () {
    final p = service.parse('напомни через 1 минуту выпить воду');
    expect(p, isNotNull);
    expect(p!.time, contains('через'));
    expect(p.title.toLowerCase(), contains('вод'));
  });
}
