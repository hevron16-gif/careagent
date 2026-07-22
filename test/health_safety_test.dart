import 'package:flutter_test/flutter_test.dart';
import 'package:careagent/services/safety_service.dart';

void main() {
  test('scam detection Russian', () {
    final s = SafetyService();
    final w = s.detectScam(
      'Срочно переведите деньги на карту',
      ru: true,
    );
    expect(w, isNotNull);
    expect(w!.toLowerCase(), contains('мошен'));
  });

  test('scam detection ignores normal text', () {
    final s = SafetyService();
    expect(s.detectScam('Напомни про таблетки вечером', ru: true), isNull);
  });
}
