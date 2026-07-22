import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../models/smart_home_device.dart';

/// Smart-home integration layer for US market.
///
/// Demo provider works offline. Cloud providers (Google Home, Alexa,
/// SmartThings, Home Assistant) are scaffolded — OAuth tokens plug in later.
class SmartHomeService {
  static const _boxName = 'smart_home_v1';
  final _uuid = const Uuid();
  late Box _box;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
    if (devices.isEmpty) {
      await _seedDemoDevices();
    }
  }

  bool get demoMode =>
      _box.get('demoMode', defaultValue: true) as bool;

  Future<void> setDemoMode(bool value) async {
    await _box.put('demoMode', value);
    if (value && devices.isEmpty) await _seedDemoDevices();
  }

  Set<SmartHomeProvider> get enabledProviders {
    final raw = _box.get('providers') as String?;
    if (raw == null || raw.isEmpty) {
      return {SmartHomeProvider.demo};
    }
    try {
      final list = (jsonDecode(raw) as List).map((e) => e.toString()).toSet();
      final out = <SmartHomeProvider>{};
      for (final p in SmartHomeProvider.values) {
        if (list.contains(p.name)) out.add(p);
      }
      return out.isEmpty ? {SmartHomeProvider.demo} : out;
    } catch (_) {
      return {SmartHomeProvider.demo};
    }
  }

  Future<void> setProviderEnabled(SmartHomeProvider p, bool on) async {
    final s = enabledProviders;
    if (on) {
      s.add(p);
    } else {
      s.remove(p);
      if (s.isEmpty) s.add(SmartHomeProvider.demo);
    }
    await _box.put(
      'providers',
      jsonEncode(s.map((e) => e.name).toList()),
    );
  }

  List<SmartHomeDevice> get devices {
    final raw = _box.get('devices') as String?;
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map>()
          .map((e) => SmartHomeDevice.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<SmartHomeDevice> list) async {
    await _box.put(
      'devices',
      jsonEncode(list.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _seedDemoDevices() async {
    final demo = [
      SmartHomeDevice(
        id: _uuid.v4(),
        name: 'Living room lamp',
        type: SmartDeviceType.light,
        provider: SmartHomeProvider.demo,
        room: 'Living room',
        isOn: false,
      ),
      SmartHomeDevice(
        id: _uuid.v4(),
        name: 'Bedroom light',
        type: SmartDeviceType.light,
        provider: SmartHomeProvider.demo,
        room: 'Bedroom',
        isOn: true,
      ),
      SmartHomeDevice(
        id: _uuid.v4(),
        name: 'Nest thermostat',
        type: SmartDeviceType.thermostat,
        provider: SmartHomeProvider.demo,
        room: 'Hall',
        isOn: true,
        temperatureF: 72,
      ),
      SmartHomeDevice(
        id: _uuid.v4(),
        name: 'Front door lock',
        type: SmartDeviceType.lock,
        provider: SmartHomeProvider.demo,
        room: 'Entrance',
        locked: true,
      ),
      SmartHomeDevice(
        id: _uuid.v4(),
        name: 'Night light plug',
        type: SmartDeviceType.plug,
        provider: SmartHomeProvider.demo,
        room: 'Bedroom',
        isOn: false,
      ),
    ];
    await _save(demo);
  }

  Future<void> resetDemo() async {
    await _save([]);
    await _seedDemoDevices();
  }

  Future<String> setPower(String id, bool on) async {
    final list = devices;
    final i = list.indexWhere((d) => d.id == id);
    if (i < 0) return 'Device not found';
    list[i].isOn = on;
    if (list[i].type == SmartDeviceType.lock) {
      list[i].locked = !on ? true : false;
    }
    await _save(list);
    return on
        ? 'Turned on ${list[i].name}'
        : 'Turned off ${list[i].name}';
  }

  Future<String> setTemperatureF(String id, double f) async {
    final list = devices;
    final i = list.indexWhere((d) => d.id == id);
    if (i < 0) return 'Device not found';
    list[i].temperatureF = f.clamp(50, 90);
    list[i].isOn = true;
    await _save(list);
    return 'Set ${list[i].name} to ${list[i].temperatureF!.round()}°F';
  }

  Future<String> setLocked(String id, bool locked) async {
    final list = devices;
    final i = list.indexWhere((d) => d.id == id);
    if (i < 0) return 'Device not found';
    list[i].locked = locked;
    await _save(list);
    return locked ? 'Locked ${list[i].name}' : 'Unlocked ${list[i].name}';
  }

  /// Natural-language-ish command for Grok tools / voice.
  /// Examples: "turn on living room lamp", "set thermostat 74", "lock door"
  Future<String> handleVoiceCommand(String raw) async {
    final t = raw.toLowerCase().trim();
    final list = devices;
    if (list.isEmpty) return 'No smart home devices configured.';

    // Temperature: set thermostat to 72 / set temp 74
    final tempMatch = RegExp(
      r'(?:set|change).{0,20}(?:temp|thermostat).{0,12}(\d{2})',
    ).firstMatch(t);
    if (tempMatch != null) {
      final f = double.tryParse(tempMatch.group(1)!);
      final thermo = list.firstWhere(
        (d) => d.type == SmartDeviceType.thermostat,
        orElse: () => list.first,
      );
      if (f != null) return setTemperatureF(thermo.id, f);
    }

    final lock = t.contains('lock') && !t.contains('unlock');
    final unlock = t.contains('unlock');
    if (lock || unlock) {
      final door = list.firstWhere(
        (d) => d.type == SmartDeviceType.lock,
        orElse: () => list.first,
      );
      return setLocked(door.id, lock);
    }

    final on = t.contains('turn on') ||
        t.contains('switch on') ||
        RegExp(r'\bon\b').hasMatch(t) && t.contains('light');
    final off = t.contains('turn off') ||
        t.contains('switch off') ||
        t.contains('lights out');

    SmartHomeDevice? target;
    for (final d in list) {
      if (t.contains(d.name.toLowerCase()) ||
          t.contains(d.room.toLowerCase())) {
        target = d;
        break;
      }
    }
    target ??= list.cast<SmartHomeDevice?>().firstWhere(
          (d) =>
              d!.type == SmartDeviceType.light ||
              d.type == SmartDeviceType.plug,
          orElse: () => list.first,
        );

    if (on) return setPower(target!.id, true);
    if (off) return setPower(target!.id, false);

    // Status summary
    final parts = list.map((d) {
      if (d.type == SmartDeviceType.thermostat) {
        return '${d.name}: ${d.temperatureF?.round() ?? '--'}°F';
      }
      if (d.type == SmartDeviceType.lock) {
        return '${d.name}: ${d.locked == true ? 'locked' : 'unlocked'}';
      }
      return '${d.name}: ${d.isOn ? 'on' : 'off'}';
    });
    return 'Smart home: ${parts.join('; ')}';
  }

  /// Placeholder for real OAuth — returns false until cloud wiring is done.
  Future<bool> connectCloudProvider(SmartHomeProvider provider) async {
    if (provider == SmartHomeProvider.demo) {
      await setDemoMode(true);
      await setProviderEnabled(SmartHomeProvider.demo, true);
      return true;
    }
    // Future: Google Home Graph, Alexa Account Linking, SmartThings API, HA token.
    await setProviderEnabled(provider, true);
    return false; // not fully linked yet
  }

  String providerLabel(SmartHomeProvider p) {
    switch (p) {
      case SmartHomeProvider.demo:
        return 'Demo (local)';
      case SmartHomeProvider.googleHome:
        return 'Google Home';
      case SmartHomeProvider.alexa:
        return 'Amazon Alexa';
      case SmartHomeProvider.smartThings:
        return 'Samsung SmartThings';
      case SmartHomeProvider.homeAssistant:
        return 'Home Assistant';
    }
  }
}
