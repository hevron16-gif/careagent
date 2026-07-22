import 'dart:io';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/document_item.dart';
import 'ocr_service.dart';

class DocumentService {
  static const _boxName = 'documents';

  late Box _box;
  final _uuid = const Uuid();
  final _picker = ImagePicker();
  final _ocr = OcrService();

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  List<DocumentItem> get all {
    return _box.values
        .map((e) => DocumentItem.fromMap(Map<dynamic, dynamic>.from(e as Map)))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<DocumentItem?> pickAndAnalyze({
    ImageSource source = ImageSource.gallery,
    bool ru = true,
  }) async {
    final file = await _picker.pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 2000,
    );
    if (file == null) return null;

    final dir = await getApplicationDocumentsDirectory();
    final docsDir = Directory('${dir.path}/care_docs');
    if (!await docsDir.exists()) {
      await docsDir.create(recursive: true);
    }

    final id = _uuid.v4();
    final ext = file.path.split('.').last;
    final savedPath = '${docsDir.path}/$id.$ext';
    await File(file.path).copy(savedPath);

    final text = await _ocr.recognize(savedPath);
    final analysis = analyzeText(text, ru: ru);

    final item = DocumentItem(
      id: id,
      title: analysis.title,
      imagePath: savedPath,
      createdAt: DateTime.now(),
      recognizedText: text,
      summary: analysis.summary,
      kind: analysis.kind,
      amount: analysis.amount,
      currency: analysis.currency,
      vendor: analysis.vendor,
    );
    await _box.put(id, item.toMap());
    return item;
  }

  /// Rule-based analysis for bills / prescriptions / generic docs.
  ({
    DocumentKind kind,
    String title,
    String summary,
    double? amount,
    String? currency,
    String? vendor,
  }) analyzeText(String text, {required bool ru}) {
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final lower = clean.toLowerCase();

    var kind = DocumentKind.other;
    if (_isPrescription(lower)) {
      kind = DocumentKind.prescription;
    } else if (_isBill(lower)) {
      kind = DocumentKind.bill;
    }

    final amount = _extractAmount(clean);
    final currency = _extractCurrency(clean, lower);
    final vendor = _extractVendor(clean);

    String title;
    if (kind == DocumentKind.prescription) {
      title = vendor != null
          ? (ru ? 'Рецепт · $vendor' : 'Rx · $vendor')
          : (ru ? 'Рецепт' : 'Prescription');
    } else if (kind == DocumentKind.bill) {
      final money = amount != null
          ? ' ${amount.toStringAsFixed(0)}${currency != null ? ' $currency' : ''}'
          : '';
      title = vendor != null
          ? (ru ? 'Счёт · $vendor$money' : 'Bill · $vendor$money')
          : (ru ? 'Счёт$money' : 'Bill$money');
    } else {
      title = _firstLine(clean, fallback: ru ? 'Документ' : 'Document');
    }

    final summary = _buildSummary(
      clean: clean,
      kind: kind,
      amount: amount,
      currency: currency,
      vendor: vendor,
      ru: ru,
    );

    return (
      kind: kind,
      title: title,
      summary: summary,
      amount: amount,
      currency: currency,
      vendor: vendor,
    );
  }

  bool _isPrescription(String lower) {
    const keys = [
      'рецепт',
      'prescription',
      'rx',
      'pharmacy',
      'аптека',
      'мг',
      'mg',
      'таблет',
      'capsule',
      'dosage',
      'дозиров',
      'сироп',
      'врач',
      'doctor',
    ];
    return keys.any(lower.contains);
  }

  bool _isBill(String lower) {
    const keys = [
      'счёт',
      'счет',
      'invoice',
      'bill',
      'итого',
      'total',
      'к оплате',
      'amount due',
      'ндс',
      'vat',
      'оплата',
      'payment',
      'руб',
      'rub',
      'usd',
      '€',
      '\$',
    ];
    return keys.any(lower.contains);
  }

