import 'dart:convert';

import 'package:http/http.dart' as http;

/// An AI company whose API key the user can bring (BYOK).
class CloudProvider {
  final String id;
  final String name;
  final bool free; // has a free API tier (no card needed)
  final String keyUrl; // where to get a key
  final String keyHint; // what a key looks like
  final String blurb;
  const CloudProvider(this.id, this.name, {required this.free, required this.keyUrl, required this.keyHint, required this.blurb});

  String get site => Uri.parse(keyUrl).host;
}

/// The top providers: the free ones first.
const cloudProviders = [
  CloudProvider('gemini', 'Google Gemini',
      free: true,
      keyUrl: 'https://aistudio.google.com/app/apikey',
      keyHint: 'AIzaSy…',
      blurb: 'Free key in 1 click with your Google account. Generous daily limits.'),
  CloudProvider('groq', 'Groq',
      free: true,
      keyUrl: 'https://console.groq.com/keys',
      keyHint: 'gsk_…',
      blurb: 'Free key, no card needed. Very fast open models (Llama, Qwen, GPT-OSS…).'),
  CloudProvider('openrouter', 'OpenRouter',
      free: true,
      keyUrl: 'https://openrouter.ai/settings/keys',
      keyHint: 'sk-or-…',
      blurb: 'One key for hundreds of models. Models marked FREE cost nothing (daily limit).'),
  CloudProvider('openai', 'OpenAI',
      free: false,
      keyUrl: 'https://platform.openai.com/api-keys',
      keyHint: 'sk-…',
      blurb: 'GPT models. Paid: add credit to your OpenAI account first.'),
  CloudProvider('anthropic', 'Anthropic Claude',
      free: false,
      keyUrl: 'https://platform.claude.com/settings/keys',
      keyHint: 'sk-ant-…',
      blurb: 'Claude models. Paid: add credit in the Claude Console first.'),
];

CloudProvider cloudProvider(String id) => cloudProviders.firstWhere((p) => p.id == id, orElse: () => cloudProviders.first);

/// A model a key can use.
class CloudModel {
  final String id;
  final String name;
  final bool free;
  const CloudModel(this.id, this.name, {this.free = false});

  String get label => free ? '$name · FREE' : name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'free': free};
  factory CloudModel.fromJson(Map<String, dynamic> j) =>
      CloudModel(j['id'] ?? '', j['name'] ?? j['id'] ?? '', free: j['free'] == true);
}

/// Groq, OpenRouter, OpenAI (OpenAI-style API) and Claude. Gemini has its own code.
class CloudAi {
  static const _base = {
    'groq': 'https://api.groq.com/openai/v1',
    'openrouter': 'https://openrouter.ai/api/v1',
    'openai': 'https://api.openai.com/v1',
  };

  static Map<String, String> _headers(String provider, String key) => provider == 'anthropic'
      ? {'x-api-key': key.trim(), 'anthropic-version': '2023-06-01', 'Content-Type': 'application/json'}
      : {
          'Authorization': 'Bearer ${key.trim()}',
          'Content-Type': 'application/json',
          if (provider == 'openrouter') 'X-Title': 'DotBot',
        };

