import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app.dart';
import '../native.dart';

/// What starts a job besides the clock. One per job.
class JobTrigger {
  String graphId;

  /// notification | charging | wifi | arrive | leave
  String kind;
  String app; // notification: app name or package (empty = any app)
  String keyword; // notification: words that must appear (empty = any)
  String place; // arrive/leave: a name to show
  double? lat;
  double? lon;
  double radius; // metres
  int? fromHour; // only between these hours (local time), e.g. 20–24
  int? toHour;
  bool enabled;

  JobTrigger({
    required this.graphId,
    required this.kind,
    this.app = '',
    this.keyword = '',
    this.place = '',
    this.lat,
    this.lon,
    this.radius = 200,
    this.fromHour,
    this.toHour,
    this.enabled = true,
  });

  static const kinds = {
    'notification': 'A notification arrives',
    'charging': 'I plug in to charge',
    'wifi': 'I connect to Wi-Fi',
    'arrive': 'I arrive at a place',
    'leave': 'I leave a place',
  };

  /// Notification access keeps DotBot listening in the background for these.
  bool get needsListener => kind == 'notification' || kind == 'charging' || kind == 'wifi';
  bool get needsLocation => kind == 'arrive' || kind == 'leave';

  String get label {
    final base = switch (kind) {
      'notification' => app.isEmpty && keyword.isEmpty
          ? 'Any notification'
          : 'Notification${app.isEmpty ? '' : ' from $app'}${keyword.isEmpty ? '' : ' with "$keyword"'}',
      'charging' => 'When I plug in to charge',
      'wifi' => 'When I connect to Wi-Fi',
      'arrive' => 'When I arrive at ${place.isEmpty ? 'the place' : place}',
      'leave' => 'When I leave ${place.isEmpty ? 'the place' : place}',
      _ => kind,
    };
    if (fromHour == null || toHour == null) return base;
    return '$base · ${fromHour.toString().padLeft(2, '0')}:00–${(toHour! % 24).toString().padLeft(2, '0')}:00';
  }

  /// Inside the hours window (or no window set).
  bool allowedAt(DateTime t) {
    final f = fromHour, to = toHour;
    if (f == null || to == null || f == to) return true;
    final h = t.hour;
    return f < to ? (h >= f && h < to) : (h >= f || h < to);
  }

  Map<String, dynamic> toJson() => {
        'graphId': graphId,
        'kind': kind,
        'app': app,
        'keyword': keyword,
        'place': place,
        if (lat != null) 'lat': lat,
        if (lon != null) 'lon': lon,
        'radius': radius,
        if (fromHour != null) 'fromHour': fromHour,
        if (toHour != null) 'toHour': toHour,
        'enabled': enabled,
      };

  factory JobTrigger.fromJson(Map<String, dynamic> j) => JobTrigger(
        graphId: j['graphId'] ?? '',
        kind: j['kind'] ?? 'notification',
        app: j['app'] ?? '',
        keyword: j['keyword'] ?? '',
        place: j['place'] ?? '',
        lat: (j['lat'] as num?)?.toDouble(),
        lon: (j['lon'] as num?)?.toDouble(),
        radius: (j['radius'] as num?)?.toDouble() ?? 200,
        fromHour: (j['fromHour'] as num?)?.toInt(),
        toHour: (j['toHour'] as num?)?.toInt(),
        enabled: j['enabled'] != false,
      );
}

/// All triggers, kept on the phone and handed to Android, which watches for them.
class TriggerStore extends ChangeNotifier {
  final List<JobTrigger> all = [];
  static const _key = 'dotbot_triggers';

  JobTrigger? of(String graphId) => all.where((t) => t.graphId == graphId).firstOrNull;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.reload();
      final s = p.getString(_key);
      all
        ..clear()
        ..addAll(s == null ? const [] : (jsonDecode(s) as List).map((e) => JobTrigger.fromJson(Map<String, dynamic>.from(e))));
    } catch (e) {
      debugPrint('DotBot triggers: $e');
    }
    notifyListeners();
  }

  Future<void> set(JobTrigger t) async {
    all.removeWhere((x) => x.graphId == t.graphId);
    all.add(t);
    await _save();
  }

  Future<void> remove(String graphId) async {
    all.removeWhere((x) => x.graphId == graphId);
    await _save();
  }

  Future<void> _save() async {
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode(all.map((t) => t.toJson()).toList()));
    } catch (_) {}
    await sync();
  }

  /// Hands the live triggers (enabled, job still exists) to Android.
  Future<void> sync() async {
    final live = all.where((t) => t.enabled && store.graphOf(t.graphId) != null).map((t) => t.toJson()).toList();
    await Native.setTriggers(jsonEncode(live));
  }
}

final triggers = TriggerStore();
