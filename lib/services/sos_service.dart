import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'safety_service.dart';

/// SOS: notify emergency contacts + optional location (demo-safe).
class SosService {
  SosService(this.safety);

  final SafetyService safety;

  Future<SosResult> trigger({required bool ru}) async {
    final contacts = safety.emergencyContacts;
    String? geoLine;

    try {
      final perm = await Geolocator.checkPermission();
      var p = perm;
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (p == LocationPermission.always ||
          p == LocationPermission.whileInUse) {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 8),
          ),
        );
        geoLine =
            'https://maps.google.com/?q=${pos.latitude},${pos.longitude}';
      }
    } catch (_) {
      geoLine = null;
    }

    final msgRu = geoLine != null
        ? 'SOS CareAgent: нужна помощь. Гео: $geoLine'
        : 'SOS CareAgent: нужна помощь. Геолокация недоступна.';
    final msgEn = geoLine != null
        ? 'CareAgent SOS: help needed. Location: $geoLine'
        : 'CareAgent SOS: help needed. Location unavailable.';

    await safety.addAlert(
      type: 'sos',
      messageRu: msgRu,
      messageEn: msgEn,
      severity: 'critical',
    );

    // Try open SMS / tel for first contact with phone (demo — user confirms)
    String? launched;
    for (final c in contacts) {
      final phone = (c['phone'] ?? '').replaceAll(RegExp(r'[^\d+]'), '');
      if (phone.isEmpty) continue;
      final body = ru ? msgRu : msgEn;
      final sms = Uri.parse(
        'sms:$phone?body=${Uri.encodeComponent(body)}',
      );
      try {
        if (await canLaunchUrl(sms)) {
          await launchUrl(sms);
          launched = c['name'];
          break;
        }
      } catch (_) {}
    }

    final names = contacts.map((c) => c['name'] ?? '').where((n) => n.isNotEmpty).join(', ');

    final spoken = ru
        ? 'SOS активирован. '
            '${names.isNotEmpty ? 'Контакты: $names. ' : 'Добавьте контакты голосом: «контакт дочь 8900…». '}'
            '${geoLine != null ? 'Геолокация приложена. ' : 'Геолокацию получить не удалось. '}'
            '${launched != null ? 'Открываю сообщение для $launched. ' : ''}'
            'При реальной опасности наберите 112. Я с вами. Дышите спокойно.'
        : 'SOS activated. '
            '${names.isNotEmpty ? 'Contacts: $names. ' : 'Add a contact: "contact daughter 555…". '}'
            '${geoLine != null ? 'Location attached. ' : 'Location unavailable. '}'
            '${launched != null ? 'Opening message to $launched. ' : ''}'
            'In real danger call emergency services. I am with you.';

    return SosResult(
      spoken: spoken,
      locationUrl: geoLine,
      contactNotified: launched,
    );
  }
}

class SosResult {
  SosResult({
    required this.spoken,
    this.locationUrl,
    this.contactNotified,
  });

  final String spoken;
  final String? locationUrl;
  final String? contactNotified;
}
