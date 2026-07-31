import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import 'safety_service.dart';

/// SOS: notify emergency contacts + optional location + family cloud.
class SosService {
  SosService(this.safety, {this.onCloudSos});

  final SafetyService safety;

  /// Optional cloud publish (household caregivers pull alerts).
  /// Return `true` if the server accepted the SOS.
  final Future<bool> Function({
    required String messageRu,
    required String messageEn,
    String? locationUrl,
  })? onCloudSos;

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
        ? 'SOS «Рядом»: нужна помощь. Гео: $geoLine'
        : 'SOS «Рядом»: нужна помощь. Геолокация недоступна.';
    final msgEn = geoLine != null
        ? 'Near SOS: help needed. Location: $geoLine'
        : 'Near SOS: help needed. Location unavailable.';

    await safety.addAlert(
      type: 'sos',
      messageRu: msgRu,
      messageEn: msgEn,
      severity: 'critical',
    );

    // Open SMS to first contact; offer dial as second step.
    String? launched;
    for (final c in contacts) {
      final phone = (c['phone'] ?? '').replaceAll(RegExp(r'[^\d+]'), '');
      if (phone.isEmpty) continue;
      final body = ru ? msgRu : msgEn;
      final sms = Uri.parse(
        'sms:$phone?body=${Uri.encodeComponent(body)}',
      );
      final tel = Uri.parse('tel:$phone');
      try {
        if (await canLaunchUrl(sms)) {
          await launchUrl(sms, mode: LaunchMode.externalApplication);
          launched = c['name'];
          break;
        }
        if (await canLaunchUrl(tel)) {
          await launchUrl(tel, mode: LaunchMode.externalApplication);
          launched = c['name'];
          break;
        }
      } catch (_) {}
    }

    final names = contacts.map((c) => c['name'] ?? '').where((n) => n.isNotEmpty).join(', ');

    var cloudOk = false;
    if (onCloudSos != null) {
      try {
        cloudOk = await onCloudSos!(
          messageRu: msgRu,
          messageEn: msgEn,
          locationUrl: geoLine,
        );
      } catch (_) {
        cloudOk = false;
      }
    }

    final spoken = ru
        ? 'SOS активирован. '
            '${names.isNotEmpty ? 'Контакты: $names. ' : 'Добавьте контакты голосом: «контакт дочь 8900…». '}'
            '${geoLine != null ? 'Геолокация приложена. ' : 'Геолокацию получить не удалось. '}'
            '${launched != null ? 'Открыл SMS для $launched — нажмите «Отправить». ' : (contacts.isEmpty ? 'Нет телефона SOS-контакта. ' : 'SMS-приложение не открылось. ')}'
            '${cloudOk ? 'Сигнал ушёл в облако семьи. ' : 'Облако семьи не получило сигнал (проверьте код семьи и интернет). '}'
            'При реальной опасности наберите 112. Я с вами.'
        : 'SOS activated. '
            '${names.isNotEmpty ? 'Contacts: $names. ' : 'Add a contact: "contact daughter 555…". '}'
            '${geoLine != null ? 'Location attached. ' : 'Location unavailable. '}'
            '${launched != null ? 'Opened SMS for $launched — tap Send. ' : (contacts.isEmpty ? 'No SOS phone on file. ' : 'Could not open SMS app. ')}'
            '${cloudOk ? 'Family cloud notified. ' : 'Family cloud not notified (check family code and internet). '}'
            'In real danger call emergency services.';

    return SosResult(
      spoken: spoken,
      locationUrl: geoLine,
      contactNotified: launched,
      cloudOk: cloudOk,
      hadContacts: contacts.isNotEmpty,
    );
  }
}

class SosResult {
  SosResult({
    required this.spoken,
    this.locationUrl,
    this.contactNotified,
    this.cloudOk = false,
    this.hadContacts = false,
  });

  final String spoken;
  final String? locationUrl;
  final String? contactNotified;
  final bool cloudOk;
  final bool hadContacts;
}
