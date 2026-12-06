import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:add_2_calendar/add_2_calendar.dart' as cal;
import 'package:enough_mail/enough_mail.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../native.dart';
import 'gmail.dart';

typedef Log = void Function(String text, {bool error});

/// Code behind DotBot's built-in tool skills. Free public APIs or other apps
/// on the phone only: no backend, no paid APIs.
class Tools {
  static const _ua = {'User-Agent': 'DotBot/0.2 (personal assistant app)'};

  /// Tools whose result the AI should then shape to the task.
  static const dataTools = {'web_read'};

  static Future<String> run(String type, Map<String, dynamic> a, {required String input, Log? log}) async {
    String arg(String k, [String fallback = '']) {
      final v = a[k];
      if (v == null) return fallback;
      final s = v.toString().trim();
      return s.isEmpty ? fallback : s;
    }

    switch (type) {
      case 'web_search':
        return _webSearch(arg('query', input), log);
      case 'web_read':
        final url = arg('url', _firstUrl(input) ?? '');
        if (url.isEmpty) throw Exception('No web address (URL) found.');
        log?.call('Reading $url');
        final res = await _get(url);
        return _clip(htmlToText(res), 6000);
      case 'find_support_email':
        return _findSupportEmail(arg('company', input), log);
      case 'wikipedia':
        return _wikipedia(arg('topic', input), arg('lang', 'en'), log);
      case 'weather':
        return _weather(arg('place'), log);
      case 'currency':
        return _currency(double.tryParse(arg('amount', '1').replaceAll(',', '.')) ?? 1, arg('from', 'EUR'), arg('to', 'USD'));
      case 'rss':
        return _rss(arg('url', 'https://www.tagesschau.de/index~rss2.xml'), int.tryParse(arg('count', '8')) ?? 8, log);
      case 'location':
        return _location(log);
      case 'open_maps':
        final q = arg('query', input);
        final uri = Platform.isIOS
            ? Uri.https('maps.apple.com', '/', {'q': q})
            : Uri.https('www.google.com', '/maps/search/', {'api': '1', 'query': q});
        await _open(uri);
        return 'Opened Maps for "$q".';
      case 'directions':
        final d = arg('destination', input);
        final mode = arg('mode', 'driving');
        final uri = Platform.isIOS
            ? Uri.https('maps.apple.com', '/', {
                'daddr': d,
                'dirflg': switch (mode) { 'walking' => 'w', 'transit' => 'r', _ => 'd' }
              })
            : Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': d, 'travelmode': mode});
        await _open(uri);
        return 'Opened $mode directions to "$d".';
      case 'compose_email':
        final to = arg('to');
        final q = <String>[
          if (arg('subject').isNotEmpty) 'subject=${Uri.encodeComponent(arg('subject'))}',
          'body=${Uri.encodeComponent(arg('body', input))}',
        ].join('&');
        await _open(Uri.parse('mailto:${Uri.encodeComponent(to).replaceAll('%40', '@').replaceAll('%2C', ',')}?$q'));
        return 'Opened a draft email${to.isEmpty ? '' : ' to $to'}: "${arg('subject', '(no subject)')}".';
      case 'read_email':
        return _readEmail(int.tryParse(arg('count', '10')) ?? 10, arg('unread') == 'true', log);
      case 'send_sms':
        final to = arg('to');
        await _open(Uri.parse('sms:$to?body=${Uri.encodeComponent(arg('body', input))}'));
        return 'Opened Messages${to.isEmpty ? '' : ' to $to'} with the text ready.';
      case 'call':
        final n = arg('number').replaceAll(RegExp(r'[^0-9+*#]'), '');
        if (n.isEmpty) throw Exception('No phone number given.');
        await _open(Uri.parse('tel:$n'));
        return 'Opened the dialer for $n.';
      case 'add_calendar':
        final start = DateTime.tryParse(arg('start')) ?? _tomorrowAt(10);
        final mins = int.tryParse(arg('durationMinutes', '60')) ?? 60;
        final ok = await cal.Add2Calendar.addEvent2Cal(cal.Event(
          title: arg('title', 'Event'),
          description: arg('description', input),
          location: arg('location'),
          startDate: start,
          endDate: start.add(Duration(minutes: mins)),
        ));
        return ok
            ? 'Opened the calendar with "${arg('title', 'Event')}" on ${start.toLocal()}.'
            : 'The calendar did not open.';
      case 'share':
        await SharePlus.instance.share(ShareParams(text: arg('text', input)));
        return 'Opened the share sheet.';
      case 'open_url':
        final url = arg('url', _firstUrl(input) ?? '');
        if (url.isEmpty) throw Exception('No link given.');
        await _open(Uri.parse(url.startsWith('http') ? url : 'https://$url'));
        return 'Opened $url.';
      case 'copy_clipboard':
        final t = arg('text', input);
        await Clipboard.setData(ClipboardData(text: t));
        return 'Copied ${t.length} characters to the clipboard.';
      case 'read_clipboard':
        final d = await Clipboard.getData(Clipboard.kTextPlain);
        final t = d?.text ?? '';
        return t.isEmpty ? 'The clipboard is empty.' : t;
      case 'save_note':
        return _saveNote(arg('title', 'Note'), arg('text', input), log);
      case 'read_notes':
        return _readNotes(int.tryParse(arg('count', '5')) ?? 5);
      case 'datetime':
        final n = DateTime.now();
        const wd = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
        return 'Now: ${wd[n.weekday - 1]}, ${n.toIso8601String().substring(0, 16).replaceAll('T', ' ')} '
            '(${n.timeZoneName}), ISO week ${_isoWeek(n)}.';
      case 'read_calendar':
        return _readCalendar(int.tryParse(arg('days', '1')) ?? 1, log);
      case 'find_contact':
        return _findContact(arg('name', input));
      case 'read_sms':
        return _readSms(int.tryParse(arg('count', '20')) ?? 20, arg('from'), log);
      case 'read_notifications':
        return _readNotifications(int.tryParse(arg('hours', '12')) ?? 12, arg('app'), int.tryParse(arg('count', '60')) ?? 60);
      case 'notify_me':
        final text = arg('text', input);
        await Native.notify(
          id: 40000 + (DateTime.now().millisecondsSinceEpoch % 10000),
          title: arg('title', 'DotBot'),
          text: _clip(text, 1500),
        );
        return 'Sent you a notification: "${arg('title', 'DotBot')}".';
      case 'calculator':
        final e = arg('expression', input);
        final v = Calc.eval(e);
        final s = v == v.roundToDouble() && v.abs() < 1e15 ? v.toStringAsFixed(0) : v.toStringAsFixed(6).replaceAll(RegExp(r'0+$'), '');
        return '$e = $s';
    }
    throw Exception('Unknown tool "$type".');
  }

