import 'dart:convert';

import 'package:http/http.dart' as http;

class AiTurn {
  final bool user;
  final String text;
  const AiTurn(this.user, this.text);
}

class GeminiModel {
  final String name; // e.g. models/gemini-flash-latest
  final String displayName;
  final bool supportsThinking;
  const GeminiModel(this.name, this.displayName, this.supportsThinking);

  Map<String, dynamic> toJson() => {'name': name, 'displayName': displayName, 'supportsThinking': supportsThinking};
  factory GeminiModel.fromJson(Map<String, dynamic> j) =>
      GeminiModel(j['name'] ?? '', j['displayName'] ?? j['name'] ?? '', j['supportsThinking'] == true);

  static const defaults = [
    GeminiModel('models/gemini-flash-latest', 'Gemini Flash (latest)', true),
  ];
}

/// Gemini API with the user's own keys (BYOK), like ClipChop: several keys can
/// be added; a call moves to the next key/model when one is rate-limited.
class GeminiAi {
  /// Checks a key and returns the Flash text models it can use (newest first), or null if the key is bad.
  static Future<List<GeminiModel>?> validateAndFetchModels(String apiKey) async {
    try {
      final res = await http
          .get(Uri.parse('https://generativelanguage.googleapis.com/v1beta/models?pageSize=200'),
              headers: {'x-goog-api-key': apiKey.trim()})
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final models = (jsonDecode(res.body)['models'] as List?) ?? const [];
      final out = <GeminiModel>[];
      for (final m in models) {
        if (m is! Map) continue;
        final methods = (m['supportedGenerationMethods'] as List?) ?? const [];
        final name = (m['name'] ?? '').toString();
        final n = name.toLowerCase();
        if (!methods.contains('generateContent') || !n.contains('flash')) continue;
        if (['omni', 'live', 'tts', 'image', 'audio', 'embedding'].any(n.contains)) continue;
        out.add(GeminiModel(name, (m['displayName'] ?? name).toString(), m['thinking'] == true || !n.contains('1.5')));
      }
      // "latest" aliases first, then newest versions
      out.sort((a, b) {
        final la = a.name.contains('latest') ? 0 : 1;
        final lb = b.name.contains('latest') ? 0 : 1;
        if (la != lb) return la - lb;
        return b.name.compareTo(a.name);
      });
      return out.isEmpty ? GeminiModel.defaults : out;
    } catch (_) {
      return null;
    }
  }

  static Future<String> complete({
    required List<String> keys,
    required List<String> models,
    required bool thinking,
    required String system,
    required List<AiTurn> turns,
  }) async {
    final contents = <Map<String, dynamic>>[];
    for (final t in turns) {
      if (t.text.trim().isEmpty) continue;
      final role = t.user ? 'user' : 'model';
      // Gemini wants alternating roles; merge neighbours with the same role.
      if (contents.isNotEmpty && contents.last['role'] == role) {
        (contents.last['parts'] as List).add({'text': t.text});
      } else {
        contents.add({
          'role': role,
          'parts': [
            {'text': t.text}
          ]
        });
      }
    }
    // The request must not end on a model turn.
    if (contents.isEmpty || contents.last['role'] != 'user') {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': 'Continue.'}
        ]
      });
    }
    final body = jsonEncode({
      'systemInstruction': {
        'parts': [
          {'text': system}
        ]
      },
      'contents': contents,
      if (!thinking)
        'generationConfig': {
          'thinkingConfig': {'thinkingBudget': 0}
        },
    });

    String? lastError;
    for (final key in keys) {
      for (final model in models) {
        final name = model.startsWith('models/') ? model : 'models/$model';
        http.Response? r;
        try {
          r = await http
              .post(
                Uri.parse('https://generativelanguage.googleapis.com/v1beta/$name:generateContent'),
                headers: {'Content-Type': 'application/json', 'x-goog-api-key': key.trim()},
                body: body,
              )
              .timeout(const Duration(seconds: 120));
        } catch (e) {
          lastError = '$e';
          continue;
        }
        final res = r!;
        if (res.statusCode == 200) {
          final j = jsonDecode(res.body) as Map<String, dynamic>;
          final candidates = j['candidates'] as List? ?? const [];
          if (candidates.isEmpty) {
            lastError = 'Gemini returned no answer.';
            continue;
          }
          final parts = ((candidates.first as Map)['content'] as Map?)?['parts'] as List? ?? const [];
          return parts
              .whereType<Map>()
              .where((p) => p['thought'] != true)
              .map((p) => p['text']?.toString() ?? '')
              .join()
              .trim();
        }
        String msg = '';
        try {
          final e = jsonDecode(res.body);
          if (e is Map && e['error'] is Map) msg = (e['error']['message'] ?? '').toString();
        } catch (_) {}
        lastError = 'Gemini error ${res.statusCode}${msg.isEmpty ? '' : ': $msg'}';
        // Busy or out of quota: try the next model/key. Anything else: give up.
        if (res.statusCode == 429 || res.statusCode == 503 || res.statusCode == 500) continue;
        if (res.statusCode == 400 && !thinking && msg.toLowerCase().contains('thinking')) {
          // Some models can't turn thinking off; retry this model with thinking on.
          return complete(keys: [key], models: [model], thinking: true, system: system, turns: turns);
        }
        if (res.statusCode == 404) continue; // model gone: next model
        if (res.statusCode == 403 || res.statusCode == 401) break; // bad key: next key
        throw Exception(lastError);
      }
    }
    throw Exception(lastError ?? 'No Gemini API key set.');
  }
}
