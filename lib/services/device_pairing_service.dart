import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/paired_device.dart';

/// Multi-device household pairing (phones, tablets, caregiver devices).
///
/// Local-first: devices share a household code stored in Hive.
/// Ready to swap for cloud sync (Firebase / custom API) without UI rewrite.
class DevicePairingService {
  static const _boxName = 'device_pairing_v1';
  final _uuid = const Uuid();
  late Box _box;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
    // Ensure this install has a stable device id.
    if ((_box.get('localDeviceId') as String?)?.isNotEmpty != true) {
      await _box.put('localDeviceId', _uuid.v4());
    }
    await _touchLocal();
  }

  String get localDeviceId =>
      (_box.get('localDeviceId', defaultValue: '') as String);

  String get householdCode =>
      (_box.get('householdCode', defaultValue: '') as String).trim();

  bool get isLinked => householdCode.isNotEmpty;

  String get localRole =>
      (_box.get('localRole', defaultValue: 'senior') as String);

  String get localName =>
      (_box.get('localName', defaultValue: _defaultName()) as String);

  String get platformLabel {
    if (kIsWeb) return 'web';
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return 'android';
      case TargetPlatform.iOS:
        return 'ios';
      case TargetPlatform.windows:
        return 'windows';
      default:
        return 'other';
    }
  }

  String _defaultName() {
    final p = platformLabel;
    if (p == 'android') return 'Android phone';
    if (p == 'ios') return 'iPhone';
    if (p == 'windows') return 'Windows PC';
    if (p == 'web') return 'Web browser';
    return 'Device';
  }

  List<PairedDevice> get devices {
    final raw = _box.get('devices') as String?;
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => PairedDevice.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveDevices(List<PairedDevice> list) async {
    await _box.put(
      'devices',
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> setLocalName(String name) async {
    await _box.put('localName', name.trim().isEmpty ? _defaultName() : name.trim());
    await _touchLocal();
  }

  Future<void> setLocalRole(String role) async {
    final r = role.trim().toLowerCase();
    await _box.put(
      'localRole',
      (r == 'caregiver' || r == 'tablet') ? r : 'senior',
    );
    await _touchLocal();
  }

  /// Create a new household and register this device as the first member.
  Future<String> createHousehold({String? displayName, String? role}) async {
    final code = _generateCode();
    await _box.put('householdCode', code);
    if (displayName != null) await setLocalName(displayName);
    if (role != null) await setLocalRole(role);
    final me = PairedDevice(
      id: localDeviceId,
      name: localName,
      role: localRole,
      platform: platformLabel,
      pairedAt: DateTime.now(),
      lastSeen: DateTime.now(),
    );
    await _saveDevices([me]);
    return code;
  }

  /// Join an existing household by 6-character code.
  Future<bool> joinHousehold(
    String code, {
    String? displayName,
    String? role,
  }) async {
    final c = code.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (c.length < 4) return false;
    await _box.put('householdCode', c);
    if (displayName != null) await setLocalName(displayName);
    if (role != null) await setLocalRole(role);

    final list = devices;
    final idx = list.indexWhere((d) => d.id == localDeviceId);
    final me = PairedDevice(
      id: localDeviceId,
      name: localName,
      role: localRole,
      platform: platformLabel,
      pairedAt: idx >= 0 ? list[idx].pairedAt : DateTime.now(),
      lastSeen: DateTime.now(),
    );
    if (idx >= 0) {
      list[idx] = me;
    } else {
      list.add(me);
    }
    await _saveDevices(list);
    return true;
  }

  Future<void> unlinkLocal() async {
    await _box.put('householdCode', '');
    await _saveDevices([]);
  }

  Future<void> removeDevice(String id) async {
    final list = devices.where((d) => d.id != id).toList();
    await _saveDevices(list);
  }

  /// Replace device list from cloud merge.
  Future<void> replaceDevices(List<PairedDevice> list) async {
    await _saveDevices(list);
  }

  Future<void> _touchLocal() async {
    if (!isLinked) return;
    final list = devices;
    final idx = list.indexWhere((d) => d.id == localDeviceId);
    final me = PairedDevice(
      id: localDeviceId,
      name: localName,
      role: localRole,
      platform: platformLabel,
      pairedAt: idx >= 0 ? list[idx].pairedAt : DateTime.now(),
      lastSeen: DateTime.now(),
    );
    if (idx >= 0) {
      list[idx] = me;
    } else {
      list.add(me);
    }
    await _saveDevices(list);
  }

  String _generateCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  /// Snapshot for caregiver dashboard / future cloud sync.
  Map<String, dynamic> exportSnapshot() => {
        'householdCode': householdCode,
        'localDeviceId': localDeviceId,
        'devices': devices.map((e) => e.toJson()).toList(),
      };
}