  // ---------------- helpers ----------------

  static Future<void> _open(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) throw Exception('No app could open $uri');
  }

  static Future<String> _get(String url) async {
    final res = await http.get(Uri.parse(url), headers: _ua).timeout(const Duration(seconds: 30));
    if (res.statusCode >= 400) throw Exception('$url answered ${res.statusCode}.');
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  static Future<dynamic> _json(Uri uri) async {
    final res = await http.get(uri, headers: _ua).timeout(const Duration(seconds: 30));
    if (res.statusCode >= 400) throw Exception('${uri.host} answered ${res.statusCode}.');
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  static String? _firstUrl(String s) => RegExp(r'https?://[^\s)>\]"]+').firstMatch(s)?.group(0);

  static String _clip(String s, int max) => s.length <= max ? s : '${s.substring(0, max)}…';

  static DateTime _tomorrowAt(int h) {
    final n = DateTime.now().add(const Duration(days: 1));
    return DateTime(n.year, n.month, n.day, h);
  }

  static int _isoWeek(DateTime d) {
    final thursday = d.add(Duration(days: 4 - d.weekday));
    final jan1 = DateTime(thursday.year, 1, 1);
    return 1 + thursday.difference(jan1).inDays ~/ 7;
  }

  static String htmlToText(String html) {
    var s = html.replaceAll(RegExp(r'<(script|style|noscript)[^>]*>[\s\S]*?</\1>', caseSensitive: false), ' ');
    s = s.replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>|</h\d>', caseSensitive: false), '\n');
    s = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
    s = _entities(s);
    s = s.replaceAll(RegExp(r'[ \t]+'), ' ').replaceAll(RegExp(r'\n\s*\n+'), '\n\n');
    return s.trim();
  }

  static String _entities(String s) => s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'");

  // ---------------- web ----------------

  static Future<String> _webSearch(String q, Log? log) async {
    if (q.isEmpty) throw Exception('Nothing to search for.');
    log?.call('Searching "$q"');
    final html = await _get('https://html.duckduckgo.com/html/?q=${Uri.encodeQueryComponent(q)}');
    final links = RegExp(r'class="result__a"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>').allMatches(html).toList();
    final snippets = RegExp(r'class="result__snippet"[^>]*>([\s\S]*?)</a>').allMatches(html).toList();
    if (links.isEmpty) return 'No results for "$q".';
    final out = StringBuffer('Search results for "$q":\n');
    for (var i = 0; i < links.length && i < 6; i++) {
      var href = links[i].group(1)!;
      final uddg = RegExp(r'uddg=([^&]+)').firstMatch(href)?.group(1);
      if (uddg != null) href = Uri.decodeComponent(uddg);
      final title = htmlToText(links[i].group(2)!);
      final snip = i < snippets.length ? htmlToText(snippets[i].group(1)!) : '';
      out.writeln('${i + 1}. $title — $href${snip.isEmpty ? '' : '\n   $snip'}');
    }
    return out.toString().trim();
  }

  /// Looks for a company's customer care email: searches the web, reads the
  /// most likely pages and ranks the addresses found.
  static Future<String> _findSupportEmail(String company, Log? log) async {
    company = company.trim();
    if (company.isEmpty) throw Exception('Which company, product or service?');
    final slug = company.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final emailRx = RegExp(r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}');
    final found = <String, ({int score, Set<String> from})>{};

    void collect(String text, String from, {int bonus = 0}) {
      for (final m in emailRx.allMatches(text)) {
        final e = m.group(0)!.toLowerCase().replaceAll(RegExp(r'\.$'), '');
        final local = e.split('@').first, domain = e.split('@').last;
        if (RegExp(r'\.(png|jpe?g|gif|svg|webp|css|js)$').hasMatch(e)) continue;
        if (RegExp(r'example\.|sentry|wixpress|domain\.com|email\.com|yourcompany|duckduckgo').hasMatch(domain)) continue;
        var score = 1 + bonus;
        if (RegExp(r'support|help|care|service|customer|kunden|kontakt|contact|hello|info|hilfe|servicio|assist').hasMatch(local)) score += 3;
        if (slug.length >= 3 && domain.replaceAll(RegExp(r'[^a-z0-9]'), '').contains(slug.substring(0, slug.length.clamp(3, 8)))) score += 4;
        if (RegExp(r'no-?reply|donotreply|privacy|datenschutz|abuse|press|presse|jobs|career|invest|legal|dpo').hasMatch(local)) score -= 4;
        final old = found[e];
        found[e] = (score: (old?.score ?? 0) + score, from: {...?old?.from, from});
      }
    }

    final urls = <String>[];
    for (final q in ['$company customer service email address', '$company support contact email']) {
      log?.call('Searching "$q"');
      final html = await _get('https://html.duckduckgo.com/html/?q=${Uri.encodeQueryComponent(q)}');
      collect(htmlToText(html), 'search results');
      for (final l in RegExp(r'class="result__a"[^>]*href="([^"]+)"').allMatches(html).take(5)) {
        var href = l.group(1)!;
        final uddg = RegExp(r'uddg=([^&]+)').firstMatch(href)?.group(1);
        if (uddg != null) href = Uri.decodeComponent(uddg);
        if (href.startsWith('http') && !urls.contains(href)) urls.add(href);
      }
    }
    // The company's own pages first, then the rest; read a few at once.
    urls.sort((a, b) => (Uri.tryParse(b)?.host.replaceAll('.', '').contains(slug) == true ? 1 : 0)
        .compareTo(Uri.tryParse(a)?.host.replaceAll('.', '').contains(slug) == true ? 1 : 0));
    final pages = urls.take(5).toList();
    log?.call('Reading ${pages.length} pages');
    await Future.wait(pages.map((u) async {
      try {
        final res = await http.get(Uri.parse(u), headers: _ua).timeout(const Duration(seconds: 12));
        if (res.statusCode >= 400) return;
        final html = utf8.decode(res.bodyBytes, allowMalformed: true);
        final own = slug.length >= 3 && Uri.parse(u).host.replaceAll('.', '').contains(slug);
        collect(html.replaceAll('mailto:', ' '), u, bonus: own ? 2 : 0);
      } catch (_) {}
    }));

    final ranked = found.entries.where((e) => e.value.score > 0).toList()
      ..sort((a, b) => b.value.score.compareTo(a.value.score));
    if (ranked.isEmpty) {
      return 'No customer care email found for $company. They may only offer a contact form or chat. '
          'Pages checked:\n${pages.join('\n')}';
    }
    final b = StringBuffer('Customer care email for $company: ${ranked.first.key}\n\nOther addresses found:\n');
    for (final e in ranked.skip(1).take(4)) {
      b.writeln('- ${e.key}');
    }
    b.writeln('\nFound on: ${ranked.first.value.from.take(2).join(', ')}');
    b.write('Check it before sending — companies change addresses and some only use contact forms.');
    return b.toString();
  }

  static Future<String> _wikipedia(String topic, String lang, Log? log) async {
    if (topic.isEmpty) throw Exception('No topic given.');
    log?.call('Wikipedia: $topic');
    final search = await _json(Uri.https('$lang.wikipedia.org', '/w/api.php',
        {'action': 'opensearch', 'search': topic, 'limit': '1', 'format': 'json'})) as List;
    final titles = search.length > 1 ? (search[1] as List) : const [];
    if (titles.isEmpty) return 'Wikipedia has no article for "$topic".';
    final title = titles.first.toString();
    final j = await _json(Uri.https('$lang.wikipedia.org', '/api/rest_v1/page/summary/${Uri.encodeComponent(title.replaceAll(' ', '_'))}'))
        as Map<String, dynamic>;
    final url = (j['content_urls']?['mobile']?['page'] ?? '').toString();
    return '${j['title']}: ${j['extract'] ?? ''}${url.isEmpty ? '' : '\n$url'}';
  }

  static const _wmo = {
    0: 'clear sky', 1: 'mainly clear', 2: 'partly cloudy', 3: 'overcast', 45: 'fog', 48: 'icy fog',
    51: 'light drizzle', 53: 'drizzle', 55: 'heavy drizzle', 61: 'light rain', 63: 'rain', 65: 'heavy rain',
    66: 'freezing rain', 67: 'heavy freezing rain', 71: 'light snow', 73: 'snow', 75: 'heavy snow', 77: 'snow grains',
    80: 'rain showers', 81: 'heavy showers', 82: 'violent showers', 85: 'snow showers', 86: 'heavy snow showers',
    95: 'thunderstorm', 96: 'thunderstorm with hail', 99: 'thunderstorm with heavy hail',
  };

  static Future<String> _weather(String place, Log? log) async {
    double lat, lon;
    String name;
    if (place.isEmpty || place.toLowerCase().contains('here') || place.toLowerCase().contains('my location')) {
      final p = await _position();
      lat = p.latitude;
      lon = p.longitude;
      name = 'your location';
    } else {
      final g = await _json(Uri.https('geocoding-api.open-meteo.com', '/v1/search', {'name': place, 'count': '1'}));
      final r = (g['results'] as List?) ?? const [];
      if (r.isEmpty) throw Exception('Could not find "$place".');
      lat = (r.first['latitude'] as num).toDouble();
      lon = (r.first['longitude'] as num).toDouble();
      name = '${r.first['name']}, ${r.first['country'] ?? ''}';
    }
    log?.call('Weather for $name');
    final w = await _json(Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '$lat',
      'longitude': '$lon',
      'current': 'temperature_2m,apparent_temperature,weather_code,wind_speed_10m',
      'daily': 'weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max',
      'timezone': 'auto',
      'forecast_days': '3',
    }));
    final c = w['current'];
    final d = w['daily'];
    final out = StringBuffer('Weather in $name: ${c['temperature_2m']}°C (feels ${c['apparent_temperature']}°C), '
        '${_wmo[c['weather_code']] ?? 'code ${c['weather_code']}'}, wind ${c['wind_speed_10m']} km/h.\n');
    for (var i = 0; i < (d['time'] as List).length; i++) {
      out.writeln('${d['time'][i]}: ${d['temperature_2m_min'][i]}–${d['temperature_2m_max'][i]}°C, '
          '${_wmo[d['weather_code'][i]] ?? ''}, rain chance ${d['precipitation_probability_max'][i]}%');
    }
    return out.toString().trim();
  }

  static Future<String> _currency(double amount, String from, String to) async {
    from = from.toUpperCase();
    to = to.toUpperCase();
    final j = await _json(Uri.https('open.er-api.com', '/v6/latest/$from'));
    final rate = (j['rates']?[to] as num?)?.toDouble();
    if (rate == null) throw Exception('No rate for $from → $to.');
    return '${amount.toStringAsFixed(2)} $from = ${(amount * rate).toStringAsFixed(2)} $to '
        '(1 $from = ${rate.toStringAsFixed(4)} $to, ${j['time_last_update_utc'] ?? 'today'}).';
  }

  static Future<String> _rss(String url, int count, Log? log) async {
    log?.call('Reading feed $url');
    final xml = await _get(url);
    final items = RegExp(r'<(item|entry)[\s>][\s\S]*?</\1>').allMatches(xml).take(count);
    String tag(String block, String t) {
      final m = RegExp('<$t[^>]*>([\\s\\S]*?)</$t>').firstMatch(block);
      var v = m?.group(1) ?? '';
      v = v.replaceAll(RegExp(r'<!\[CDATA\[|\]\]>'), '');
      return _entities(v.replaceAll(RegExp(r'<[^>]+>'), '')).trim();
    }

    final out = StringBuffer();
    for (final m in items) {
      final b = m.group(0)!;
      var link = tag(b, 'link');
      if (link.isEmpty) link = RegExp(r'<link[^>]*href="([^"]+)"').firstMatch(b)?.group(1) ?? '';
      final desc = tag(b, 'description');
      out.writeln('- ${tag(b, 'title')}${link.isEmpty ? '' : ' ($link)'}');
      if (desc.isNotEmpty) out.writeln('  ${_clip(desc, 200)}');
    }
    return out.isEmpty ? 'The feed had no items.' : out.toString().trim();
  }

  // ---------------- phone ----------------

  static Future<Position> _position() async {
    if (!await Geolocator.isLocationServiceEnabled()) throw Exception('Location is turned off on this phone.');
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
      throw Exception('DotBot is not allowed to use your location.');
    }
    return Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium));
  }

  static Future<String> _location(Log? log) async {
    final p = await _position();
    log?.call('Got location');
    var address = '';
    try {
      final j = await _json(Uri.https('nominatim.openstreetmap.org', '/reverse',
          {'format': 'json', 'lat': '${p.latitude}', 'lon': '${p.longitude}', 'zoom': '16'}));
      address = (j['display_name'] ?? '').toString();
    } catch (_) {}
    return 'You are at ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}'
        '${address.isEmpty ? '' : ' — $address'}.';
  }

  static Future<String> _readEmail(int count, bool unreadOnly, Log? log) async {
    if (gmail.connected) return gmail.read(count, unreadOnly: unreadOnly, log: log);
    final acc = await EmailAccount.load();
    if (acc == null) throw Exception('No email account set up. Sign in with Google or add IMAP in AI settings › Email.');
    final client = ImapClient(isLogEnabled: false);
    try {
      log?.call('Connecting to ${acc.host}');
      await client.connectToServer(acc.host, acc.port, isSecure: true);
      try {
        await client.login(acc.user, acc.password);
      } catch (e) {
        throw Exception(EmailAccount.explain(e, acc.host));
      }
      await client.selectInbox();
      final res = await client.fetchRecentMessages(messageCount: unreadOnly ? 30 : count, criteria: 'BODY.PEEK[]');
      final msgs = res.messages.reversed.where((m) => !unreadOnly || !m.isSeen).take(count).toList();
      if (msgs.isEmpty) return unreadOnly ? 'No unread emails.' : 'The inbox is empty.';
      final out = StringBuffer();
      for (final m in msgs) {
        final from = m.decodeSender().map((a) => a.toString()).join(', ');
        final body = (m.decodeTextPlainPart() ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
        out.writeln('From: $from\nDate: ${m.decodeDate()?.toLocal() ?? ''}\nSubject: ${m.decodeSubject() ?? ''}\n'
            '${_clip(body, 500)}\n---');
      }
      return out.toString().trim();
    } finally {
      try {
        await client.logout();
      } catch (_) {}
    }
  }

  // ---------------- phone data (Android) ----------------

  /// Asks for a permission while the app is open; in the background it just checks.
  static Future<bool> _allowed(String permission) async =>
      await Native.has(permission) || await Native.request(permission);

  static String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  static const _wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static String _day(DateTime d) => '${_wd[d.weekday - 1]} ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static Future<String> _readCalendar(int days, Log? log) async {
    if (!Native.supported) return 'Reading the calendar works on Android only for now.';
    if (!await _allowed('calendar')) {
      return 'Calendar access is off, so no events could be read. Allow it in DotBot › Today › Make DotBot daily.';
    }
    final evs = await Native.calendar(days.clamp(1, 31));
    log?.call('${evs.length} events');
    if (evs.isEmpty) return days <= 1 ? 'No events today.' : 'No events in the next $days days.';
    final out = StringBuffer();
    for (final e in evs) {
      final b = DateTime.fromMillisecondsSinceEpoch((e['begin'] as num).toInt());
      final en = DateTime.fromMillisecondsSinceEpoch((e['end'] as num).toInt());
      final when = e['allDay'] == true ? 'all day' : '${_hm(b)}–${_hm(en)}';
      final loc = '${e['location'] ?? ''}'.trim();
      out.writeln('${_day(b)} $when: ${e['title']}${loc.isEmpty ? '' : ' @ $loc'}');
    }
    return out.toString().trim();
  }

  static Future<String> _findContact(String name) async {
    if (!Native.supported) return 'Contacts work on Android only for now.';
    if (name.trim().isEmpty) throw Exception('Whose contact details?');
    if (!await _allowed('contacts')) return 'Contacts access is off. Allow it in DotBot › Today › Make DotBot daily.';
    final people = await Native.contacts(name);
    if (people.isEmpty) return 'No contact matches "$name".';
    return people
        .map((p) => '${p['name']}: ${[...(p['phones'] as List? ?? const []), ...(p['emails'] as List? ?? const [])].toSet().join(', ')}')
        .join('\n');
  }

  static Future<String> _readSms(int count, String from, Log? log) async {
    if (!Native.supported) return 'Reading SMS works on Android only.';
    if (!await _allowed('sms')) return 'SMS access is off. Allow it in DotBot › Today › Make DotBot daily.';
    var msgs = await Native.sms(from.isEmpty ? count : 100);
    if (from.isNotEmpty) msgs = msgs.where((m) => '${m['from']}'.toLowerCase().contains(from.toLowerCase())).take(count).toList();
    log?.call('${msgs.length} messages');
    if (msgs.isEmpty) return 'No SMS found.';
    return msgs.map((m) {
      final d = DateTime.fromMillisecondsSinceEpoch((m['date'] as num).toInt());
      return '${_day(d)} ${_hm(d)} — ${m['from']}: ${_clip('${m['body']}'.replaceAll(RegExp(r'\s+'), ' '), 300)}';
    }).join('\n');
  }

  static Future<String> _readNotifications(int hours, String app, int count) async {
    if (!Native.supported) return 'Reading notifications works on Android only.';
    if (!await Native.hasNotificationAccess()) {
      return 'Notification access is off, so DotBot can\'t see notifications. Turn it on in DotBot › Today › Make DotBot daily.';
    }
    final since = DateTime.now().subtract(Duration(hours: hours.clamp(1, 168)));
    final list = (await Native.recentNotifications()).where((n) {
      final at = DateTime.fromMillisecondsSinceEpoch((n['at'] as num? ?? 0).toInt());
      final okApp = app.isEmpty || '${n['app']} ${n['package']}'.toLowerCase().contains(app.toLowerCase());
      return at.isAfter(since) && okApp;
    }).take(count.clamp(1, 150)).toList();
    if (list.isEmpty) return 'No notifications in the last $hours hours.';
    return list.map((n) {
      final at = DateTime.fromMillisecondsSinceEpoch((n['at'] as num).toInt());
      return '${_hm(at)} ${n['app']} — ${n['title']}: ${_clip('${n['text']}'.replaceAll(RegExp(r'\s+'), ' '), 240)}';
    }).join('\n');
  }

  // ---------------- notes ----------------

  static Future<Directory> notesDir() async {
    final dir = await getApplicationDocumentsDirectory();
    final d = Directory('${dir.path}/notes');
    await d.create(recursive: true);
    return d;
  }

  static Future<String> _saveNote(String title, String text, Log? log) async {
    final d = await notesDir();
    final slug = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final f = File('${d.path}/${DateTime.now().millisecondsSinceEpoch}-${slug.length > 40 ? slug.substring(0, 40) : slug}.md');
    await f.writeAsString('# $title\n\n$text');
    log?.call('Saved ${f.path.split('/').last}');
    return 'Saved note "$title".\n\n$text';
  }

  static Future<String> _readNotes(int count) async {
    final d = await notesDir();
    final files = d.listSync().whereType<File>().where((f) => f.path.endsWith('.md')).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    if (files.isEmpty) return 'No notes saved yet.';
    final out = StringBuffer();
    for (final f in files.take(count)) {
      out.writeln(_clip(await f.readAsString(), 800));
      out.writeln('---');
    }
    return out.toString().trim();
  }
}

