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
  /// Checks a key and returns every text model it can use (Flash first), or null if the key is bad.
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
        if (!methods.contains('generateContent')) continue;
        if (['omni', 'live', 'tts', 'image', 'audio', 'embedding', 'aqa', 'veo', 'computer-use', 'robotics'].any(n.contains)) {
          continue;
        }
        out.add(GeminiModel(name, (m['displayName'] ?? name).toString(), m['thinking'] == true || !n.contains('1.5')));
      }
      // Flash "latest" first (fast, big free limits), then other "latest" aliases, Flash, the rest; newest first.
      int rank(String n) => n.contains('flash') && n.contains('latest')
          ? 0
          : n.contains('latest')
              ? 1
              : n.contains('flash')
                  ? 2
                  : 3;
      out.sort((a, b) {
        final r = rank(a.name) - rank(b.name);
        return r != 0 ? r : b.name.compareTo(a.name);
      });
      return out.isEmpty ? GeminiModel.defaults : out;
    } catch (_) {
      return null;
    }
  }

  /// Builds Gemini's `contents`: user/model turns that alternate and start and end
  /// with the user. Earlier assistant text before the first user turn (like a
  /// greeting) is moved into the system text, because Gemini rejects a
  /// conversation that starts with the model ("Request contains an invalid argument").
  static (String, List<Map<String, dynamic>>) _prepare(String system, List<AiTurn> turns) {
    final clean = turns.where((t) => t.text.trim().isNotEmpty && t.text.trim() != '…').toList();
    final lead = <String>[];
    while (clean.isNotEmpty && !clean.first.user) {
      lead.add(clean.removeAt(0).text.trim());
    }
    final sys = lead.isEmpty ? system : '$system\n\nEarlier you said:\n${lead.join('\n')}';
    final contents = <Map<String, dynamic>>[];
    for (final t in clean) {
      final role = t.user ? 'user' : 'model';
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
    if (contents.isEmpty || contents.last['role'] != 'user') {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': 'Continue.'}
        ]
      });
    }
    return (sys, contents);
  }

  /// Request body. [variant] 0 = normal; 1 = no thinking setting; 2 = no system
  /// field (system text goes into the first user turn) — older/other models.
  static String _body(String system, List<Map<String, dynamic>> contents, {required bool thinking, required int variant}) {
    final c = [for (final m in contents) {'role': m['role'], 'parts': List.of(m['parts'] as List)}];
    if (variant >= 2 && system.trim().isNotEmpty) {
      (c.first['parts'] as List).insert(0, {'text': system});
    }
    return jsonEncode({
      if (variant < 2 && system.trim().isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': system}
          ]
        },
      'contents': c,
      if (!thinking && variant == 0)
        'generationConfig': {
          'thinkingConfig': {'thinkingBudget': 0}
        },
    });
  }

  static Future<String> complete({
    required List<String> keys,
    required List<String> models,
    required bool thinking,
    required String system,
    required List<AiTurn> turns,
  }) async {
    final (sys, contents) = _prepare(system, turns);
    String? lastError;
    for (final key in keys) {
      for (final model in models) {
        final name = model.startsWith('models/') ? model : 'models/$model';
        // Thinking can only be switched off on 2.5 models; skip that setting for others.
        var variant = (!thinking && name.contains('2.5')) ? 0 : 1;
        var nextModel = false;
        while (!nextModel && variant <= 2) {
          http.Response res;
          try {
            res = await http
                .post(
                  Uri.parse('https://generativelanguage.googleapis.com/v1beta/$name:generateContent?key=${key.trim()}'),
                  headers: {'Content-Type': 'application/json'},
                  body: _body(sys, contents, thinking: thinking, variant: variant),
                )
                .timeout(const Duration(seconds: 120));
          } catch (e) {
            lastError = 'Could not reach Gemini. Check your internet connection.';
            nextModel = true;
            continue;
          }
          if (res.statusCode == 200) {
            final j = jsonDecode(res.body) as Map<String, dynamic>;
            final candidates = j['candidates'] as List? ?? const [];
            if (candidates.isEmpty) {
              final why = (j['promptFeedback'] as Map?)?['blockReason'];
              lastError = why == null ? 'Gemini returned no answer.' : 'Gemini declined this ($why).';
              nextModel = true;
              continue;
            }
            final parts = ((candidates.first as Map)['content'] as Map?)?['parts'] as List? ?? const [];
            final text = parts
                .whereType<Map>()
                .where((p) => p['thought'] != true)
                .map((p) => p['text']?.toString() ?? '')
                .join()
                .trim();
            if (text.isNotEmpty) return text;
            lastError = 'Gemini returned an empty answer.';
            nextModel = true;
            continue;
          }
          String msg = '';
          try {
            final e = jsonDecode(res.body);
            if (e is Map && e['error'] is Map) msg = (e['error']['message'] ?? '').toString();
          } catch (_) {}
          lastError = 'Gemini error ${res.statusCode}${msg.isEmpty ? '' : ': $msg'}';
          if (res.statusCode == 400) {
            // "Invalid argument": try a simpler request on the same model, then the next model.
            variant++;
            if (variant > 2) nextModel = true;
            continue;
          }
          if (res.statusCode == 401 || res.statusCode == 403) break; // bad key: next key
          nextModel = true; // 404 / 429 / 5xx: next model
        }
        if (lastError != null && (lastError.contains(' 401') || lastError.contains(' 403'))) break;
      }
    }
    throw Exception(lastError ?? 'No Gemini API key set.');
  }
}
