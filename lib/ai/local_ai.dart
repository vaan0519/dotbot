import 'dart:async';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

import 'model_catalog.dart';

/// Thin wrapper around flutter_edge_ai (formerly flutter_gemma).
class LocalAi {
  static bool _initialized = false;
  static Future<void>? _lock;

  static Future<void> init() async {
    if (_initialized) return;
    await FlutterEdgeAi.initialize(inferenceEngines: const [LiteRtLmEngine()]);
    _initialized = true;
  }

  /// Downloads (or, if already on the phone, just activates) a model.
  static Future<void> install(LocalModelInfo m, {void Function(double percent)? onProgress}) async {
    await init();
    await FlutterEdgeAi.installModel(modelType: m.modelType, fileType: ModelFileType.litertlm)
        .fromNetwork(m.url)
        .withProgress((progress) => onProgress?.call((progress as num).toDouble()))
        .install();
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
          onPartial?.call(buf.toString());
        }
        return buf.toString().trim();
      } finally {
        await session.close();
      }
    } finally {
      _lock = null;
      done.complete();
    }
  }
}
