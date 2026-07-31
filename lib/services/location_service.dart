import 'package:geolocator/geolocator.dart';
import 'package:hive_flutter/hive_flutter.dart';

/// Device geolocation + simple "home base" analysis for care context.
class LocationService {
  static const _boxName = 'location_v1';
  late Box _box;

  Position? lastPosition;
  String? lastError;
  DateTime? lastFixAt;

  Future<void> init() async {
    _box = await Hive.openBox(_boxName);
  }

  double? get homeLat => (_box.get('homeLat') as num?)?.toDouble();
  double? get homeLng => (_box.get('homeLng') as num?)?.toDouble();
  String get homeLabel =>
      (_box.get('homeLabel') as String?)?.trim().isNotEmpty == true
          ? _box.get('homeLabel') as String
          : 'дом';

  /// Radius in meters considered "at home".
  double get homeRadiusM =>
      (_box.get('homeRadiusM') as num?)?.toDouble() ?? 120;

  Future<void> setHome({
    required double lat,
    required double lng,
    String? label,
    double? radiusM,
  }) async {
    await _box.put('homeLat', lat);
    await _box.put('homeLng', lng);
    if (label != null && label.trim().isNotEmpty) {
      await _box.put('homeLabel', label.trim());
    }
    if (radiusM != null) {
      await _box.put('homeRadiusM', radiusM);
    }
  }

  Future<void> setHomeLabel(String label) async {
    await _box.put('homeLabel', label.trim());
  }

  Future<bool> ensurePermission() async {
    try {
      final service = await Geolocator.isLocationServiceEnabled();
      if (!service) {
        lastError = 'location_off';
        return false;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        lastError = 'permission_denied';
        return false;
      }
      lastError = null;
      return true;
    } catch (e) {
      lastError = e.toString();
      return false;
    }
  }

  Future<Position?> refresh({bool highAccuracy = false}) async {
    final ok = await ensurePermission();
    if (!ok) return null;
    try {
      lastPosition = await Geolocator.getCurrentPosition(
        locationSettings: LocationSettings(
          accuracy:
              highAccuracy ? LocationAccuracy.high : LocationAccuracy.medium,
          timeLimit: const Duration(seconds: 12),
        ),
      );
      lastFixAt = DateTime.now();
      await _box.put('lastLat', lastPosition!.latitude);
      await _box.put('lastLng', lastPosition!.longitude);
      await _box.put('lastFixAt', lastFixAt!.toIso8601String());
      lastError = null;
      return lastPosition;
    } catch (e) {
      lastError = e.toString();
      // Fallback to last stored
      final lat = (_box.get('lastLat') as num?)?.toDouble();
      final lng = (_box.get('lastLng') as num?)?.toDouble();
      if (lat != null && lng != null) {
        lastPosition = Position(
          latitude: lat,
          longitude: lng,
          timestamp: DateTime.now(),
          accuracy: 0,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
      }
      return lastPosition;
    }
  }

  double? distanceFromHomeM() {
    final p = lastPosition;
    final lat = homeLat;
    final lng = homeLng;
    if (p == null || lat == null || lng == null) return null;
    return Geolocator.distanceBetween(p.latitude, p.longitude, lat, lng);
  }

  bool? get isAtHome {
    final d = distanceFromHomeM();
    if (d == null) return null;
    return d <= homeRadiusM;
  }

  String mapsUrl() {
    final p = lastPosition;
    if (p == null) return '';
    return 'https://maps.google.com/?q=${p.latitude},${p.longitude}';
  }

  /// Human brief for agent / caregiver (local time context separate).
  String brief({required bool ru}) {
    final p = lastPosition;
    if (p == null) {
      return ru
          ? 'Геолокация: нет фиксации. Скажите «запомни дом здесь» после разрешения GPS.'
          : 'Location: no fix. Say "set home here" after GPS permission.';
    }
    final buf = StringBuffer();
    final at = lastFixAt;
    final t = at == null
        ? ''
        : ' ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    if (ru) {
      buf.write(
        'Координаты: ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)} ($t). ',
      );
      final d = distanceFromHomeM();
      if (d == null) {
        buf.write('Дом не задан. Скажите «запомни дом здесь».');
      } else if (d <= homeRadiusM) {
        buf.write('Сейчас у «$homeLabel» (≈${d.round()} м).');
      } else {
        buf.write(
          'Вне «$homeLabel»: ≈${d.round()} м от дома. ',
        );
        if (d > 800) {
          buf.write('Далеко от дома — при необходимости проверьте семью.');
        }
      }
    } else {
      buf.write(
        'Coords: ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)} ($t). ',
      );
      final d = distanceFromHomeM();
      if (d == null) {
        buf.write('Home not set. Say "set home here".');
      } else if (d <= homeRadiusM) {
        buf.write('At "$homeLabel" (~${d.round()} m).');
      } else {
        buf.write('Away from "$homeLabel": ~${d.round()} m. ');
        if (d > 800) buf.write('Far from home — family may want a check-in.');
      }
    }
    return buf.toString().trim();
  }

  /// Short analysis flags for family alerts.
  ({String level, String messageRu, String messageEn})? analyzeForAlert() {
    final d = distanceFromHomeM();
    if (d == null) return null;
    if (d > 3000) {
      return (
        level: 'warn',
        messageRu: 'Гео: далеко от дома (~${(d / 1000).toStringAsFixed(1)} км)',
        messageEn: 'Geo: far from home (~${(d / 1000).toStringAsFixed(1)} km)',
      );
    }
    if (d > homeRadiusM * 3 && d > 400) {
      return (
        level: 'info',
        messageRu: 'Гео: вне дома (~${d.round()} м от «$homeLabel»)',
        messageEn: 'Geo: away from home (~${d.round()} m from "$homeLabel")',
      );
    }
    return null;
  }
}