  double? _extractAmount(String text) {
    final patterns = [
      RegExp(
        r'(?:итого|total|к оплате|sum|amount)[^\d]{0,12}(\d+[\s.,]\d{2}|\d+)',
        caseSensitive: false,
      ),
      RegExp(r'(\d+[\s.,]\d{2})\s*(?:руб|rub|₽|usd|\$|eur|€)', caseSensitive: false),
      RegExp(r'(?:руб|rub|₽|usd|\$)\s*(\d+[\s.,]\d{2}|\d+)', caseSensitive: false),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(text);
      if (m != null) {
        final raw = m.group(1)!.replaceAll(' ', '').replaceAll(',', '.');
        final v = double.tryParse(raw);
        if (v != null) return v;
      }
    }
    return null;
  }

  String? _extractCurrency(String text, String lower) {
    if (lower.contains('usd') || text.contains(r'$')) return 'USD';
    if (lower.contains('eur') || text.contains('€')) return 'EUR';
    if (lower.contains('руб') || lower.contains('rub') || text.contains('₽')) {
      return 'RUB';
    }
    return null;
  }

  String? _extractVendor(String text) {
    final lines = text
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.length > 2)
        .toList();
    if (lines.isEmpty) return null;
    final first = lines.first;
    if (first.length > 40) return '${first.substring(0, 40)}…';
    return first;
  }

  String _firstLine(String text, {required String fallback}) {
    final line = text
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .firstWhere((e) => e.length > 2, orElse: () => '');
    if (line.isEmpty) return fallback;
    return line.length > 40 ? '${line.substring(0, 40)}…' : line;
  }

  String _buildSummary({
    required String clean,
    required DocumentKind kind,
    required double? amount,
    required String? currency,
    required String? vendor,
    required bool ru,
  }) {
    if (clean.isEmpty) {
      return ru
          ? 'Текст не распознан. Фото сохранено — можно оплатить вручную.'
          : 'No text recognized. Photo saved — you can pay manually.';
    }

    final parts = <String>[];
    if (kind == DocumentKind.bill) {
      parts.add(ru ? 'Тип: счёт' : 'Type: bill');
    } else if (kind == DocumentKind.prescription) {
      parts.add(ru ? 'Тип: рецепт' : 'Type: prescription');
    }
    if (vendor != null) {
      parts.add(ru ? 'Источник: $vendor' : 'Source: $vendor');
    }
    if (amount != null) {
      parts.add(
        ru
            ? 'Сумма: ${amount.toStringAsFixed(0)}${currency != null ? ' $currency' : ''}'
            : 'Amount: ${amount.toStringAsFixed(0)}${currency != null ? ' $currency' : ''}',
      );
    }
    final snippet =
        clean.length > 120 ? '${clean.substring(0, 120)}…' : clean;
    parts.add(snippet);
    return parts.join('. ');
  }

  Future<void> remove(String id) async {
    final raw = _box.get(id);
    if (raw != null) {
      final item =
          DocumentItem.fromMap(Map<dynamic, dynamic>.from(raw as Map));
      final f = File(item.imagePath);
      if (await f.exists()) {
        await f.delete();
      }
    }
    await _box.delete(id);
  }

  String formatList({required bool ru}) {
    final docs = all;
    if (docs.isEmpty) {
      return ru
          ? 'Документов нет. Скажите «загрузи счёт» или «загрузи рецепт».'
          : 'No documents. Say "upload bill" or "upload prescription".';
    }
    final buf = StringBuffer(ru ? 'Ваши документы:\n' : 'Your documents:\n');
    for (var i = 0; i < docs.length && i < 8; i++) {
      final d = docs[i];
      buf.writeln('${i + 1}. [${d.kindLabel(ru)}] ${d.title}');
    }
    return buf.toString().trim();
  }

  /// Latest bill amount if present (for pay commands).
  double? get latestBillAmount {
    for (final d in all) {
      if (d.kind == DocumentKind.bill && d.amount != null) {
        return d.amount;
      }
    }
    return null;
  }

  Future<void> dispose() => _ocr.dispose();
}
