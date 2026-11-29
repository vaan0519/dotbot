import 'dart:convert';

import 'package:http/http.dart' as http;

class AiTurn {
  final bool user;
  final String text;
  const AiTurn(this.user, this.text);
}

/// Gemini API with the user's own key (BYOK). Calls go straight from the
/// phone to Google; DotBot has no server.
class GeminiAi {
  static Future<String> complete({
    required String apiKey,
    required String model,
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

    final uri = Uri.parse('https://generativelanguage.googleapis.com/v1beta/models/${model.trim()}:generateContent');
    final res = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json', 'x-goog-api-key': apiKey.trim()},
          body: jsonEncode({
            'systemInstruction': {
              'parts': [
                {'text': system}
              ]
            },
            'contents': contents,
          }),
        )
        .timeout(const Duration(seconds: 120));

    final body = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode != 200) {
      final msg = (body['error'] is Map) ? (body['error']['message'] ?? '') : '';
      throw Exception('Gemini error ${res.statusCode}${msg.toString().isEmpty ? '' : ': $msg'}');
    }
    final candidates = body['candidates'] as List? ?? const [];
    if (candidates.isEmpty) throw Exception('Gemini returned no answer.');
    final parts = ((candidates.first as Map)['content'] as Map?)?['parts'] as List? ?? const [];
    final text = parts
        .whereType<Map>()
        .where((p) => p['thought'] != true)
        .map((p) => p['text']?.toString() ?? '')
        .join();
    return text.trim();
  }
}
