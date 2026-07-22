/// A phone/tablet linked to the same household CareAgent account.
class PairedDevice {
  PairedDevice({
    required this.id,
    required this.name,
    required this.role,
    required this.platform,
    required this.pairedAt,
    this.lastSeen,
  });

  final String id;
  final String name;

  /// senior | caregiver | tablet
  final String role;

  /// android | ios | web | windows
  final String platform;
  final DateTime pairedAt;
  final DateTime? lastSeen;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role,
        'platform': platform,
        'pairedAt': pairedAt.toIso8601String(),
        'lastSeen': lastSeen?.toIso8601String(),
      };

  factory PairedDevice.fromJson(Map<String, dynamic> j) => PairedDevice(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Device',
        role: j['role']?.toString() ?? 'senior',
        platform: j['platform']?.toString() ?? 'android',
        pairedAt: DateTime.tryParse(j['pairedAt']?.toString() ?? '') ??
            DateTime.now(),
        lastSeen: DateTime.tryParse(j['lastSeen']?.toString() ?? ''),
      );
}
