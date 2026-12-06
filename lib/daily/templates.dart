import 'package:flutter/material.dart';

import '../app.dart';
import '../models.dart';
import 'triggers.dart';

/// A field a ready-made job asks for before it's added.
class TemplateField {
  final String key;
  final String label;
  final String hint;
  final String initial;
  const TemplateField(this.key, this.label, {this.hint = '', this.initial = ''});
}

/// A one-tap job for the "Ready-made jobs" gallery.
class JobTemplate {
  final String id;
  final String title;
  final String blurb;
  final String when;
  final IconData icon;
  final List<TemplateField> fields;

  /// Notification access, calendar, SMS… the job needs to be useful.
  final List<String> needs;
  final (TaskGraph, JobTrigger?) Function(Map<String, String> v) build;

  const JobTemplate({
    required this.id,
    required this.title,
    required this.blurb,
    required this.when,
    required this.icon,
    required this.build,
    this.fields = const [],
    this.needs = const [],
  });
}

/// The answer a job gives when there's nothing worth telling you: no notification then.
const noNews = 'NO_NEWS';
const _quiet = 'If there is nothing worth telling me, reply with exactly $noNews and nothing else.';

DateTime nextAt(int h, int m, {int? weekday}) {
  final now = DateTime.now();
  var d = DateTime(now.year, now.month, now.day, h, m);
  while (!d.isAfter(now) || (weekday != null && d.weekday != weekday)) {
    d = d.add(const Duration(days: 1));
  }
  return d;
}

/// "07:30" → (7, 30).
(int, int) parseTime(String s, (int, int) fallback) {
  final m = RegExp(r'^\s*(\d{1,2})[:.](\d{2})\s*$').firstMatch(s);
  if (m == null) return fallback;
  final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return fallback;
  return (h, mi);
}

TaskGraph _graph(String title, String instructions, {Schedule? schedule}) {
  final root = TaskNode(title: title, instructions: instructions);
  return TaskGraph(rootId: root.id, nodes: {root.id: root}, schedule: schedule);
}

void _step(TaskGraph g, String title, String instructions, String skill, {bool approve = false}) {
  final c = g.addChild(g.root, title, instructions: instructions);
  c.skillIds.add(skill);
  c.needsApproval = approve;
}

/// The morning brief: today's date, calendar, weather, headlines and (if connected) email.
TaskGraph buildMorningBrief({required String city, required int hour, required int minute, bool email = false}) {
  final g = _graph(
    'Morning brief',
    'Write my morning brief from the results below. Start with a one-line greeting with today\'s weekday and date. '
        'Then: today\'s events in time order (or "No events today"); '
        '${city.isEmpty ? '' : 'the weather in $city and what to wear or whether to take an umbrella; '}'
        'the 3 most important headlines'
        '${email ? '; important unread emails as "Sender — what they want"' : ''}. '
        'At most 10 short lines, no preamble, no markdown headings.',
    schedule: Schedule(next: nextAt(hour, minute), repeat: Repeat.daily),
  );
  _step(g, 'Today\'s date', 'Get today\'s date and week number.', 'builtin_datetime');
  _step(g, 'Today\'s calendar', 'Read today\'s events (days: 1).', 'builtin_read_calendar');
  // Location isn't available to background runs, so the weather needs a city.
  if (city.isNotEmpty) _step(g, 'Weather', 'Weather today for $city (place: $city).', 'builtin_weather');
  _step(g, 'Headlines', 'Read the 6 top headlines.', 'builtin_rss');
  if (email) _step(g, 'Unread email', 'Read the 10 newest unread emails (unread: true).', 'builtin_read_email');
  return g;
}

