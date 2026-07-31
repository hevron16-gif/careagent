import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../services/device_pairing_service.dart';
import '../services/family_cloud_service.dart';
import '../services/settings_service.dart';

/// Multi-device pairing UI for household phones / tablets / caregivers.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({
    super.key,
    required this.pairing,
    required this.settings,
    this.familyCloud,
  });

  final DevicePairingService pairing;
  final SettingsService settings;
  final FamilyCloudService? familyCloud;

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  final _codeCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  String _role = 'senior';

  AppStrings get s => AppStrings.ofLang(widget.settings.languageCode);

  @override
  void initState() {
    super.initState();
    _nameCtrl.text = widget.pairing.localName;
    _role = widget.pairing.localRole;
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    await widget.pairing.setLocalName(_nameCtrl.text);
    await widget.pairing.setLocalRole(_role);
    final code = await widget.pairing.createHousehold();
    final cloud = widget.familyCloud;
    var cloudOk = false;
    if (cloud != null) {
      cloudOk = await cloud.createOrJoinCloud(create: true);
      cloud.startPolling();
    }
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          cloudOk
              ? '${s.householdCode}: $code · облако ✓'
              : '${s.householdCode}: $code',
        ),
      ),
    );
  }

  Future<void> _join() async {
    await widget.pairing.setLocalName(_nameCtrl.text);
    await widget.pairing.setLocalRole(_role);
    final ok = await widget.pairing.joinHousehold(_codeCtrl.text);
    final cloud = widget.familyCloud;
    var cloudOk = false;
    if (ok && cloud != null) {
      cloudOk = await cloud.createOrJoinCloud(create: false);
      cloud.startPolling();
    }
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          !ok
              ? s.cancel
              : cloudOk
                  ? '${s.connect}: ${widget.pairing.householdCode} · облако ✓'
                  : '${s.connect}: ${widget.pairing.householdCode}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final devices = widget.pairing.devices;
    final code = widget.pairing.householdCode;

    return Scaffold(
      appBar: AppBar(title: Text(s.devices)),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            s.usMarketHint,
            style: TextStyle(
              fontSize: 15,
              color: Colors.black.withValues(alpha: 0.65),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            decoration: InputDecoration(
              labelText: s.thisDevice,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            // ignore: deprecated_member_use
            value: _role,
            decoration: InputDecoration(
              labelText: s.roleSenior,
              border: const OutlineInputBorder(),
            ),
            items: [
              DropdownMenuItem(value: 'senior', child: Text(s.roleSenior)),
              DropdownMenuItem(
                value: 'caregiver',
                child: Text(s.roleCaregiver),
              ),
              DropdownMenuItem(value: 'tablet', child: Text(s.roleTablet)),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _role = v);
            },
          ),
          const SizedBox(height: 16),
          if (code.isNotEmpty) ...[
            Card(
              color: const Color(0xFFE8F5E9),
              child: ListTile(
                title: Text(s.householdCode),
                subtitle: Text(
                  code,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 4,
                  ),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.copy),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                  },
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.linkedDevices,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            ...devices.map(
              (d) => Card(
                child: ListTile(
                  leading: Icon(
                    d.platform == 'android'
                        ? Icons.phone_android
                        : d.platform == 'ios'
                            ? Icons.phone_iphone
                            : Icons.devices,
                  ),
                  title: Text(d.name),
                  subtitle: Text(
                    '${d.role} · ${d.platform}'
                    '${d.id == widget.pairing.localDeviceId ? ' · ★' : ''}',
                  ),
                  trailing: d.id == widget.pairing.localDeviceId
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.link_off),
                          onPressed: () async {
                            await widget.pairing.removeDevice(d.id);
                            setState(() {});
                          },
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () async {
                await widget.pairing.unlinkLocal();
                setState(() {});
              },
              child: Text(s.disconnect),
            ),
          ] else ...[
            FilledButton.icon(
              onPressed: _create,
              icon: const Icon(Icons.home_work_outlined),
              label: Text(s.generateCode),
            ),
            const SizedBox(height: 20),
            Text(
              s.enterCode,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _codeCtrl,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'ABC123',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: _join,
              child: Text(s.connect),
            ),
          ],
        ],
      ),
    );
  }
}
