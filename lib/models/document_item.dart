enum DocumentKind { bill, prescription, other }

class DocumentItem {
  DocumentItem({
    required this.id,
    required this.title,
    required this.imagePath,
    required this.createdAt,
    this.recognizedText = '',
    this.summary = '',
    this.kind = DocumentKind.other,
    this.amount,
    this.currency,
    this.vendor,
  });

  final String id;
  String title;
  final String imagePath;
  final DateTime createdAt;
  String recognizedText;
  String summary;
  DocumentKind kind;
  double? amount;
  String? currency;
  String? vendor;

  String kindLabel(bool ru) {
    switch (kind) {
      case DocumentKind.bill:
        return ru ? 'Счёт' : 'Bill';
      case DocumentKind.prescription:
        return ru ? 'Рецепт' : 'Prescription';
      case DocumentKind.other:
        return ru ? 'Документ' : 'Document';
    }
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'imagePath': imagePath,
        'createdAt': createdAt.toIso8601String(),
        'recognizedText': recognizedText,
        'summary': summary,
        'kind': kind.name,
        'amount': amount,
        'currency': currency,
        'vendor': vendor,
      };

  factory DocumentItem.fromMap(Map<dynamic, dynamic> map) => DocumentItem(
        id: map['id'] as String,
        title: map['title'] as String,
        imagePath: map['imagePath'] as String,
        createdAt: DateTime.parse(map['createdAt'] as String),
        recognizedText: map['recognizedText'] as String? ?? '',
        summary: map['summary'] as String? ?? '',
        kind: DocumentKind.values.firstWhere(
          (k) => k.name == (map['kind'] as String? ?? 'other'),
          orElse: () => DocumentKind.other,
        ),
        amount: (map['amount'] as num?)?.toDouble(),
        currency: map['currency'] as String?,
        vendor: map['vendor'] as String?,
      );
}
