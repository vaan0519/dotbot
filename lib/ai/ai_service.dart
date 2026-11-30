import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart' show CancelToken, DownloadCancelledException, ModelType;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gemini_ai.dart';
import 'local_ai.dart';
import 'model_catalog.dart';

enum AiProvider { auto, local, gemini }

enum LocalState { none, downloading, ready, failed }

/// Picks the AI for each call: the on-device model, Gemini with the user's
/// keys, or "auto" (Gemini when a key is set, otherwise on-device).
class AiService extends ChangeNotifier {
  static const _secure = FlutterSecureStorage();

  AiProvider provider = AiProvider.auto;

  // ---- Gemini (BYOK, like ClipChop) ----
  List<String> geminiKeys = [];
  List<GeminiModel> geminiModels = List.of(GeminiModel.defaults);
  String? geminiModel;
  bool thinking = false;

  // ---- On-device (like LifePilot) ----
  DeviceCheck device = DeviceCheck.unknown;
  bool wifiOnly = true;
  LocalState localState = LocalState.none;
  String? localError;
  LocalModelInfo? downloading;
  int downloadPercent = 0;
  CancelToken? _cancel;
  bool importing = false;

  // the active on-device model
  String? readyId; // catalog id, or null for an imported file
  String? readyName;
  String? readyFile; // file name (what uninstall takes)
  String? readyPath; // imported file path
  int readyTokens = 2048;
  String readyType = 'gemmaIt';

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    provider = AiProvider.values.firstWhere((v) => v.name == p.getString('ai_provider'), orElse: () => AiProvider.auto);
    thinking = p.getBool('gemini_thinking') ?? false;
    wifiOnly = p.getBool('wifi_only') ?? true;
    geminiModel = p.getString('gemini_model');
    try {
      final models = jsonDecode(p.getString('gemini_models') ?? '[]') as List;
      final list = models.map((e) => GeminiModel.fromJson(Map<String, dynamic>.from(e))).toList();
      if (list.isNotEmpty) geminiModels = list;
    } catch (_) {}
    try {
      final raw = await _secure.read(key: 'gemini_keys');
      if (raw != null) geminiKeys = List<String>.from(jsonDecode(raw));
    } catch (_) {
      geminiKeys = [];
    }

    readyFile = p.getString('local_file');
    readyId = p.getString('local_id');
    readyName = p.getString('local_name');
    readyPath = p.getString('local_path');
    readyTokens = p.getInt('local_tokens') ?? 2048;
    readyType = p.getString('local_type') ?? 'gemmaIt';
    if (readyFile != null) localState = LocalState.ready;
    notifyListeners();

    device = await DeviceCheck.read();
    notifyListeners();

