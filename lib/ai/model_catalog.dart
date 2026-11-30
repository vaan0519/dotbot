import 'package:flutter/services.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

/// Models DotBot can run on the phone (LiteRT-LM, ".litertlm" files), as in LifePilot.
///
/// Gemma 3n and Gemma 3 need the Gemma licence accepted on Hugging Face, so the
/// app can't download them from there for users. Host the files yourself (the
/// Gemma terms allow redistribution if you pass the terms on) and set
/// [modelHost]. Until then those models can still be added with "Import a file".
const String modelHost = '';

class LocalModelInfo {
  final String id;
  final String name;
  final String file;
  final int sizeBytes;
  final ModelType modelType;

  /// Total tokens (prompt + answer) the model runs with.
  final int maxTokens;
  final int minRamGb;
  final String blurb;
  final String? directUrl;

  const LocalModelInfo({
    required this.id,
    required this.name,
    required this.file,
    required this.sizeBytes,
    required this.modelType,
    required this.maxTokens,
    required this.minRamGb,
    required this.blurb,
    this.directUrl,
  });

  String get sizeLabel => sizeBytes >= 1000000000
      ? '${(sizeBytes / 1e9).toStringAsFixed(1)} GB'
      : '${(sizeBytes / 1e6).round()} MB';

  String? get url => directUrl ?? (modelHost.isEmpty ? null : '${modelHost.replaceAll(RegExp(r'/+$'), '')}/$file');
}

class LocalModels {
  static const all = <LocalModelInfo>[
    LocalModelInfo(
      id: 'gemma4-e2b',
      name: 'Gemma 4 E2B',
      file: 'gemma-4-E2B-it.litertlm',
      sizeBytes: 2590000000,
      modelType: ModelType.gemma4,
      maxTokens: 4096,
      minRamGb: 6,
      blurb: 'Best results and planning. For newer phones (6 GB+ RAM).',
      directUrl: 'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm',
    ),
    LocalModelInfo(
      id: 'gemma3n-e2b',
      name: 'Gemma 3n E2B',
      file: 'gemma-3n-E2B-it-int4.litertlm',
      sizeBytes: 3660000000,
      modelType: ModelType.gemmaIt,
      maxTokens: 4096,
      minRamGb: 6,
      blurb: 'Strong all-rounder. For newer phones (6 GB+ RAM).',
    ),
    LocalModelInfo(
      id: 'qwen3-1.7b',
      name: 'Qwen3 1.7B',
      file: 'Qwen3_1.7B.litertlm',
      sizeBytes: 1800000000,
      modelType: ModelType.qwen3,
      maxTokens: 2048,
      minRamGb: 4,
      blurb: 'Good balance. Open licence.',
      directUrl: 'https://huggingface.co/litert-community/Qwen3-1.7B/resolve/main/Qwen3_1.7B.litertlm',
    ),
    LocalModelInfo(
      id: 'gemma3-1b',
      name: 'Gemma 3 1B',
      file: 'Gemma3-1B-IT_multi-prefill-seq_q4_ekv4096.litertlm',
      sizeBytes: 584000000,
      modelType: ModelType.gemmaIt,
      maxTokens: 4096,
      minRamGb: 3,
      blurb: 'Small and fast. Simpler answers.',
    ),
    LocalModelInfo(
      id: 'qwen3-0.6b',
      name: 'Qwen3 0.6B',
      file: 'qwen3_0.6b_nothink_q4_block32_ekv1280.litertlm',
      sizeBytes: 470000000,
      modelType: ModelType.qwen3,
      maxTokens: 1280,
      minRamGb: 3,
      blurb: 'Smallest and fastest. Weak at planning.',
      directUrl:
          'https://huggingface.co/litert-community/Qwen3-0.6B-int4/resolve/main/qwen3_0.6b_nothink_q4_block32_ekv1280.litertlm',
    ),
  ];

  static LocalModelInfo? byId(String? id) {
    for (final m in all) {
      if (m.id == id) return m;
    }
    return null;
  }

  static LocalModelInfo? byFile(String? file) {
    for (final m in all) {
      if (m.file == file) return m;
    }
    return null;
  }

  /// Best guess at the model family of an imported file.
  static ModelType typeForFile(String name) {
    final n = name.toLowerCase();
    if (n.contains('gemma-4') || n.contains('gemma4')) return ModelType.gemma4;
    if (n.contains('qwen3')) return ModelType.qwen3;
    if (n.contains('qwen')) return ModelType.qwen;
    return ModelType.gemmaIt;
  }
}

/// What the phone can handle.
class DeviceCheck {
  final double ramGb;
  final double freeGb;
  const DeviceCheck(this.ramGb, this.freeGb);

  static const unknown = DeviceCheck(0, 0);
  bool get known => ramGb > 0;

  bool fits(LocalModelInfo m) => !known || (ramGb + 0.3 >= m.minRamGb && freeGb * 1e9 > m.sizeBytes * 1.1);

  LocalModelInfo? recommended() {
    final ok = LocalModels.all.where((m) => m.url != null && fits(m)).toList()
      ..sort((a, b) => b.minRamGb.compareTo(a.minRamGb));
    return ok.isEmpty ? null : ok.first;
  }

  static const _ch = MethodChannel('dotbot/device');

  static Future<DeviceCheck> read() async {
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>('info');
      final ram = (r?['ram'] as num?)?.toDouble() ?? 0;
      final free = (r?['free'] as num?)?.toDouble() ?? 0;
      return DeviceCheck(ram / 1e9, free / 1e9);
    } catch (_) {
      return unknown;
    }
  }
}
