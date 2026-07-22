import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/smart_home_device.dart';
import '../services/settings_service.dart';
import '../services/smart_home_service.dart';

/// Smart home control UI (US: Google Home / Alexa / SmartThings / HA + demo).
class SmartHomeScreen extends StatefulWidget {
  const SmartHomeScreen({
    super.key,
    required this.smartHome,
    required this.settings,
  });

  final SmartHomeService smartHome;
  final SettingsService settings;

  @override
  State<SmartHomeScreen> createState() => _SmartHomeScreenState();
}

class _SmartHomeScreenState extends State<SmartHomeScreen> {
  AppStrings get s => AppStrings.ofLang(widget.settings.languageCode);

  Future<void> _refresh() async => setState(() {});

  @override
  Widget build(BuildContext context) {
    final devices = widget.smartHome.devices;
    final providers = widget.smartHome.enabledProviders;

    return Scaffold(
      appBar: AppBar(
        title: Text(s.smartHome),
        actions: [
          IconButton(
            tooltip: s.demoMode,
            onPressed: () async {
              await widget.smartHome.resetDemo();
              await _refresh();
            },
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            s.usMarketHint,
            style: TextStyle(
              fontSize: 14,
              color: Colors.black.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            s.providers,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: SmartHomeProvider.values.map((p) {
              final on = providers.contains(p);
              return FilterChip(
                selected: on,
                label: Text(widget.smartHome.providerLabel(p)),
                onSelected: (v) async {
                  if (v) {
                    final linked =
                        await widget.smartHome.connectCloudProvider(p);
                    if (!linked &&
                        p != SmartHomeProvider.demo &&
                        context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            '${widget.smartHome.providerLabel(p)}: '
                            'OAuth link comes in next release. Enabled as target.',
                          ),
                        ),
                      );
                    }
                  } else {
                    await widget.smartHome.setProviderEnabled(p, false);
                  }
                  if (mounted) await _refresh();
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 20),
          Text(
            '${s.lights} / ${s.thermostat} / ${s.locks}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (devices.isEmpty)
            Text(s.empty)
          else
            ...devices.map((d) => _DeviceTile(
                  device: d,
                  s: s,
                  onChanged: () async {
                    await _refresh();
                  },
                  smartHome: widget.smartHome,
                )),
          const SizedBox(height: 16),
          Text(
            'Voice: “turn on living room lamp”, “set thermostat 72”, “lock door”',
            style: TextStyle(
              fontSize: 13,
              color: Colors.black.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.s,
    required this.onChanged,
    required this.smartHome,
  });

  final SmartHomeDevice device;
  final AppStrings s;
  final VoidCallback onChanged;
  final SmartHomeService smartHome;

  IconData get _icon {
    switch (device.type) {
      case SmartDeviceType.light:
        return Icons.lightbulb_outline;
      case SmartDeviceType.thermostat:
        return Icons.thermostat;
      case SmartDeviceType.lock:
        return Icons.lock_outline;
      case SmartDeviceType.plug:
        return Icons.power;
      case SmartDeviceType.camera:
        return Icons.videocam_outlined;
      case SmartDeviceType.other:
        return Icons.devices_other;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          children: [
            ListTile(
              leading: Icon(_icon, size: 32),
              title: Text(
                device.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${device.room} · ${device.provider.name}',
              ),
              trailing: device.type == SmartDeviceType.thermostat
                  ? Text(
                      '${device.temperatureF?.round() ?? '--'}°F',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    )
                  : device.type == SmartDeviceType.lock
                      ? Icon(
                          device.locked == true
                              ? Icons.lock
                              : Icons.lock_open,
                        )
                      : Switch(
                          value: device.isOn,
                          onChanged: (v) async {
                            await smartHome.setPower(device.id, v);
                            onChanged();
                          },
                        ),
            ),
            if (device.type == SmartDeviceType.thermostat)
              Row(
                children: [
                  IconButton(
                    onPressed: () async {
                      final t = (device.temperatureF ?? 72) - 1;
                      await smartHome.setTemperatureF(device.id, t);
                      onChanged();
                    },
                    icon: const Icon(Icons.remove),
                  ),
                  Expanded(
                    child: Slider(
                      min: 60,
                      max: 85,
                      divisions: 25,
                      value: (device.temperatureF ?? 72).clamp(60, 85),
                      label: '${device.temperatureF?.round() ?? 72}°F',
                      onChanged: (v) async {
                        await smartHome.setTemperatureF(device.id, v);
                        onChanged();
                      },
                    ),
                  ),
                  IconButton(
                    onPressed: () async {
                      final t = (device.temperatureF ?? 72) + 1;
                      await smartHome.setTemperatureF(device.id, t);
                      onChanged();
                    },
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
            if (device.type == SmartDeviceType.lock)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () async {
                        await smartHome.setLocked(device.id, true);
                        onChanged();
                      },
                      child: Text(s.locks),
                    ),
                    FilledButton(
                      onPressed: () async {
                        await smartHome.setLocked(device.id, false);
                        onChanged();
                      },
                      child: Text(s.turnOn),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