    // The plugin restores the active model at start; re-activate quietly in case it didn't (no re-download).
    if (localState == LocalState.ready) {
      try {
        final m = LocalModels.byId(readyId);
        if (m?.url != null) {
          await LocalAi.installFromNetwork(m!.url!, type: m.modelType);
        } else if (readyPath != null) {
          await LocalAi.installFromFile(readyPath!, type: _type(readyType));
        }
      } catch (e) {
        localError = 'The on-phone AI could not start: $e';
      }
      notifyListeners();
    }
  }

  Future<void> refreshDevice() async {
    device = await DeviceCheck.read();
    notifyListeners();
  }

  // ---------------- status ----------------

  bool get hasGemini => geminiKeys.isNotEmpty;
  bool get localReady => localState == LocalState.ready;

  bool get _useGemini => switch (provider) {
        AiProvider.gemini => hasGemini,
        AiProvider.local => false,
        AiProvider.auto => hasGemini,
      };

  bool get isReady => _useGemini || localReady;

  GeminiModel? get selectedGeminiModel {
    for (final m in geminiModels) {
      if (m.name == geminiModel) return m;
    }
    return geminiModels.isEmpty ? null : geminiModels.first;
  }

  String get activeLabel {
    if (_useGemini) return 'Gemini · ${selectedGeminiModel?.displayName ?? 'Flash'}';
    if (localReady) return 'On-device · ${readyName ?? 'model'}';
    return 'No AI set up';
  }

  Future<void> setProvider(AiProvider p) async {
    provider = p;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString('ai_provider', p.name);
  }

  // ---------------- Gemini ----------------

  /// Validates and adds a key. Returns an error message, or null when it worked.
  Future<String?> addGeminiKey(String key) async {
    key = key.trim();
    if (key.isEmpty) return 'Paste a key first.';
    if (geminiKeys.contains(key)) return null;
    final models = await GeminiAi.validateAndFetchModels(key);
    if (models == null || models.isEmpty) return 'Invalid API key or no supported models found.';
    geminiKeys.add(key);
    geminiModels = models;
    if (geminiModel == null || !models.any((m) => m.name == geminiModel)) geminiModel = models.first.name;
    await _saveGemini();
    notifyListeners();
    return null;
  }

  Future<void> removeGeminiKey(String key) async {
    geminiKeys.remove(key);
    await _saveGemini();
    notifyListeners();
  }

  Future<void> selectGeminiModel(String name) async {
    geminiModel = name;
    await _saveGemini();
    notifyListeners();
  }

  Future<void> setThinking(bool v) async {
    thinking = v;
    (await SharedPreferences.getInstance()).setBool('gemini_thinking', v);
    notifyListeners();
  }

  Future<void> _saveGemini() async {
    await _secure.write(key: 'gemini_keys', value: jsonEncode(geminiKeys));
    final p = await SharedPreferences.getInstance();
    await p.setString('gemini_models', jsonEncode(geminiModels.map((m) => m.toJson()).toList()));
    if (geminiModel != null) await p.setString('gemini_model', geminiModel!);
  }

  // ---------------- on-device ----------------

  Future<void> setWifiOnly(bool v) async {
    wifiOnly = v;
    (await SharedPreferences.getInstance()).setBool('wifi_only', v);
    notifyListeners();
  }

  Future<void> download(LocalModelInfo m) async {
    final url = m.url;
    if (url == null) {
      localError = '${m.name} isn\'t available for download yet. Use "Import a file".';
      notifyListeners();
      return;
    }
    if (downloading != null) return;
    if (wifiOnly) {
      final c = await Connectivity().checkConnectivity();
      if (!c.contains(ConnectivityResult.wifi) && !c.contains(ConnectivityResult.ethernet)) {
        localError = 'Waiting for Wi‑Fi. Connect to Wi‑Fi, or turn off "Download on Wi‑Fi only".';
        localState = LocalState.failed;
        notifyListeners();
        return;
      }
    }
    downloading = m;
    downloadPercent = 0;
    localError = null;
    localState = LocalState.downloading;
    _cancel = CancelToken();
    notifyListeners();
    try {
      await LocalAi.installFromNetwork(url, type: m.modelType, cancel: _cancel, onProgress: (p) {
        downloadPercent = p;
        notifyListeners();
      });
      await _activate(id: m.id, name: m.name, file: m.file, tokens: m.maxTokens, type: m.modelType.name);
    } on DownloadCancelledException {
      localState = readyFile == null ? LocalState.none : LocalState.ready;
    } catch (e) {
      final s = '$e';
      localError = (s.contains('401') || s.contains('403'))
          ? 'This model needs to be hosted by the app. Use "Import a file".'
          : 'Download failed. Check your connection and try again. ($s)';
      localState = LocalState.failed;
    } finally {
      downloading = null;
      _cancel = null;
      notifyListeners();
    }
  }

  void cancelDownload() => _cancel?.cancel('Cancelled by user');

  /// Copies in a ".litertlm" model file the user picked.
  Future<void> importFile(String path, String name) async {
    if (!name.toLowerCase().endsWith('.litertlm')) {
      localError = 'Please pick a ".litertlm" model file.';
      notifyListeners();
      return;
    }
    importing = true;
    localError = null;
    notifyListeners();
    try {
      final known = LocalModels.byFile(name);
      final type = known?.modelType ?? LocalModels.typeForFile(name);
      await LocalAi.installFromFile(path, type: type);
      await _activate(
        id: known?.id,
        name: known?.name ?? name.replaceAll(RegExp(r'\.litertlm$', caseSensitive: false), ''),
        file: name,
        tokens: known?.maxTokens ?? 2048,
        type: type.name,
        path: path,
      );
    } catch (e) {
      localError = 'Couldn\'t use that file: $e';
      localState = readyFile == null ? LocalState.failed : LocalState.ready;
    } finally {
      importing = false;
      notifyListeners();
    }
  }

  Future<void> deleteLocal() async {
    final f = readyFile;
    if (f != null) {
      try {
        await LocalAi.uninstall(f);
      } catch (e) {
        debugPrint('DotBot: uninstall: $e');
      }
    }
    final p = await SharedPreferences.getInstance();
    for (final k in ['local_file', 'local_id', 'local_name', 'local_path', 'local_tokens', 'local_type']) {
      await p.remove(k);
    }
    readyFile = readyId = readyName = readyPath = null;
    localState = LocalState.none;
    localError = null;
    await refreshDevice();
  }

  Future<void> _activate({
    String? id,
    required String name,
    required String file,
    required int tokens,
    required String type,
    String? path,
  }) async {
    readyId = id;
    readyName = name;
    readyFile = file;
    readyTokens = tokens;
    readyType = type;
    readyPath = path;
    localState = LocalState.ready;
    final p = await SharedPreferences.getInstance();
    if (id != null) {
      await p.setString('local_id', id);
    } else {
      await p.remove('local_id');
    }
    await p.setString('local_name', name);
    await p.setString('local_file', file);
    await p.setInt('local_tokens', tokens);
    await p.setString('local_type', type);
    if (path != null) {
      await p.setString('local_path', path);
    } else {
      await p.remove('local_path');
    }
    device = await DeviceCheck.read();
  }

  static ModelType _type(String name) =>
      ModelType.values.firstWhere((t) => t.name == name, orElse: () => ModelType.gemmaIt);

  // ---------------- calls ----------------

  /// One AI call. [turns] is the conversation so far, ending with the user's message.
  Future<String> complete({
    required String system,
    required List<AiTurn> turns,
    void Function(String partial)? onPartial,
  }) async {
    if (_useGemini) {
      final sel = selectedGeminiModel?.name;
      final models = <String>[if (sel != null) sel, ...geminiModels.map((m) => m.name).where((n) => n != sel).take(2)];
      final out = await GeminiAi.complete(
        keys: geminiKeys,
        models: models.isEmpty ? ['models/gemini-flash-latest'] : models,
        thinking: thinking,
        system: system,
        turns: turns,
      );
      onPartial?.call(out);
      return out;
    }
    if (!localReady) {
      throw Exception('No AI is set up yet. Open AI settings to download an on-device model or add a Gemini API key.');
    }
    // Small on-device context: keep the newest turns that fit (≈4 chars per token).
    final budget = (readyTokens * 0.6 * 4).round();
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
    return LocalAi.complete(prompt.toString(), maxTokens: readyTokens, onPartial: onPartial);
  }
}
