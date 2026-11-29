import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini_ai.dart';
import 'local_ai.dart';
import 'model_catalog.dart';

enum AiProvider { auto, local, gemini }

/// Picks the AI for each call: the on-device model, Gemini with the user's
/// key, or "auto" (Gemini when a key is set, otherwise on-device).
class AiService extends ChangeNotifier {
  static const _secure = FlutterSecureStorage();

  AiProvider provider = AiProvider.auto;
  String geminiKey = '';
  String geminiModel = 'gemini-flash-latest';

  String? localModelId;
  final Set<String> installed = {};
  String? downloadingId;
  double downloadPercent = 0;
  String? localError;
  bool localReady = false;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    provider = AiProvider.values.firstWhere((v) => v.name == p.getString('ai_provider'), orElse: () => AiProvider.auto);
    geminiModel = p.getString('gemini_model') ?? geminiModel;
    localModelId = p.getString('local_model');
    installed.addAll(p.getStringList('installed_models') ?? const []);
    try {
      geminiKey = await _secure.read(key: 'gemini_key') ?? '';
    } catch (_) {
      geminiKey = '';
    }
    notifyListeners();
    // Re-activate the chosen on-device model (no download if it's already there).
    final m = LocalModels.byId(localModelId);
    if (m != null && installed.contains(m.id)) {
      try {
        await LocalAi.install(m);
        localReady = true;
      } catch (e) {
        localError = 'Could not load ${m.name}: $e';
      }
      notifyListeners();
    }
  }

  bool get hasGemini => geminiKey.trim().isNotEmpty;
  LocalModelInfo? get localModel => LocalModels.byId(localModelId);

  /// What will actually answer, given the settings.
  String get activeLabel {
    if (_useGemini) return 'Gemini · $geminiModel';
    if (localReady && localModel != null) return 'On-device · ${localModel!.name}';
    return 'No AI set up';
  }

  bool get isReady => _useGemini || (localReady && localModel != null);

  bool get _useGemini => switch (provider) {
        AiProvider.gemini => hasGemini,
        AiProvider.local => false,
        AiProvider.auto => hasGemini,
      };

  Future<void> setProvider(AiProvider p) async {
    provider = p;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString('ai_provider', p.name);
  }

  Future<void> setGemini({String? key, String? model}) async {
    if (key != null) {
      geminiKey = key.trim();
      if (geminiKey.isEmpty) {
        await _secure.delete(key: 'gemini_key');
      } else {
        await _secure.write(key: 'gemini_key', value: geminiKey);
      }
    }
    if (model != null && model.trim().isNotEmpty) {
      geminiModel = model.trim();
      (await SharedPreferences.getInstance()).setString('gemini_model', geminiModel);
    }
    notifyListeners();
  }

  Future<void> downloadLocal(LocalModelInfo m) async {
    if (downloadingId != null) return;
    downloadingId = m.id;
    downloadPercent = 0;
    localError = null;
    notifyListeners();
    try {
      await LocalAi.install(m, onProgress: (p) {
        downloadPercent = p;
        notifyListeners();
      });
      installed.add(m.id);
      localModelId = m.id;
      localReady = true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('installed_models', installed.toList());
      await prefs.setString('local_model', m.id);
    } catch (e) {
      localError = 'Download failed: $e';
    } finally {
      downloadingId = null;
      notifyListeners();
    }
  }

  Future<void> useLocal(LocalModelInfo m) async {
    if (!installed.contains(m.id)) return downloadLocal(m);
    localError = null;
    try {
      await LocalAi.install(m);
      localModelId = m.id;
      localReady = true;
      (await SharedPreferences.getInstance()).setString('local_model', m.id);
    } catch (e) {
      localError = 'Could not load ${m.name}: $e';
    }
    notifyListeners();
  }

  /// One AI call. [turns] is the conversation so far, ending with the user's message.
  Future<String> complete({
    required String system,
    required List<AiTurn> turns,
    void Function(String partial)? onPartial,
  }) async {
    if (_useGemini) {
      final out = await GeminiAi.complete(apiKey: geminiKey, model: geminiModel, system: system, turns: turns);
      onPartial?.call(out);
      return out;
    }
    final m = localModel;
    if (m == null || !localReady) {
      throw Exception('No AI is set up yet. Open Settings to download an on-device model or add a Gemini API key.');
    }
    // Small on-device context: keep the newest turns that fit (≈4 chars per token).
    final budget = (m.maxTokens * 0.6 * 4).round();
    final sys = system.length > budget ~/ 3 ? system.substring(0, budget ~/ 3) : system;
    final kept = <AiTurn>[];
    var used = sys.length;
    for (final t in turns.reversed) {
      var text = t.text;
      if (used + text.length > budget) {
        if (kept.isEmpty) {
          final room = budget - used;
          final cut = room < 200 ? 200 : room;
          if (cut < text.length) text = text.substring(text.length - cut);
        } else {
          break;
        }
      }
      kept.insert(0, AiTurn(t.user, text));
      used += text.length;
    }
    final prompt = StringBuffer()
      ..writeln(sys)
      ..writeln();
    for (final t in kept) {
      prompt.writeln('${t.user ? 'User' : 'Assistant'}: ${t.text}');
    }
    prompt.write('Assistant:');
    return LocalAi.complete(prompt.toString(), maxTokens: m.maxTokens, onPartial: onPartial);
  }
}
