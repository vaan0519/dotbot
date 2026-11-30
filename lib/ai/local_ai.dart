import 'dart:async';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

/// Thin wrapper around flutter_edge_ai (formerly flutter_gemma), LiteRT-LM engine.
class LocalAi {
  static bool _initialized = false;
  static Future<void>? _lock;

  static Future<void> init() async {
    if (_initialized) return;
    await FlutterEdgeAi.initialize(inferenceEngines: const [LiteRtLmEngine()]);
    _initialized = true;
  }

  /// Downloads a model (or, if it's already on the phone, just makes it active).
  /// Android shows a notification while downloading, so big files can finish in the background.
  static Future<void> installFromNetwork(
    String url, {
    required ModelType type,
    void Function(int percent)? onProgress,
    CancelToken? cancel,
  }) async {
    await init();
    var b = FlutterEdgeAi.installModel(modelType: type, fileType: ModelFileType.litertlm)
        .fromNetwork(url, foreground: true)
        .withProgress((p) => onProgress?.call(p));
    if (cancel != null) b = b.withCancelToken(cancel);
    await b.install();
  }

  /// Uses a model file the user picked (e.g. downloaded on a computer).
  static Future<void> installFromFile(String path, {required ModelType type}) async {
    await init();
    await FlutterEdgeAi.installModel(modelType: type, fileType: ModelFileType.litertlm).fromFile(path).install();
  }

  static Future<void> uninstall(String fileName) async {
    await init();
    await FlutterEdgeAi.uninstallModel(fileName);
  }

  /// One stateless completion. Calls are queued: the phone runs one at a time.
  static Future<String> complete(String prompt, {required int maxTokens, void Function(String partial)? onPartial}) async {
    while (_lock != null) {
      await _lock;
    }
    final done = Completer<void>();
    _lock = done.future;
    try {
      await init();
      final model = await FlutterEdgeAi.getActiveModel(maxTokens: maxTokens);
      final session = await model.createSession();
      try {
        await session.addQueryChunk(Message.text(text: prompt, isUser: true));
        final buf = StringBuffer();
        await for (final token in session.getResponseAsync()) {
          buf.write(token);
          onPartial?.call(stripThinking(buf.toString()));
        }
        return stripThinking(buf.toString()).trim();
      } finally {
        await session.close();
      }
    } finally {
      _lock = null;
      done.complete();
    }
  }

  /// Qwen3 "thinking" files write <think>…</think> before the answer.
  static String stripThinking(String s) {
    var out = s.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '');
    final open = out.indexOf('<think>');
    if (open >= 0) out = out.substring(0, open);
    return out;
  }
}
