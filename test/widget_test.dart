import 'package:flutter_test/flutter_test.dart';

import 'package:careagent/services/document_service.dart';
import 'package:careagent/services/task_service.dart';
import 'package:careagent/models/document_item.dart';

void main() {
  test('task parse add command', () {
    final tasks = TaskService();
    final parsed = tasks.parseAddCommand('добавь задачу купить хлеб маме');
    expect(parsed, isNotNull);
    expect(parsed!.title.toLowerCase(), contains('хлеб'));
    expect(parsed.assignee, 'Мама');
  });

  test('document analysis detects bill', () {
    final docs = DocumentService();
    final a = docs.analyzeText(
      'Invoice TOTAL 1500.00 RUB\nPayment due',
      ru: false,
    );
    expect(a.kind, DocumentKind.bill);
    expect(a.amount, isNotNull);
  });

  test('document analysis detects prescription', () {
    final docs = DocumentService();
    final a = docs.analyzeText(
      'Prescription Rx 500mg tablets dosage',
      ru: false,
    );
    expect(a.kind, DocumentKind.prescription);
  });
}
