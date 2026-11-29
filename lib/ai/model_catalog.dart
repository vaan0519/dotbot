import 'package:flutter_edge_ai/flutter_edge_ai.dart';

/// On-device models DotBot can download. All are ungated `.litertlm` files that
/// run with the LiteRT-LM engine on Android and iOS.
class LocalModelInfo {
  final String id;
  final String name;
  final String url;
  final String sizeLabel;
  final ModelType modelType;
  final int maxTokens;
  final int minRamGb;
  final String blurb;

  const LocalModelInfo({
    required this.id,
    required this.name,
    required this.url,
    required this.sizeLabel,
    required this.modelType,
    required this.maxTokens,
    required this.minRamGb,
    required this.blurb,
  });
}

class LocalModels {
  static const all = <LocalModelInfo>[
    LocalModelInfo(
      id: 'gemma4-e2b',
      name: 'Gemma 4 E2B',
      url: 'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/main/gemma-4-E2B-it.litertlm',
      sizeLabel: '2.6 GB',
      modelType: ModelType.gemma4,
      maxTokens: 4096,
      minRamGb: 6,
      blurb: 'Best results and planning. For newer phones (6 GB+ RAM).',
    ),
    LocalModelInfo(
      id: 'qwen3-0.6b',
      name: 'Qwen3 0.6B',
      url: 'https://huggingface.co/litert-community/Qwen3-0.6B-int4/resolve/main/qwen3_0.6b_nothink_q4_block32_ekv1280.litertlm',
      sizeLabel: '≈ 0.5 GB',
      modelType: ModelType.qwen3,
      maxTokens: 1280,
      minRamGb: 3,
      blurb: 'Small and fast. Simple answers; weaker at planning.',
    ),
  ];

  static LocalModelInfo? byId(String? id) {
    for (final m in all) {
      if (m.id == id) return m;
    }
    return null;
  }
}
