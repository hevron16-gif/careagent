import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// System notifications + exact local schedule (works screen-off / background).
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  bool _ready = false;
  bool get isReady => _ready;

  static const _channelId = 'careagent_reminders';
  static const _channelName = 'CareAgent reminders';
  static const _channelDesc =
      'Medicine and care reminders — fire with screen off';

  Future<void> init() async {
    if (kIsWeb) {
      _ready = false;
      return;
    }
    try {
      tzdata.initializeTimeZones();
      await _setLocalTimezone();

      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      const initSettings = InitializationSettings(
        android: androidInit,
        iOS: iosInit,
      );

      await _plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: _onResponse,
      );

      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDesc,
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );

      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> _setLocalTimezone() async {
    try {
      final name = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(name));
      return;
    } catch (_) {}
    // Fallback: fixed offset zone from the device clock (Etc/GMT sign inverted).
    try {
      final hours = DateTime.now().timeZoneOffset.inHours;
      final etc = hours >= 0 ? 'Etc/GMT-$hours' : 'Etc/GMT+${-hours}';
      tz.setLocalLocation(tz.getLocation(etc));
    } catch (_) {
      try {
        tz.setLocalLocation(tz.getLocation('Europe/Moscow'));
      } catch (_) {}
    }
  }

  void _onResponse(NotificationResponse response) {
    // Payload handled when app resumes; ReminderEngine catch-up covers speech.
  }

  /// Request notification + (Android 13+) post + exact alarm where possible.
  Future<bool> requestPermissions() async {
    if (kIsWeb) return false;
    var ok = true;
    try {
      if (Platform.isAndroid) {
        final n = await Permission.notification.request();
        if (!n.isGranted) ok = false;
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        await android?.requestNotificationsPermission();
        // Exact alarms: may open settings on some OEMs; non-fatal if denied.
        try {
          await android?.requestExactAlarmsPermission();
        } catch (_) {}
      } else if (Platform.isIOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        final granted = await ios?.requestPermissions(
              alert: true,
              badge: true,
              sound: true,
            ) ??
            false;
        if (!granted) ok = false;
      }
    } catch (_) {
      ok = false;
    }
    return ok;
  }

  /// Stable notification id range per reminder (base + slot 0..maxSlots-1).
  static int baseIdFor(String reminderId) {
    // Positive 24-bit-ish space so base + slots stay under 2^31-1.
    var h = reminderId.hashCode & 0x7fffffff;
    if (h == 0) h = 1;
    return (h % 200000) * 50;
  }

  static int notifId(String reminderId, int slot) =>
      baseIdFor(reminderId) + slot.clamp(0, 49);

  tz.TZDateTime _toTz(DateTime localWall) {
    final loc = tz.local;
    // Build wall-clock in local zone (not instant conversion from UTC wrongly).
    return tz.TZDateTime(
      loc,
      localWall.year,
      localWall.month,
      localWall.day,
      localWall.hour,
      localWall.minute,
      localWall.second,
    );
  }

  Future<void> cancelReminder(String reminderId, {int maxSlots = 30}) async {
    if (!_ready) return;
    final base = baseIdFor(reminderId);
    for (var i = 0; i < maxSlots; i++) {
      try {
        await _plugin.cancel(base + i);
      } catch (_) {}
    }
  }

  /// Schedule one fire. [slot] distinguishes first fire vs re-nags.
  Future<bool> scheduleAt({
    required String reminderId,
    required int slot,
    required DateTime whenLocal,
    required String title,
    required String body,
    bool highPriority = true,
  }) async {
    if (!_ready) return false;
    final when = _toTz(whenLocal);
    final now = tz.TZDateTime.now(tz.local);
    // Must be in the future for zonedSchedule.
    var target = when;
    if (!target.isAfter(now)) {
      target = now.add(const Duration(seconds: 2));
    }

    final id = notifId(reminderId, slot);
    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.reminder,
      visibility: NotificationVisibility.public,
      fullScreenIntent: highPriority,
      playSound: true,
      enableVibration: true,
      ongoing: highPriority,
      autoCancel: true,
      styleInformation: BigTextStyleInformation(body),
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );

    try {
      await _plugin.zonedSchedule(
        id,
        title,
        body,
        target,
        details,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: reminderId,
      );
      return true;
    } catch (_) {
      // Fallback: inexact if OEM blocks exact alarms.
      try {
        await _plugin.zonedSchedule(
          id,
          title,
          body,
          target,
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: reminderId,
        );
        return true;
      } catch (_) {
        return false;
      }
    }
  }

  Future<void> showNow({
    required String reminderId,
    required String title,
    required String body,
    bool highPriority = true,
  }) async {
    if (!_ready) return;
    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDesc,
      importance: Importance.max,
      priority: Priority.max,
      category: AndroidNotificationCategory.reminder,
      fullScreenIntent: highPriority,
      playSound: true,
      enableVibration: true,
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    try {
      await _plugin.show(
        notifId(reminderId, 0),
        title,
        body,
        NotificationDetails(android: androidDetails, iOS: iosDetails),
        payload: reminderId,
      );
    } catch (_) {}
  }
}
