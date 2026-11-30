import 'models.dart';
import 'store.dart';

/// Example thoughts, skills, task graphs and past runs, so every screen has
/// something to show on first start. Settings › "Load demo data" brings it back.
void seedDemo(AppStore store) {
  final now = DateTime.now();
  DateTime ago({int days = 0, int hours = 0, int minutes = 0}) =>
      now.subtract(Duration(days: days, hours: hours, minutes: minutes));
  DateTime nextAt(int weekday, int h, int m) {
    var d = DateTime(now.year, now.month, now.day, h, m);
    while (d.weekday != weekday || !d.isAfter(now)) {
      d = d.add(const Duration(days: 1));
    }
    return d;
  }

  DateTime nextDaily(int h, int m) {
    var d = DateTime(now.year, now.month, now.day, h, m);
    if (!d.isAfter(now)) d = d.add(const Duration(days: 1));
    return d;
  }

  // ---------------- AI-written skills ----------------
  final jobScorer = Skill(
    id: 'demo_job_scorer',
    name: 'Job scorer',
    description: 'Scores job posts 1–10 for a senior backend engineer in Berlin and keeps the best.',
    instructions: 'For each job in the input, give a score from 1 to 10 for a senior backend engineer '
        '(Go, Kotlin, cloud) who wants Berlin or remote. Consider seniority, stack, salary if shown and visa/relocation support. '
        'Output a table: Score | Title | Company | Link | One-line reason. Keep only jobs scoring 7 or more.',
    aiWritten: true,
    version: 2,
    testStatus: 'passed',
    testInput: '1. Senior Backend Engineer (Go) — Acme Cloud, Berlin — https://example.com/job/1\n'
        '2. Junior PHP Developer — Webshop GmbH, Köln — https://example.com/job/2',
    lastTestOutput: 'Score | Title | Company | Link | Reason\n'
        '9 | Senior Backend Engineer (Go) | Acme Cloud | https://example.com/job/1 | Senior, Go, Berlin.',
  );
  final cvTailor = Skill(
    id: 'demo_cv_tailor',
    name: 'CV tailor',
    description: 'Rewrites the CV summary and top bullets to match a job\'s must-haves.',
    instructions: 'Using the job post(s) in the input, rewrite a 3-line CV summary and the 3 most relevant achievement bullets '
        'for each job. Never invent experience; if something is missing, write [ADD: …]. Output per job: "## Company — Title" then the text.',
    aiWritten: true,
    testStatus: 'untested',
  );
  final emailTriage = Skill(
    id: 'demo_email_triage',
    name: 'Email triage',
    description: 'Sorts emails into Reply today / This week / FYI / Ignore with a one-line reason.',
    instructions: 'Sort the emails in the input into four groups: "Reply today", "This week", "FYI", "Ignore". '
        'Under each group list "Sender — Subject: one-line reason". Bills, deadlines and official letters (Behörde, Finanzamt) go to Reply today.',
    aiWritten: true,
    testStatus: 'passed',
  );
  final packing = Skill(
    id: 'demo_packing',
    name: 'Packing list',
    description: 'Makes a packing list from the trip length and weather forecast.',
    instructions: 'Make a packing list for the trip in the task using the weather in the input. Group by Clothes, Toiletries, Tech, Documents.',
    aiWritten: true,
    testStatus: 'failed',
    testInput: 'Hamburg, 2 nights, 4–9°C, rain likely',
    lastTestOutput: 'Error: The AI did not answer in time.',
  );
  final priceWatch = Skill(
    id: 'demo_price_watch',
    name: 'Price watcher',
    description: 'Reads a product page and reports the current price and whether it is below a target.',
    instructions: 'Find the product name and current price on the page. Compare with the target price in the task. '
        'Answer: "<product>: <price> — BUY (below target)" or "— WAIT (above target)".',
    type: 'web_read',
    params: 'url: the product page address',
    aiWritten: true,
    testStatus: 'untested',
  );
  store.skills.addAll([jobScorer, cvTailor, emailTriage, packing, priceWatch]);

  // ---------------- graph helpers ----------------
  TaskGraph graph(String title, String instructions, {Schedule? schedule}) {
    final root = TaskNode(title: title, instructions: instructions);
    final g = TaskGraph(rootId: root.id, nodes: {root.id: root}, schedule: schedule, created: ago(days: 3));
    store.graphs.add(g);
    return g;
  }

  TaskNode add(TaskGraph g, TaskNode parent, String title, String instructions,
      {String? skill, List<String>? skills, bool approve = false}) {
    final c = g.addChild(parent, title, instructions: instructions);
    if (skill != null) c.skillIds.add(skill);
    if (skills != null) c.skillIds.addAll(skills);
    c.needsApproval = approve;
    return c;
  }

  void ran(TaskNode n, TaskStatus status, DateTime at, String output, List<String> log, {bool errorLast = false}) {
    n.status = status;
    n.startedAt = at;
    n.finishedAt = at.add(const Duration(seconds: 20));
    n.output = output;
    for (var i = 0; i < log.length; i++) {
      n.logs.add(LogLine(log[i], at: at.add(Duration(seconds: i * 4)), error: errorLast && i == log.length - 1));
    }
  }

  // 1 ---------------- Weekly job hunt (scheduled, not run yet) ----------------
  final jobs = graph(
    'Weekly job hunt',
    'Every Monday, find new senior backend jobs in Berlin (or remote in Germany) and prepare applications for the best ones.',
    schedule: Schedule(next: nextAt(DateTime.monday, 9, 0), repeat: Repeat.weekly),
  );
  final search = add(jobs, jobs.root, 'Search job boards', 'Collect this week\'s new postings from two boards.');
  add(jobs, search, 'Search LinkedIn', 'Search: senior backend engineer Berlin Go Kotlin site:linkedin.com/jobs',
      skill: 'builtin_web_search');
  add(jobs, search, 'Search StepStone', 'Search: Senior Backend Entwickler Berlin site:stepstone.de', skill: 'builtin_web_search');
  add(jobs, jobs.root, 'Score jobs', 'Score every job found and keep the best (7+).', skill: jobScorer.id);
  final prep = add(jobs, jobs.root, 'Prepare applications', 'For the top 3 jobs, prepare what I need to apply.');
  add(jobs, prep, 'Tailor CV summary', 'Tailor my CV summary for each of the top 3 jobs.', skill: cvTailor.id);
  add(jobs, prep, 'Write cover email', 'Write a short cover email for the best job.', skill: 'builtin_write_email');
  add(jobs, prep, 'Open email draft', 'Open the cover email as a draft to the recruiter (leave "to" empty if unknown).',
      skill: 'builtin_compose_email', approve: true);
  add(jobs, prep, 'Save to notes', 'Save the shortlist and CV texts as a note "Job hunt <date>".', skill: 'builtin_save_note');

  // 2 ---------------- Morning briefing (daily, ran OK yesterday) ----------------
  final brief = graph(
    'Morning briefing',
    'Every morning: today\'s date, Berlin weather and top news, as a short briefing saved to notes.',
    schedule: Schedule(next: nextDaily(7, 30), repeat: Repeat.daily, lastRun: ago(days: 1, hours: 2)),
  );
  final t0 = ago(days: 1, hours: 2);
  final bDate = add(brief, brief.root, 'Today\'s date', 'Get today\'s date and week number.', skill: 'builtin_datetime');
  final bWeather = add(brief, brief.root, 'Weather in Berlin', 'Weather for Berlin today and the next 2 days.', skill: 'builtin_weather');
  final bNews = add(brief, brief.root, 'Top news', 'Read the 5 top headlines from Tagesschau.', skill: 'builtin_rss');
  final bSum = add(brief, brief.root, 'Write briefing', 'Turn the date, weather and news into a 5-bullet briefing.',
      skill: 'builtin_summarise');
  final bSave = add(brief, brief.root, 'Save briefing', 'Save the briefing as a note titled "Briefing <date>".',
      skill: 'builtin_save_note');
  ran(bDate, TaskStatus.done, t0, 'Now: Sunday, 2026-11-29 07:30 (CET), ISO week 48.', ['Skill "Date & time"…', 'Done.']);
  ran(bWeather, TaskStatus.done, t0.add(const Duration(seconds: 25)),
      'Weather in Berlin, Germany: 3.1°C (feels -0.4°C), overcast, wind 14 km/h.\n'
      '2026-11-29: 1.2–4.0°C, overcast, rain chance 20%\n2026-11-30: 0.5–3.8°C, light rain, rain chance 70%\n'
      '2026-12-01: -1.0–2.9°C, partly cloudy, rain chance 10%',
      ['Skill "Weather"…', 'Weather: {"place":"Berlin"}', 'Weather for Berlin, Germany', 'Done.']);
  ran(bNews, TaskStatus.done, t0.add(const Duration(seconds: 50)),
      '- [Example] Bundestag debates 2027 budget\n- [Example] Deutsche Bahn announces winter timetable\n'
      '- [Example] Christmas markets open across Germany\n- [Example] DAX closes slightly higher\n- [Example] Hertha wins 2–1',
      ['Skill "Read news feed"…', 'Read news feed: {"count":5}', 'Reading feed https://www.tagesschau.de/index~rss2.xml', 'Done.']);
  const briefing = '• Sunday 29 Nov, week 48.\n• Berlin: 3°C and overcast; light rain likely tomorrow — take an umbrella.\n'
      '• Budget debate in the Bundestag this week.\n• Deutsche Bahn winter timetable starts soon.\n• Christmas markets are open.';
  ran(bSum, TaskStatus.done, t0.add(const Duration(minutes: 1, seconds: 10)), briefing, ['Skill "Summarise"…', 'Done.']);
  ran(bSave, TaskStatus.done, t0.add(const Duration(minutes: 1, seconds: 30)), 'Saved note "Briefing 29 Nov".\n\n$briefing',
      ['Skill "Save note"…', 'Save note: {"title":"Briefing 29 Nov"}', 'Saved 1764397830000-briefing-29-nov.md', 'Done.']);
  ran(brief.root, TaskStatus.done, t0.add(const Duration(minutes: 1, seconds: 40)), briefing,
      ['Combining 5 results…', 'Done.']);
  brief.lastRunAt = t0;
  brief.lastRunResult = 'done';

  // 3 ---------------- Weekend trip (ran, failed at the packing list) ----------------
  final trip = graph('Weekend trip to Hamburg', 'Plan a 2-night weekend in Hamburg next Saturday: weather, sights, packing, calendar and directions.');
  final t1 = ago(hours: 5);
  final research = add(trip, trip.root, 'Research', 'Find what I need to know before going.');
  final tw = add(trip, research, 'Weather in Hamburg', 'Weather forecast for Hamburg.', skill: 'builtin_weather');
  final ts = add(trip, research, 'Top sights', 'Wikipedia summary of Hamburg; pick 3 sights for a rainy weekend.',
      skill: 'builtin_wikipedia');
  final tp = add(trip, trip.root, 'Packing list', 'Packing list for 2 nights using the forecast.', skill: packing.id);
  final tc = add(trip, trip.root, 'Add trip to calendar', 'Add "Hamburg weekend" next Saturday 09:00 for 2 days.',
      skill: 'builtin_calendar', approve: true);
  final td = add(trip, trip.root, 'Directions to Hamburg Hbf', 'Open transit directions to Hamburg Hauptbahnhof.',
      skill: 'builtin_directions', approve: true);
  ran(tw, TaskStatus.done, t1, 'Weather in Hamburg, Germany: 5.2°C, light rain, wind 22 km/h.\nSat: 4–8°C, rain chance 65%\nSun: 3–7°C, rain chance 40%',
      ['Skill "Weather"…', 'Weather: {"place":"Hamburg"}', 'Weather for Hamburg, Germany', 'Done.']);
  ran(ts, TaskStatus.done, t1.add(const Duration(seconds: 30)),
      'Hamburg: Germany\'s second-largest city and a major port on the Elbe.\nRainy-day picks: Miniatur Wunderland, Elbphilharmonie Plaza, Kunsthalle.',
      ['Skill "Wikipedia"…', 'Wikipedia: Hamburg', 'Done.']);
  ran(research, TaskStatus.done, t1.add(const Duration(seconds: 50)), 'Rainy, 3–8°C. Indoor sights: Miniatur Wunderland, Elbphilharmonie, Kunsthalle.',
      ['Combining 2 results…', 'Done.']);
  ran(tp, TaskStatus.failed, t1.add(const Duration(minutes: 1)), '',
      ['Skill "Packing list"…', 'Error: Exception: The AI did not answer in time.', 'Retry 1…',
          'Error: Exception: The AI did not answer in time.'],
      errorLast: true);
  tc.status = TaskStatus.skipped;
  td.status = TaskStatus.skipped;
  trip.root.status = TaskStatus.skipped;
  trip.root.log('Stopped: "Packing list" did not finish.', error: true);
  trip.lastRunAt = t1;
  trip.lastRunResult = 'failed';

  // 4 ---------------- Inbox triage (daily evening) ----------------
  final inbox = graph('Inbox triage', 'Every evening: read new email, sort it, draft replies for anything urgent and save a summary.',
      schedule: Schedule(next: nextDaily(18, 0), repeat: Repeat.daily));
  add(inbox, inbox.root, 'Read new emails', 'Read the 15 newest unread emails.', skill: 'builtin_read_email');
  add(inbox, inbox.root, 'Sort by priority', 'Sort the emails.', skill: emailTriage.id);
  add(inbox, inbox.root, 'Draft urgent replies', 'Write short replies for the "Reply today" emails.', skill: 'builtin_write_email');
  add(inbox, inbox.root, 'Save summary', 'Save the sorted list as a note "Inbox <date>".', skill: 'builtin_save_note');

  // 5 ---------------- Money to India (one-off, tomorrow) ----------------
  final money = graph('Send money home', 'Compare what 500 EUR is in INR today and what fees cost, then share the best option with family.',
      schedule: Schedule(next: nextDaily(12, 0), repeat: Repeat.once));
  add(money, money.root, 'Convert 500 EUR to INR', 'Convert 500 EUR to INR at today\'s rate.', skill: 'builtin_currency');
  add(money, money.root, 'Work out fees', 'Calculate: bank A charges 1.2% + 3 EUR, bank B a flat 7.5 EUR. Expression for A: 500*0.012+3',
      skill: 'builtin_calculator');
  add(money, money.root, 'Pick cheapest', 'Which option leaves the most INR? Bank A (1.2% + 3 EUR) or bank B (7.5 EUR flat).',
      skill: 'builtin_decide');
  add(money, money.root, 'Share with family', 'Share the result as a short WhatsApp-style message.', skill: 'builtin_share', approve: true);

  // 6 ---------------- Quick phone actions ----------------
  final pharmacy = graph('Find a pharmacy now', 'Find where I am and show pharmacies nearby.');
  add(pharmacy, pharmacy.root, 'Where am I', 'Get my current location.', skill: 'builtin_location');
  add(pharmacy, pharmacy.root, 'Show pharmacies', 'Open Maps with "Apotheke" near my location.', skill: 'builtin_open_maps', approve: true);

  final dentist = graph('Book a dentist', 'Find a well-rated dentist in Berlin Mitte, call them and put the visit in the calendar.');
  add(dentist, dentist.root, 'Search dentists', 'Search: Zahnarzt Berlin Mitte English speaking', skill: 'builtin_web_search');
  add(dentist, dentist.root, 'Pick one', 'Pick the best-sounding practice and give its phone number.', skill: 'builtin_decide');
  add(dentist, dentist.root, 'Call the practice', 'Call the number found (demo number: +49 30 12345678).', skill: 'builtin_call', approve: true);
  add(dentist, dentist.root, 'Add appointment', 'Add "Dentist" next Wednesday 10:00 for 45 minutes.', skill: 'builtin_calendar',
      approve: true);

  final price = graph('Watch a price', 'Check a product page and tell me if the price is under 250 EUR.');
  add(price, price.root, 'Check the price', 'Product: https://www.example.com — target 250 EUR.', skill: priceWatch.id);
  add(price, price.root, 'Copy result', 'Copy the verdict to the clipboard.', skill: 'builtin_copy');

  // ---------------- Thoughts ----------------
  final th1 = Thought(title: 'Weekly job hunt', updated: ago(days: 2))
    ..messages.addAll([
      ChatMsg('user', 'Every Monday, find new senior backend jobs in Berlin and draft applications for the good ones.', at: ago(days: 2, minutes: 9)),
      ChatMsg('ai', 'Nice. Here\'s how I\'d break it down: search two job boards, score the results, then tailor your CV '
          'and draft a cover email for the top 3. What counts as a "good" job for you — remote OK, a salary floor, a stack?',
          at: ago(days: 2, minutes: 8)),
      ChatMsg('user', 'Remote in Germany is fine. Go or Kotlin. Must be senior.', at: ago(days: 2, minutes: 6)),
      ChatMsg('ai', 'Here\'s a plan: ${jobs.nodes.length} tasks under "Weekly job hunt". Open it in Plan to edit, test or schedule it.',
          graphId: jobs.id, at: ago(days: 2, minutes: 5)),
    ]);
  final th2 = Thought(title: 'Moving to a new flat in Berlin', updated: ago(days: 1))
    ..messages.addAll([
      ChatMsg('user', 'I\'m moving flats in Berlin in January. What do I need to sort out?', at: ago(days: 1, minutes: 20)),
      ChatMsg('ai', 'The big ones: give notice on the old flat (usually 3 months), book movers or a van early, '
          'register the new address at the Bürgeramt within 14 days (Anmeldung), move internet and electricity, '
          'and tell your bank, insurer and employer. Want me to turn this into a task graph with reminders?',
          at: ago(days: 1, minutes: 19)),
      ChatMsg('user', 'Yes, but first: how early should I book the Bürgeramt appointment?', at: ago(days: 1, minutes: 15)),
      ChatMsg('ai', 'As early as you can — slots in Berlin are often booked out weeks ahead. Book one for the first days '
          'after the move and keep checking for cancellations. Tap "Make task" and I\'ll plan the whole move.',
          at: ago(days: 1, minutes: 14)),
    ]);
  final th3 = Thought(title: 'Price watcher skill', updated: ago(hours: 3))
    ..messages.addAll([
      ChatMsg('user', 'Write a skill that reads a product page and tells me if the price is below my target.', at: ago(hours: 3, minutes: 2)),
      ChatMsg('ai', 'I wrote the skill "Price watcher". Test it before tasks use it.', skillId: priceWatch.id, at: ago(hours: 3)),
    ]);
  store.thoughts.addAll([th1, th2, th3]);
  store.currentThoughtId = th1.id;
  store.currentGraphId = jobs.id;
}
