/// Smart-home device exposed to CareAgent (US: Google Home / Alexa / ST / HA).
enum SmartHomeProvider {
  demo,
  googleHome,
  alexa,
  smartThings,
  homeAssistant,
}

enum SmartDeviceType { light, thermostat, lock, plug, camera, other }

class SmartHomeDevice {
  SmartHomeDevice({
    required this.id,
    required this.name,
    required this.type,
    required this.provider,
    this.room = 'Home',
    this.isOn = false,
    this.temperatureF,
    this.locked,
  });

  final String id;
  final String name;
  final SmartDeviceType type;
  final SmartHomeProvider provider;
  final String room;
  bool isOn;
  double? temperatureF;
  bool? locked;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'provider': provider.name,
        'room': room,
        'isOn': isOn,
        'temperatureF': temperatureF,
        'locked': locked,
      };

  factory SmartHomeDevice.fromJson(Map<String, dynamic> j) {
    SmartDeviceType t = SmartDeviceType.other;
    for (final v in SmartDeviceType.values) {
      if (v.name == j['type']) t = v;
    }
    SmartHomeProvider p = SmartHomeProvider.demo;
    for (final v in SmartHomeProvider.values) {
      if (v.name == j['provider']) p = v;
    }
    return SmartHomeDevice(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? 'Device',
      type: t,
      provider: p,
      room: j['room']?.toString() ?? 'Home',
      isOn: j['isOn'] == true,
      temperatureF: (j['temperatureF'] as num?)?.toDouble(),
      locked: j['locked'] as bool?,
    );
  }
}