final List<JobTemplate> jobTemplates = [
  JobTemplate(
    id: 'morning_brief',
    title: 'Morning brief',
    blurb: 'Your day in one notification: calendar, weather, headlines and email.',
    when: 'Every day',
    icon: Icons.wb_sunny_outlined,
    needs: const ['calendar', 'notifications'],
    fields: const [
      TemplateField('city', 'Your city (for the weather)', hint: 'e.g. Berlin'),
      TemplateField('time', 'Time', hint: 'HH:MM', initial: '07:30'),
    ],
    build: (v) {
      final (h, m) = parseTime(v['time'] ?? '', (7, 30));
      return (buildMorningBrief(city: v['city'] ?? '', hour: h, minute: m, email: v['email'] == 'true'), null);
    },
  ),
  JobTemplate(
    id: 'evening_digest',
    title: 'Notification digest',
    blurb: 'Every evening, what you missed today, grouped by app, with anything that needs a reply first.',
    when: 'Every day 21:00',
    icon: Icons.notifications_active_outlined,
    needs: const ['notificationAccess'],
    fields: const [TemplateField('time', 'Time', hint: 'HH:MM', initial: '21:00')],
    build: (v) {
      final (h, m) = parseTime(v['time'] ?? '', (21, 0));
      final g = _graph(
        'Notification digest',
        'From today\'s notifications, write a digest: first anything that needs a reply or action ("App — who — what"), '
            'then one line per app for the rest. Skip ads, system and progress notifications. $_quiet',
        schedule: Schedule(next: nextAt(h, m), repeat: Repeat.daily),
      );
      _step(g, 'Read today\'s notifications', 'Read the notifications from the last 14 hours (hours: 14).', 'builtin_read_notifications');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'inbox_summary',
    title: 'Inbox summary',
    blurb: 'Unread email sorted into "reply today", "this week" and "FYI".',
    when: 'Every day 18:00',
    icon: Icons.mark_email_unread_outlined,
    needs: const ['email'],
    build: (v) {
      final g = _graph(
        'Inbox summary',
        'Sort the unread emails into "Reply today", "This week" and "FYI" with one line each: "Sender — what they want". '
            'Bills, deadlines and official letters go to "Reply today". $_quiet',
        schedule: Schedule(next: nextAt(18, 0), repeat: Repeat.daily),
      );
      _step(g, 'Read unread email', 'Read the 15 newest unread emails (unread: true).', 'builtin_read_email');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'plan_day',
    title: 'Plan my day',
    blurb: 'A time-blocked plan for today built around your calendar.',
    when: 'Every day 08:00',
    icon: Icons.view_timeline_outlined,
    needs: const ['calendar'],
    build: (v) {
      final g = _graph(
        'Plan my day',
        'Make a realistic time-blocked plan for today (HH:MM – HH:MM: activity) around my calendar events, '
            'using my latest notes for to-dos. Leave breaks. At most 12 lines.',
        schedule: Schedule(next: nextAt(8, 0), repeat: Repeat.daily),
      );
      _step(g, 'Today\'s calendar', 'Read today\'s events (days: 1).', 'builtin_read_calendar');
      _step(g, 'My notes', 'Read my 3 latest notes (count: 3).', 'builtin_read_notes');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'price_alert',
    title: 'Price drop alert',
    blurb: 'Checks a product page every day and only tells you when it drops below your price.',
    when: 'Every day 09:00',
    icon: Icons.sell_outlined,
    fields: const [
      TemplateField('url', 'Product page', hint: 'https://…'),
      TemplateField('target', 'Tell me below', hint: 'e.g. 250 EUR'),
    ],
    build: (v) {
      final url = v['url'] ?? '';
      final target = v['target'] ?? '';
      final g = _graph(
        'Price alert: ${_host(url)}',
        'If the current price is below $target, reply "Price drop: <product> is now <price> (target $target) — $url". '
            'Otherwise reply with exactly $noNews.',
        schedule: Schedule(next: nextAt(9, 0), repeat: Repeat.daily),
      );
      _step(g, 'Check the price', 'Find the product name and current price on $url.', 'builtin_web_read');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'rate_alert',
    title: 'Exchange rate alert',
    blurb: 'Tells you when a currency rate goes above the rate you want.',
    when: 'Every day 10:00',
    icon: Icons.currency_exchange,
    fields: const [
      TemplateField('from', 'From', hint: 'e.g. EUR', initial: 'EUR'),
      TemplateField('to', 'To', hint: 'e.g. USD'),
      TemplateField('target', 'Tell me above', hint: 'e.g. 1.10'),
    ],
    build: (v) {
      final from = (v['from'] ?? 'EUR').toUpperCase(), to = (v['to'] ?? 'USD').toUpperCase();
      final target = v['target'] ?? '';
      final g = _graph(
        'Rate alert $from→$to',
        'If 1 $from is worth more than $target $to, reply "Good rate: 1 $from = <rate> $to (target $target)". '
            'Otherwise reply with exactly $noNews.',
        schedule: Schedule(next: nextAt(10, 0), repeat: Repeat.daily),
      );
      _step(g, 'Today\'s rate', 'Convert 1 $from to $to (amount: 1, from: $from, to: $to).', 'builtin_currency');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'spending_week',
    title: 'Weekly spending',
    blurb: 'Adds up this week\'s card and bank payments from your SMS alerts.',
    when: 'Sundays 19:00',
    icon: Icons.account_balance_wallet_outlined,
    needs: const ['sms'],
    build: (v) {
      final g = _graph(
        'Weekly spending',
        'From the bank and card SMS of the last 7 days, list each payment as "Date — merchant — amount", '
            'then totals per category (food, transport, shopping, bills, other) and the week\'s total. '
            'Ignore OTPs and ads. $_quiet',
        schedule: Schedule(next: nextAt(19, 0, weekday: DateTime.sunday), repeat: Repeat.weekly),
      );
      _step(g, 'Read bank SMS', 'Read the 100 newest SMS (count: 100).', 'builtin_read_sms');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'week_ahead',
    title: 'Week ahead',
    blurb: 'Sunday evening: the week\'s events, busy days and what to prepare.',
    when: 'Sundays 18:00',
    icon: Icons.date_range_outlined,
    needs: const ['calendar'],
    build: (v) {
      final g = _graph(
        'Week ahead',
        'Summarise the coming week from my calendar: one line per day with its events, the busiest day, '
            'and anything to prepare or buy beforehand.',
        schedule: Schedule(next: nextAt(18, 0, weekday: DateTime.sunday), repeat: Repeat.weekly),
      );
      _step(g, 'Next 7 days', 'Read the events of the next 7 days (days: 8).', 'builtin_read_calendar');
      return (g, null);
    },
  ),
  JobTemplate(
    id: 'bill_watch',
    title: 'Bill catcher',
    blurb: 'When a notification mentions a bill, pulls out the amount and due date for you.',
    when: 'When a notification arrives',
    icon: Icons.receipt_long_outlined,
    needs: const ['notificationAccess'],
    fields: const [TemplateField('keyword', 'Word to look for', hint: 'e.g. invoice, Rechnung', initial: 'invoice')],
    build: (v) {
      final g = _graph(
        'Bill catcher',
        'The notification that started this run mentions a bill. Reply "Bill: <who> — <amount> — due <date>" '
            'and one line on what to do. If it is not really a bill, reply with exactly $noNews.',
      );
      _step(g, 'Look at it', 'Extract who sent it, the amount and the due date.', 'builtin_extract');
      return (g, JobTrigger(graphId: g.id, kind: 'notification', keyword: (v['keyword'] ?? 'invoice').trim()));
    },
  ),
  JobTemplate(
    id: 'charge_tomorrow',
    title: 'Ready for tomorrow',
    blurb: 'When you plug in at night: tomorrow\'s first event, the weather and what to prepare.',
    when: 'When I plug in (20:00–02:00)',
    icon: Icons.battery_charging_full,
    needs: const ['calendar', 'notificationAccess'],
    fields: const [TemplateField('city', 'Your city (for the weather)', hint: 'e.g. Berlin')],
    build: (v) {
      final city = v['city'] ?? '';
      final g = _graph(
        'Ready for tomorrow',
        'Tell me about tomorrow in at most 5 lines: the first event and when to leave, the other events, '
            'the weather and what to wear, and anything to prepare tonight.',
      );
      _step(g, 'Tomorrow\'s calendar', 'Read the events of today and tomorrow (days: 2) and keep tomorrow\'s.', 'builtin_read_calendar');
      if (city.isNotEmpty) _step(g, 'Tomorrow\'s weather', 'Weather for $city (place: $city).', 'builtin_weather');
      return (g, JobTrigger(graphId: g.id, kind: 'charging', fromHour: 20, toHour: 2));
    },
  ),
  JobTemplate(
    id: 'arrive_home',
    title: 'Home wrap-up',
    blurb: 'When you get home: what\'s left today and tomorrow\'s first event.',
    when: 'When I arrive home',
    icon: Icons.home_outlined,
    needs: const ['calendar', 'backgroundLocation'],
    fields: const [TemplateField('place', 'Home', hint: 'Address, or "here" if you are home now', initial: 'here')],
    build: (v) {
      final g = _graph(
        'Home wrap-up',
        'I just got home. In at most 4 lines: what\'s left on my calendar today, tomorrow\'s first event, '
            'and the newest to-do from my notes.',
      );
      _step(g, 'Calendar', 'Read the events of today and tomorrow (days: 2).', 'builtin_read_calendar');
      _step(g, 'Notes', 'Read my 2 latest notes (count: 2).', 'builtin_read_notes');
      // The place is filled in by the gallery (it looks the address up first).
      return (g, JobTrigger(graphId: g.id, kind: 'arrive', place: 'home'));
    },
  ),
];

String _host(String url) {
  final h = Uri.tryParse(url)?.host ?? '';
  return h.isEmpty ? 'product' : h.replaceFirst('www.', '');
}

/// Adds a ready-made job (and its trigger) and gives it an origin thought like other jobs.
Future<TaskGraph> addTemplate(JobTemplate t, Map<String, String> values, {JobTrigger? trigger}) async {
  final (g, tr) = t.build(values);
  store.addGraph(g);
  store.originThought(g, 'Ready-made job: ${t.title}');
  final trig = trigger ?? tr;
  if (trig != null) {
    trig.graphId = g.id;
    await triggers.set(trig);
  }
  return g;
}