/// IMAP login for the "Read email" skill. Kept in the phone's secure storage.
class EmailAccount {
  final String host;
  final int port;
  final String user;
  final String password;
  EmailAccount(String host, this.port, String user, String password)
      : host = host.trim(),
        user = user.trim(),
        // Google shows app passwords as "abcd efgh ijkl mnop": the spaces are not part of it.
        password = password.replaceAll(RegExp(r'\s'), '');

  /// Turns raw IMAP errors into something a person can act on.
  static String explain(Object e, String host) {
    final t = e.toString();
    final low = t.toLowerCase();
    if (low.contains('authenticationfailed') || low.contains('invalid credentials') || low.contains('login failed') || low.contains('[auth')) {
      return host.contains('gmail')
          ? 'Gmail rejected the login. Use a 16-letter app password (not your normal password) from myaccount.google.com/apppasswords — it needs 2-step verification on. Or use "Sign in with Google" instead.'
          : 'The server rejected the email or password.';
    }
    if (low.contains('socket') || low.contains('host') || low.contains('handshake') || low.contains('timed out')) {
      return 'Could not reach $host. Check the server name, port (usually 993) and your internet.';
    }
    return t.replaceFirst('Exception: ', '');
  }

  static const _s = FlutterSecureStorage();

  static Future<EmailAccount?> load() async {
    try {
      final raw = await _s.read(key: 'imap');
      if (raw == null) return null;
      final j = jsonDecode(raw);
      return EmailAccount(j['host'], (j['port'] as num).toInt(), j['user'], j['password']);
    } catch (_) {
      return null;
    }
  }

