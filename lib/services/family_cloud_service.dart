import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/family_task.dart';
import '../models/paired_device.dart';
import '../models/reminder_item.dart';
import 'api_config.dart';
import 'device_pairing_service.dart';
import 'reminder_service.dart';
import 'safety_service.dart';
import 'task_service.dart';

/// Cloud household sync via Netlify family-api + Blobs.
class FamilyCloudService {
  FamilyCloudService({
    required this.pairing,
    required this.reminders,
    required this.tasks,
    required this.safety,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final DevicePairingService pairing;
  final ReminderService reminders;
  final TaskService tasks;
  final SafetyService safety;
  final http.Client _client;

  Timer? _poll;
  String? lastError;
  DateTime? lastSyncAt;
  List<Map<String, dynamic>> cloudAlerts = [];
  String? lastBackend;

  /// Called when a new SOS appears from another device in the household.
  void Function(Map<String, dynamic> alert)? onRemoteSos;

  /// Called when a new family chat message arrives for this device.
  void Function(Map<String, dynamic> message)? onRemoteMessage;

  List<Map<String, dynamic>> familyMessages = [];

  final Set<String> _seenAlertIds = {};
  final Set<String> _seenMessageIds = {};
  bool _alertsSeeded = false;
  bool _messagesSeeded = false;

  static String get apiBase {
    // Same product host as care-proxy (Netlify).
    const origin = 'https://avtodiagnostika-ai.netlify.app';
    if (ApiConfig.proxyFromEnv.trim().isNotEmpty) {
      final h = ApiConfig.proxyFromEnv
          .trim()
          .replaceAll(RegExp(r'/care-proxy/?$'), '')
          .replaceAll(RegExp(r'/$'), '');
      return '$h/family-api';
    }
    return '$origin/family-api';
  }

  Map<String, dynamic> _deviceJson() => {
        'id': pairing.localDeviceId,
        'name': pairing.localName,
        'role': pairing.localRole,
        'platform': pairing.platformLabel,
        'pairedAt': DateTime.now().toIso8601String(),
        'lastSeen': DateTime.now().toIso8601String(),
      };

  void startPolling({Duration every = const Duration(seconds: 12)}) {
    _poll?.cancel();
    // Push local + merge remote so family stays in sync.
    _poll = Timer.periodic(every, (_) => unawaited(pushLocal()));
    unawaited(pushLocal());
  }

  void stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  Future<void> dispose() async {
    stopPolling();
    _client.close();
  }

  Future<Map<String, dynamic>?> _post(Map<String, dynamic> body) async {
    try {
      final res = await _client
          .post(
            Uri.parse(apiBase),
            headers: {
              'Content-Type': 'application/json',
              'X-Care-Device': pairing.localDeviceId,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        lastError = 'HTTP ${res.statusCode}: ${res.body}';
        return null;
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) {
        lastError = 'bad response';
        return null;
      }
      lastError = null;
      lastSyncAt = DateTime.now();
      final map = Map<String, dynamic>.from(decoded);
      if (map['backend'] != null) {
        lastBackend = map['backend'].toString();
      }
      return map;
    } catch (e) {
      lastError = e.toString();
      return null;
    }
  }

  Future<bool> createOrJoinCloud({required bool create}) async {
    if (!pairing.isLinked && !create) return false;
    final code = pairing.householdCode;
    final action = create ? 'create' : 'join';
    final body = <String, dynamic>{
      'action': action,
      if (code.isNotEmpty) 'code': code,
      'device': _deviceJson(),
      'reminders': reminders.all.map((e) => e.toMap()).toList(),
      'tasks': tasks.all.map((e) => e.toMap()).toList(),
    };
    final res = await _post(body);
    if (res == null) return false;
    final hh = res['household'];
    if (hh is Map && hh['code'] != null) {
      final c = hh['code'].toString();
      if (c.isNotEmpty && c != pairing.householdCode) {
        await pairing.joinHousehold(c, role: pairing.localRole);
      }
      await _applyHousehold(Map<String, dynamic>.from(hh));
      return true;
    }
    return false;
  }

  Future<bool> pushLocal() async {
    if (!pairing.isLinked) return false;
    final deleted = reminders.deletedIds.toList();
    final res = await _post({
      'action': 'push',
      'code': pairing.householdCode,
      'device': _deviceJson(),
      'reminders': reminders.all.map((e) => e.toMap()).toList(),
      // So cloud does not resurrect locally deleted items.
      'deletedReminderIds': deleted,
      'tasks': tasks.all.map((e) => e.toMap()).toList(),
    });
    if (res == null) return false;
    final hh = res['household'];
    if (hh is Map) {
      await _applyHousehold(Map<String, dynamic>.from(hh));
      // Keep local tombstones — cloud may still get pushes from other devices.
    }
    return true;
  }

  Future<bool> pullAndApply() async {
    if (!pairing.isLinked) return false;
    final res = await _post({
      'action': 'pull',
      'code': pairing.householdCode,
      'device': _deviceJson(),
    });
    if (res == null) return false;
    final hh = res['household'];
    if (hh is Map) {
      await _applyHousehold(Map<String, dynamic>.from(hh));
      return true;
    }
    return false;
  }

  Future<bool> publishSos({
    required String messageRu,
    required String messageEn,
    String? locationUrl,
  }) async {
    if (!pairing.isLinked) {
      // Still try create? no — need code
      return false;
    }
    final res = await _post({
      'action': 'sos',
      'code': pairing.householdCode,
      'device': _deviceJson(),
      'messageRu': messageRu,
      'messageEn': messageEn,
      'locationUrl': locationUrl,
    });
    if (res == null) return false;
    final hh = res['household'];
    if (hh is Map) {
      await _applyHousehold(Map<String, dynamic>.from(hh));
    }
    return true;
  }

  /// Soft family alert (med taken, geo, pulse) via alerts merge on push.
  Future<bool> publishAlert({
    required String type,
    required String messageRu,
    required String messageEn,
    String severity = 'info',
    String? locationUrl,
  }) async {
    if (!pairing.isLinked) return false;
    final alert = {
      'id': 'a-${DateTime.now().millisecondsSinceEpoch}',
      'type': type,
      'severity': severity,
      'messageRu': messageRu,
      'messageEn': messageEn,
      'locationUrl': locationUrl,
      'fromDevice': _deviceJson(),
      'createdAt': DateTime.now().toIso8601String(),
      'updatedAt': DateTime.now().toIso8601String(),
    };
    final res = await _post({
      'action': 'push',
      'code': pairing.householdCode,
      'device': _deviceJson(),
      'alerts': [alert],
      'reminders': reminders.all.map((e) => e.toMap()).toList(),
      'deletedReminderIds': reminders.deletedIds.toList(),
      'tasks': tasks.all.map((e) => e.toMap()).toList(),
    });
    if (res == null) return false;
    final hh = res['household'];
    if (hh is Map) {
      await _applyHousehold(Map<String, dynamic>.from(hh));
    }
    return true;
  }

  /// Send text/voice-transcript message to one device or all family.
  /// [to] = 'all' or target device id.
  Future<bool> sendFamilyMessage({
    required String text,
    String to = 'all',
    bool isVoice = false,
  }) async {
    if (!pairing.isLinked) return false;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final res = await _post({
      'action': 'message',
      'code': pairing.householdCode,
      'device': _deviceJson(),
      'text': trimmed,
      'to': to,
      'isVoice': isVoice,
      'type': 'chat',
    });
    if (res == null) return false;
    final hh = res['household'];
    if (hh is Map) {
      await _applyHousehold(Map<String, dynamic>.from(hh));
    }
    return true;
  }

  Future<void> _applyHousehold(Map<String, dynamic> hh) async {
    // Devices
    final devicesRaw = hh['devices'];
    if (devicesRaw is List) {
      final list = <PairedDevice>[];
      for (final e in devicesRaw) {
        if (e is Map) {
          try {
            list.add(
              PairedDevice.fromJson(Map<String, dynamic>.from(e)),
            );
          } catch (_) {}
        }
      }
      await pairing.replaceDevices(list);
    }

    // Reminders — merge into Hive (never resurrect local deletes)
    final remRaw = hh['reminders'];
    if (remRaw is List) {
      for (final e in remRaw) {
        if (e is! Map) continue;
        try {
          final item = ReminderItem.fromMap(Map<dynamic, dynamic>.from(e));
          if (reminders.isDeletedId(item.id)) continue;
          await reminders.upsert(item);
        } catch (_) {}
      }
    }

    // Tasks
    final taskRaw = hh['tasks'];
    if (taskRaw is List) {
      for (final e in taskRaw) {
        if (e is! Map) continue;
        try {
          final item = FamilyTask.fromMap(Map<dynamic, dynamic>.from(e));
          await tasks.upsert(item);
        } catch (_) {}
      }
    }

    // Alerts for caregiver UI (+ surface remote SOS)
    final alertsRaw = hh['alerts'];
    cloudAlerts = [];
    if (alertsRaw is List) {
      for (final e in alertsRaw) {
        if (e is Map) {
          cloudAlerts.add(Map<String, dynamic>.from(e));
        }
      }
    }

    // Newest first
    cloudAlerts.sort((a, b) {
      final ta = DateTime.tryParse('${a['createdAt'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final tb = DateTime.tryParse('${b['createdAt'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return tb.compareTo(ta);
    });

    // Family chat messages
    final msgRaw = hh['messages'];
    familyMessages = [];
    if (msgRaw is List) {
      for (final e in msgRaw) {
        if (e is Map) {
          familyMessages.add(Map<String, dynamic>.from(e));
        }
      }
    }
    familyMessages.sort((a, b) {
      final ta = DateTime.tryParse('${a['createdAt'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final tb = DateTime.tryParse('${b['createdAt'] ?? ''}') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return tb.compareTo(ta);
    });

    // First sync: seed seen ids (no flood of old events).
    if (!_alertsSeeded) {
      for (final a in cloudAlerts) {
        final id = (a['id'] ?? '').toString();
        if (id.isNotEmpty) _seenAlertIds.add(id);
      }
      _alertsSeeded = true;
    } else {
      for (final a in cloudAlerts) {
        final id = (a['id'] ?? '').toString();
        if (id.isEmpty) continue;
        final isNew = !_seenAlertIds.contains(id);
        _seenAlertIds.add(id);
        if (!isNew) continue;

        final type = (a['type'] ?? '').toString();
        final from = a['fromDevice'];
        final fromId = from is Map ? (from['id'] ?? '').toString() : '';
        if (fromId.isNotEmpty && fromId == pairing.localDeviceId) continue;

        final msgRu = (a['messageRu'] ?? 'SOS семьи').toString();
        final msgEn = (a['messageEn'] ?? 'Family SOS').toString();
        await safety.addAlert(
          type: type.isEmpty ? 'sos' : type,
          messageRu: msgRu,
          messageEn: msgEn,
          severity: (a['severity'] ?? 'critical').toString(),
        );

        if (type == 'sos' ||
            (type.isEmpty && msgRu.toUpperCase().contains('SOS'))) {
          onRemoteSos?.call(a);
        }
      }
    }

    if (!_messagesSeeded) {
      for (final m in familyMessages) {
        final id = (m['id'] ?? '').toString();
        if (id.isNotEmpty) _seenMessageIds.add(id);
      }
      _messagesSeeded = true;
    } else {
      for (final m in familyMessages) {
        final id = (m['id'] ?? '').toString();
        if (id.isEmpty) continue;
        final isNew = !_seenMessageIds.contains(id);
        _seenMessageIds.add(id);
        if (!isNew) continue;

        final from = m['fromDevice'];
        final fromId = from is Map ? (from['id'] ?? '').toString() : '';
        if (fromId.isNotEmpty && fromId == pairing.localDeviceId) continue;

        final to = (m['to'] ?? 'all').toString();
        if (to != 'all' && to != pairing.localDeviceId) continue;

        onRemoteMessage?.call(m);
      }
    }

    while (_seenAlertIds.length > 200) {
      _seenAlertIds.remove(_seenAlertIds.first);
    }
    while (_seenMessageIds.length > 400) {
      _seenMessageIds.remove(_seenMessageIds.first);
    }
  }
}