  /// Checks a key and returns every chat model it can use (free ones first), or null if the key is bad.
  static Future<List<CloudModel>?> listModels(String provider, String key) async {
    try {
      if (provider == 'anthropic') {
        final res = await http
            .get(Uri.parse('https://api.anthropic.com/v1/models?limit=1000'), headers: _headers(provider, key))
            .timeout(const Duration(seconds: 15));
        if (res.statusCode != 200) return null;
        final data = (jsonDecode(res.body)['data'] as List?) ?? const [];
        final out = [
          for (final m in data.whereType<Map>()) CloudModel('${m['id']}', '${m['display_name'] ?? m['id']}'),
        ];
        // Newest first as the API sends them; Sonnet is a good default.
        out.sort((a, b) => (a.id.contains('sonnet') ? 0 : 1) - (b.id.contains('sonnet') ? 0 : 1));
        return out;
      }
      if (provider == 'openrouter') {
        // The model list is public, so check the key itself first.
        final check = await http
            .get(Uri.parse('https://openrouter.ai/api/v1/key'), headers: _headers(provider, key))
            .timeout(const Duration(seconds: 15));
        if (check.statusCode != 200) return null;
      }
      final res = await http
          .get(Uri.parse('${_base[provider]}/models'), headers: _headers(provider, key))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return null;
      final data = (jsonDecode(res.body)['data'] as List?) ?? const [];
      final out = <CloudModel>[];
      for (final m in data.whereType<Map>()) {
        final id = '${m['id']}';
        final n = id.toLowerCase();
        switch (provider) {
          case 'openrouter':
            final outs = ((m['architecture'] as Map?)?['output_modalities'] as List?) ?? const ['text'];
            if (!outs.contains('text')) continue;
            final p = (m['pricing'] as Map?) ?? const {};
            final free = n.endsWith(':free') || n == 'openrouter/free' || ('${p['prompt']}' == '0' && '${p['completion']}' == '0');
            out.add(CloudModel(id, '${m['name'] ?? id}', free: free));
          case 'groq':
            if (['whisper', 'tts', 'orpheus', 'playai', 'guard'].any(n.contains)) continue;
            out.add(CloudModel(id, id, free: true)); // every Groq model is on its free plan
          default: // openai
            final chat = n.startsWith('gpt-') || n.startsWith('chatgpt-') || RegExp(r'^o\d').hasMatch(n);
            final skip = ['embedding', 'tts', 'whisper', 'dall-e', 'image', 'audio', 'realtime', 'transcribe', 'search',
                'moderation', 'instruct', 'codex', 'computer-use'].any(n.contains);
            if (chat && !skip) out.add(CloudModel(id, id));
        }
      }
      if (provider == 'openai') {
        // A cheap, capable default first, then newest names.
        out.sort((a, b) => b.id.compareTo(a.id));
        final pick = out.indexWhere((m) => RegExp(r'^gpt-[\d.]+-mini$').hasMatch(m.id));
        if (pick > 0) out.insert(0, out.removeAt(pick));
      } else {
        out.sort((a, b) {
          if (a.free != b.free) return a.free ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        final router = out.indexWhere((m) => m.id == 'openrouter/free');
        if (router > 0) out.insert(0, out.removeAt(router));
      }
      return out;
    } catch (_) {
      return null;
    }
  }

  /// One chat call. [turns] alternate user/assistant and end with the user.
  /// Tries each key, then the next model when one is busy or unavailable.
  static Future<String> complete({
    required String provider,
    required List<String> keys,
    required List<String> models,
    required String system,
    required List<(bool user, String text)> turns,
    double? temperature,
    bool json = false,
  }) async {
    final name = cloudProvider(provider).name;
    if (keys.isEmpty) throw Exception('No $name API key set.');
    // Messages that alternate and start with the user; a leading assistant message goes into the system text.
    final clean = turns.where((t) => t.$2.trim().isNotEmpty).toList();
    var sys = system;
    while (clean.isNotEmpty && !clean.first.$1) {
      sys = '$sys\n\nEarlier you said:\n${clean.removeAt(0).$2}';
    }
    final msgs = <Map<String, dynamic>>[];
    for (final t in clean) {
      final role = t.$1 ? 'user' : 'assistant';
      if (msgs.isNotEmpty && msgs.last['role'] == role) {
        msgs.last['content'] = '${msgs.last['content']}\n\n${t.$2}';
      } else {
        msgs.add({'role': role, 'content': t.$2});
      }
    }
    if (msgs.isEmpty || msgs.last['role'] != 'user') msgs.add({'role': 'user', 'content': 'Continue.'});

    String? lastError;
    for (final key in keys) {
      var badKey = false;
      for (final model in models) {
        var maxTokens = 8192;
        for (var attempt = 0; attempt < 2; attempt++) {
          http.Response res;
          try {
            if (provider == 'anthropic') {
              res = await http
                  .post(Uri.parse('https://api.anthropic.com/v1/messages'),
                      headers: _headers(provider, key),
                      body: jsonEncode({
                        'model': model,
                        'max_tokens': maxTokens,
                        if (sys.trim().isNotEmpty) 'system': sys,
                        'messages': msgs,
                        if (temperature != null) 'temperature': temperature,
                      }))
                  .timeout(const Duration(seconds: 180));
            } else {
              res = await http
                  .post(Uri.parse('${_base[provider]}/chat/completions'),
                      headers: _headers(provider, key),
                      body: jsonEncode({
                        'model': model,
                        'messages': [
                          if (sys.trim().isNotEmpty) {'role': 'system', 'content': sys},
                          ...msgs,
                        ],
                        // OpenAI's reasoning models only accept the default temperature.
                        if (temperature != null && provider != 'openai') 'temperature': temperature,
                        if (json && attempt == 0) 'response_format': {'type': 'json_object'},
                      }))
                  .timeout(const Duration(seconds: 180));
            }
          } catch (_) {
            lastError = 'Could not reach $name. Check your internet connection.';
            break;
          }
          if (res.statusCode == 200) {
            final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
            final text = provider == 'anthropic'
                ? ((j['content'] as List?) ?? const [])
                    .whereType<Map>()
                    .where((c) => c['type'] == 'text')
                    .map((c) => '${c['text']}')
                    .join()
                    .trim()
                : '${(((j['choices'] as List?)?.firstOrNull as Map?)?['message'] as Map?)?['content'] ?? ''}'.trim();
            if (text.isNotEmpty) return text;
            lastError = '$name returned an empty answer.';
            break;
          }
          var msg = '';
          try {
            final e = jsonDecode(utf8.decode(res.bodyBytes));
            final err = e is Map ? e['error'] : null;
            msg = err is Map ? '${err['message'] ?? ''}' : (err is String ? err : '');
          } catch (_) {}
          lastError = '$name error ${res.statusCode}${msg.isEmpty ? '' : ': $msg'}';
          if (res.statusCode == 401 || res.statusCode == 403) {
            badKey = true;
            break;
          }
          // Too many output tokens for this model, or no JSON mode: try once more, simpler.
          if (res.statusCode == 400 && attempt == 0) {
            if (msg.contains('max_tokens')) maxTokens = 4096;
            continue;
          }
          break; // 404 / 429 / 5xx: next model
        }
        if (badKey) break;
      }
    }
    throw Exception(lastError ?? '$name gave no answer.');
  }
}
