import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// DotBot's Android extras (packages/dotbot_native): notifications with buttons,
/// calendar, contacts, SMS, the notification listener, triggers, the home-screen
/// widget and the Quick Settings tile. On iPhone every call quietly does nothing.
class Native {
  static const _ch = MethodChannel('dotbot/native');
  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// The app was opened from the share sheet, the widget, a shortcut, a notification…
  static void Function(Map<String, dynamic> launch)? onLaunch;

  /// A trigger or a notification button queued jobs (see [takeQueue]).
  static VoidCallback? onTriggered;

  /// A button on one of DotBot's notifications: approve, skip, retry, stop.
  static void Function(String action, String? graphId)? onNotifAction;

  /// Listens for calls from Android. [runner] = this isolate runs jobs.
  static Future<void> listen({required bool runner}) async {
    if (!supported) return;
    _ch.setMethodCallHandler((call) async {
      final a = call.arguments;
      switch (call.method) {
        case 'launch':
          if (a is Map) onLaunch?.call(Map<String, dynamic>.from(a));
        case 'triggered':
          onTriggered?.call();
        case 'notifAction':
          if (a is Map) onNotifAction?.call('${a['action']}', a['graphId'] as String?);
      }
      return null;
    });
    await call('registerRunner', {'on': runner});
  }

  /// Calls Android; returns null (and logs) if anything goes wrong.
  static Future<T?> call<T>(String method, [Map<String, dynamic>? args]) async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('DotBot native $method: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> takeLaunch() async {
    final m = await call<Map>('takeLaunch');
    return m == null ? null : Map<String, dynamic>.from(m);
  }

  /// Jobs a trigger or a notification button asked for: [{graphId, event}].
  static Future<List<Map<String, dynamic>>> takeQueue() async {
    final s = await call<String>('takeQueue');
    if (s == null || s.isEmpty) return const [];
    try {
      return (jsonDecode(s) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> setTriggers(String json) => call('setTriggers', {'json': json});
  static Future<void> finishBackground() => call('finishBackground');

  static Future<void> notify({
    required int id,
    required String title,
    required String text,
    bool alert = false,
    String? graphId,
    List<(String, String)> actions = const [],
  }) =>
      call('notify', {
        'id': id,
        'title': title,
        'text': text,
        'alert': alert,
        'graphId': graphId,
        'actions': [for (final (a, l) in actions) {'id': a, 'label': l}],
      });

  static Future<void> cancel(int id) => call('cancelNotification', {'id': id});

  /// calendar, contacts, sms, location, backgroundLocation, notifications
  static Future<bool> has(String permission) async => await call<bool>('hasPermission', {'name': permission}) ?? false;
  static Future<bool> request(String permission) async =>
      await call<bool>('requestPermission', {'name': permission}) ?? false;

  static Future<bool> hasNotificationAccess() async => await call<bool>('hasNotificationAccess') ?? false;
  static Future<void> openNotificationAccess() => call('openNotificationAccess');
  static Future<void> openAppSettings() => call('openAppSettings');
  static Future<void> openAssistantSettings() => call('openAssistantSettings');

  static Future<void> updateWidget(String title, String text) => call('updateWidget', {'title': title, 'text': text});
  static Future<bool> pinWidget() async => await call<bool>('pinWidget') ?? false;
  static Future<bool> addTile() async => await call<bool>('addTile') ?? false;

  // ---------------- phone data (errors reach the skill that asked) ----------------

  static Future<List<Map<String, dynamic>>> _list(String method, Map<String, dynamic> args) async {
    if (!supported) throw Exception('Only available on Android for now.');
    final r = await _ch.invokeMethod<List>(method, args);
    return (r ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  static Future<List<Map<String, dynamic>>> calendar(int days) => _list('calendar', {'days': days});
  static Future<List<Map<String, dynamic>>> contacts(String name) => _list('contacts', {'name': name});
  static Future<List<Map<String, dynamic>>> sms(int count) => _list('sms', {'count': count});

  static Future<List<Map<String, dynamic>>> recentNotifications() async {
    if (!supported) throw Exception('Only available on Android for now.');
    final s = await _ch.invokeMethod<String>('recentNotifications') ?? '[]';
    return (jsonDecode(s) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }
}
