import '../models.dart';

/// Skills that ship with DotBot. Tool skills run code (no backend, free public
/// APIs or other apps on the phone); "AI" ones are ready-made prompts.
List<Skill> builtinSkills() => [
      // ---------- AI ----------
      _ai('builtin_think', 'Think (AI)', 'Reason, write, summarise or decide using the AI model.',
          'Do the task carefully. Be concise and concrete. Output only the result.'),
      _ai('builtin_summarise', 'Summarise', 'Turns long text into 3–6 short bullet points.',
          'Summarise the input in 3 to 6 short bullet points. Keep names, numbers, dates and links.'),
      _ai('builtin_translate', 'Translate', 'Translates text (to English unless the task names a language).',
          'Translate the input. Use the language the task asks for, otherwise English. Keep the formatting. Output only the translation.'),
      _ai('builtin_write_email', 'Write email', 'Writes a short, polite email from notes.',
          'Write a clear, friendly email from the input. Start with "Subject: …" on the first line, then the body. Keep it under 150 words.'),
      _ai('builtin_plan_day', 'Plan my day', 'Turns tasks and events into a time-blocked plan.',
          'Make a realistic time-blocked plan (HH:MM – HH:MM: activity) from the input. Put important things first and leave breaks.'),
      _ai('builtin_checklist', 'Make checklist', 'Turns a goal or notes into a checklist.',
          'Turn the input into a checklist of concrete steps, one per line starting with "- [ ]". At most 12 items.'),
      _ai('builtin_extract', 'Extract facts', 'Pulls names, dates, prices, links and to-dos out of text.',
          'From the input, list every person, organisation, date/time, amount or price, address, link and to-do as "Type: value" lines.'),
      _ai('builtin_decide', 'Pick the best', 'Compares options and picks one, with reasons.',
          'Compare the options in the input against the goal in the task. Pick one. Give the choice first, then 2–4 short reasons.'),

      // ---------- Web ----------
      _tool('builtin_web_search', 'Web search', 'Searches the web (DuckDuckGo) and returns the top results.', 'web_search',
          'query: what to search for', 'Web'),
      _tool('builtin_web_read', 'Read web page', 'Downloads a web page and extracts what the task asks for.', 'web_read',
          'url: the full web address (https://…)', 'Web',
          instructions: 'Extract the information the task asks for from the page text.'),
      _tool('builtin_support_email', 'Find customer care email',
          'Finds the customer service / support email address of a company, product or service.', 'find_support_email',
          'company: the company, product or service (e.g. "Deutsche Bahn", "Spotify")', 'Web'),
      _tool('builtin_wikipedia', 'Wikipedia', 'Looks up a topic on Wikipedia and returns the summary.', 'wikipedia',
          'topic: the article to look up\nlang: language code, e.g. en or de (default en)', 'Web'),
      _tool('builtin_weather', 'Weather', 'Current weather and 3-day forecast for a place (Open-Meteo).', 'weather',
          'place: city or place name (empty = where I am)', 'Web'),
      _tool('builtin_currency', 'Convert currency', 'Converts money between currencies at today\'s rate.', 'currency',
          'amount: number\nfrom: currency code, e.g. EUR\nto: currency code, e.g. INR', 'Web'),
      _tool('builtin_rss', 'Read news feed', 'Reads the latest headlines from an RSS/Atom feed.', 'rss',
          'url: feed address (default: Tagesschau)\ncount: how many headlines (default 8)', 'Web'),

      // ---------- Phone ----------
      _tool('builtin_location', 'Where am I', 'Gets the phone\'s current location and address.', 'location', '', 'Phone'),
      _tool('builtin_open_maps', 'Open in Maps', 'Shows a place or search in the maps app.', 'open_maps',
          'query: place, address or search like "pharmacy near me"', 'Phone'),
      _tool('builtin_directions', 'Directions', 'Opens turn-by-turn directions in the maps app.', 'directions',
          'destination: where to go\nmode: driving, walking, transit or bicycling', 'Phone'),
      _tool('builtin_compose_email', 'Compose email', 'Opens your mail app with a ready-to-send draft.', 'compose_email',
          'to: email address(es)\nsubject: subject line\nbody: email text', 'Phone'),
      _tool('builtin_read_email', 'Read email', 'Reads your latest emails (IMAP, set up in AI settings).', 'read_email',
          'count: how many emails (default 10)\nunread: true to read only unread', 'Phone'),
      _tool('builtin_sms', 'Send SMS', 'Opens Messages with a text ready to send.', 'send_sms',
          'to: phone number\nbody: message text', 'Phone'),
      _tool('builtin_call', 'Call', 'Opens the dialer with a number.', 'call', 'number: phone number', 'Phone'),
      _tool('builtin_calendar', 'Add to calendar', 'Opens your calendar with a new event filled in.', 'add_calendar',
          'title: event title\nstart: date and time, ISO 8601 (e.g. 2026-12-05T18:00)\ndurationMinutes: number\nlocation: place\ndescription: notes',
          'Phone'),
      _tool('builtin_share', 'Share', 'Shares text to WhatsApp, Telegram, Notes or any app.', 'share',
          'text: what to share (default: the input)', 'Phone'),
      _tool('builtin_open_url', 'Open link', 'Opens a link in the browser or its app.', 'open_url', 'url: the web address', 'Phone'),
      _tool('builtin_copy', 'Copy to clipboard', 'Copies text so you can paste it anywhere.', 'copy_clipboard',
          'text: what to copy (default: the input)', 'Phone'),
      _tool('builtin_clipboard', 'Read clipboard', 'Uses whatever text you copied last.', 'read_clipboard', '', 'Phone'),

      // ---------- Data ----------
      _tool('builtin_save_note', 'Save note', 'Saves text as a note on this phone.', 'save_note',
          'title: short note title\ntext: note text (default: the input)', 'Data'),
      _tool('builtin_read_notes', 'Read notes', 'Reads your latest saved notes.', 'read_notes', 'count: how many (default 5)', 'Data'),
      _tool('builtin_datetime', 'Date & time', 'Today\'s date, time, weekday and week number.', 'datetime', '', 'Data'),
      _tool('builtin_calculator', 'Calculator', 'Works out a maths expression exactly.', 'calculator',
          'expression: e.g. (1299 * 0.19) + 4.5', 'Data'),
    ];

Skill _ai(String id, String name, String desc, String instructions) => Skill(
      id: id,
      name: name,
      description: desc,
      instructions: instructions,
      type: 'prompt',
      category: 'AI',
      builtIn: true,
      testStatus: 'passed',
    );

Skill _tool(String id, String name, String desc, String type, String params, String category, {String instructions = ''}) =>
    Skill(
      id: id,
      name: name,
      description: desc,
      instructions: instructions,
      type: type,
      params: params,
      category: category,
      builtIn: true,
      testStatus: 'passed',
    );