  Future<void> save() =>
      _s.write(key: 'imap', value: jsonEncode({'host': host, 'port': port, 'user': user, 'password': password}));

  static Future<void> clear() => _s.delete(key: 'imap');

  /// Checks the login works.
  Future<void> test() async {
    final c = ImapClient(isLogEnabled: false);
    try {
      await c.connectToServer(host, port, isSecure: true);
      await c.login(user, password);
    } catch (e) {
      throw Exception(explain(e, host));
    }
    try {
      await c.logout();
    } catch (_) {}
  }

  static String guessHost(String email) {
    final d = email.split('@').last.toLowerCase();
    return switch (d) {
      'gmail.com' || 'googlemail.com' => 'imap.gmail.com',
      'outlook.com' || 'hotmail.com' || 'live.com' => 'outlook.office365.com',
      'yahoo.com' => 'imap.mail.yahoo.com',
      'icloud.com' || 'me.com' => 'imap.mail.me.com',
      'gmx.de' || 'gmx.net' => 'imap.gmx.net',
      'web.de' => 'imap.web.de',
      't-online.de' => 'secureimap.t-online.de',
      _ => 'imap.$d',
    };
  }
}

/// Small exact calculator: + - * / % ^ and parentheses.
class Calc {
  static double eval(String expr) {
    final s = expr.replaceAll(RegExp(r'[^0-9.+\-*/%^() ]'), '').replaceAll(' ', '');
    var i = 0;
    late double Function() parseExpr;

    double parseNumber() {
      final start = i;
      while (i < s.length && RegExp(r'[0-9.]').hasMatch(s[i])) {
        i++;
      }
      if (start == i) throw FormatException('Can\'t read "$expr".');
      return double.parse(s.substring(start, i));
    }

    double parseFactor() {
      if (i < s.length && s[i] == '-') {
        i++;
        return -parseFactor();
      }
      if (i < s.length && s[i] == '+') {
        i++;
        return parseFactor();
      }
      double v;
      if (i < s.length && s[i] == '(') {
        i++;
        v = parseExpr();
        if (i < s.length && s[i] == ')') i++;
      } else {
        v = parseNumber();
      }
      if (i < s.length && s[i] == '^') {
        i++;
        v = math.pow(v, parseFactor()).toDouble();
      }
      return v;
    }

    double parseTerm() {
      var v = parseFactor();
      while (i < s.length && (s[i] == '*' || s[i] == '/' || s[i] == '%')) {
        final op = s[i++];
        final r = parseFactor();
        v = op == '*' ? v * r : (op == '/' ? v / r : v % r);
      }
      return v;
    }

    parseExpr = () {
      var v = parseTerm();
      while (i < s.length && (s[i] == '+' || s[i] == '-')) {
        final op = s[i++];
        final r = parseTerm();
        v = op == '+' ? v + r : v - r;
      }
      return v;
    };

    final v = parseExpr();
    if (i != s.length) throw FormatException('Can\'t read "$expr".');
    return v;
  }
}
