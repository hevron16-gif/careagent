import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

/// Virtual card stub (no real payment API).
class PaymentService {
  static const _boxName = 'virtual_card';

  late Box _box;
  final _uuid = const Uuid();

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
    if (!_box.containsKey('balance')) {
      await _box.put('balance', 1000.0); // demo starting balance
      await _box.put('currency', 'RUB');
      await _box.put('cardLast4', '4242');
      await _box.put('holder', 'CareAgent Family');
      await _box.put('transactions', <dynamic>[]);
    }
  }

  double get balance => (_box.get('balance') as num?)?.toDouble() ?? 0;
  String get currency => _box.get('currency', defaultValue: 'RUB') as String;
  String get cardLast4 => _box.get('cardLast4', defaultValue: '4242') as String;
  String get holder =>
      _box.get('holder', defaultValue: 'CareAgent Family') as String;
  bool get isActive => _box.get('isActive', defaultValue: true) as bool;

  List<Map<String, dynamic>> get transactions {
    final raw = _box.get('transactions');
    if (raw is! List) return [];
    return raw.map((e) {
      if (e is Map) {
        return Map<String, dynamic>.from(e);
      }
      return <String, dynamic>{};
    }).toList();
  }

  Future<void> setHolder(String name) async {
    await _box.put('holder', name);
  }

  /// Demo charge — always succeeds if amount > 0 and balance allows.
  Future<PaymentResult> pay({
    required double amount,
    required String description,
  }) async {
    if (amount <= 0) {
      return PaymentResult(
        ok: false,
        messageRu: 'Сумма должна быть больше нуля.',
        messageEn: 'Amount must be greater than zero.',
      );
    }
    if (!isActive) {
      return PaymentResult(
        ok: false,
        messageRu: 'Карта отключена (демо).',
        messageEn: 'Card is disabled (demo).',
      );
    }
    if (amount > balance) {
      return PaymentResult(
        ok: false,
        messageRu: 'Недостаточно средств. Баланс: ${balance.toStringAsFixed(0)} $currency.',
        messageEn: 'Insufficient funds. Balance: ${balance.toStringAsFixed(0)} $currency.',
      );
    }

    final newBalance = balance - amount;
    await _box.put('balance', newBalance);

    final tx = {
      'id': _uuid.v4(),
      'amount': amount,
      'description': description,
      'at': DateTime.now().toIso8601String(),
      'status': 'stub_success',
    };
    final list = transactions.map((e) => Map<String, dynamic>.from(e)).toList();
    list.insert(0, tx);
    while (list.length > 50) {
      list.removeLast();
    }
    await _box.put('transactions', list);

    return PaymentResult(
      ok: true,
      messageRu:
          'Оплата (заглушка) прошла: ${amount.toStringAsFixed(0)} $currency. '
          'Остаток: ${newBalance.toStringAsFixed(0)} $currency. ****$cardLast4',
      messageEn:
          'Demo payment OK: ${amount.toStringAsFixed(0)} $currency. '
          'Left: ${newBalance.toStringAsFixed(0)} $currency. ****$cardLast4',
      transactionId: tx['id'] as String,
    );
  }

  Future<void> topUp(double amount) async {
    await _box.put('balance', balance + amount);
  }

  String formatSummary({required bool ru}) {
    return ru
        ? 'Виртуальная карта ****$cardLast4\n'
            'Держатель: $holder\n'
            'Баланс: ${balance.toStringAsFixed(0)} $currency\n'
            'Режим: демо-заглушка (без реального API).'
        : 'Virtual card ****$cardLast4\n'
            'Holder: $holder\n'
            'Balance: ${balance.toStringAsFixed(0)} $currency\n'
            'Mode: demo stub (no real payment API).';
  }

  /// Short one-liner for AI context.
  String statusBrief({required bool ru}) {
    return ru
        ? '****$cardLast4 · ${balance.toStringAsFixed(0)} $currency · демо'
        : '****$cardLast4 · ${balance.toStringAsFixed(0)} $currency · demo';
  }
}

class PaymentResult {
  PaymentResult({
    required this.ok,
    required this.messageRu,
    required this.messageEn,
    this.transactionId,
  });

  final bool ok;
  final String messageRu;
  final String messageEn;
  final String? transactionId;

  String message(bool ru) => ru ? messageRu : messageEn;
}
