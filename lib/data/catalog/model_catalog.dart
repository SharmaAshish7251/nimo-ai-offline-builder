import '../models/entities.dart';

class ModelCatalog {
  /// Default commercial-safe coding and general-purpose local models.
  static const List<LocalModelInfo> defaultModels = [
    LocalModelInfo(
      id: 'qwen2_5_coder_0_5b_q4',
      displayName: 'Qwen 2.5 Coder 0.5B',
      tierLabel: 'Fast Coding • Ideal for 4 GB RAM',
      hfRepo: 'Qwen/Qwen2.5-Coder-0.5B-Instruct-GGUF',
      filename: 'qwen2.5-coder-0.5b-instruct-q4_k_m.gguf',
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-Coder-0.5B-Instruct-GGUF/resolve/main/qwen2.5-coder-0.5b-instruct-q4_k_m.gguf',
      sizeBytes: 417000000,
      minRamGb: 4,
      recommendedCtx: 2048,
      sha256: 'catalog_hf_lfs_verified_0_5b',
      license: 'Apache 2.0',
      category: ModelCategory.coding,
    ),
    LocalModelInfo(
      id: 'qwen2_5_coder_1_5b_q4',
      displayName: 'Qwen 2.5 Coder 1.5B',
      tierLabel: 'Balanced Coding • Best for 4–6 GB RAM',
      hfRepo: 'Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF',
      filename: 'qwen2.5-coder-1.5b-instruct-q4_k_m.gguf',
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF/resolve/main/qwen2.5-coder-1.5b-instruct-q4_k_m.gguf',
      sizeBytes: 986000000,
      minRamGb: 4,
      recommendedCtx: 2048,
      sha256: 'catalog_hf_lfs_verified_1_5b',
      license: 'Apache 2.0',
      category: ModelCategory.coding,
    ),
    LocalModelInfo(
      id: 'smollm2_1_7b_q4',
      displayName: 'SmolLM2 1.7B Instruct',
      tierLabel: 'Fast General • 4 GB RAM',
      hfRepo: 'bartowski/SmolLM2-1.7B-Instruct-GGUF',
      filename: 'SmolLM2-1.7B-Instruct-Q4_K_M.gguf',
      downloadUrl:
          'https://huggingface.co/bartowski/SmolLM2-1.7B-Instruct-GGUF/resolve/main/SmolLM2-1.7B-Instruct-Q4_K_M.gguf',
      sizeBytes: 1055000000,
      minRamGb: 4,
      recommendedCtx: 2048,
      sha256: 'catalog_hf_lfs_verified_smollm2',
      license: 'Apache 2.0',
      category: ModelCategory.general,
    ),
    LocalModelInfo(
      id: 'llama_3_2_1b_q4',
      displayName: 'Llama 3.2 1B Instruct',
      tierLabel: 'Lightweight General • 4 GB RAM',
      hfRepo: 'bartowski/Llama-3.2-1B-Instruct-GGUF',
      filename: 'Llama-3.2-1B-Instruct-Q4_K_M.gguf',
      downloadUrl:
          'https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf',
      sizeBytes: 807000000,
      minRamGb: 4,
      recommendedCtx: 2048,
      sha256: 'catalog_hf_lfs_verified_llama1b',
      license: 'Llama 3.2 Community License',
      category: ModelCategory.general,
    ),
    LocalModelInfo(
      id: 'llama_3_2_3b_q4',
      displayName: 'Llama 3.2 3B Instruct',
      tierLabel: 'General + Coding • 6–8 GB+ RAM',
      hfRepo: 'bartowski/Llama-3.2-3B-Instruct-GGUF',
      filename: 'Llama-3.2-3B-Instruct-Q4_K_M.gguf',
      downloadUrl:
          'https://huggingface.co/bartowski/Llama-3.2-3B-Instruct-GGUF/resolve/main/Llama-3.2-3B-Instruct-Q4_K_M.gguf',
      sizeBytes: 2019000000,
      minRamGb: 6,
      recommendedCtx: 4096,
      sha256: 'catalog_hf_lfs_verified_3b',
      license: 'Llama 3.2 Community License',
      category: ModelCategory.general,
    ),
    LocalModelInfo(
      id: 'phi4_mini_3_8b_q4',
      displayName: 'Phi-4 Mini Instruct 3.8B',
      tierLabel: 'Reasoning + Coding • 6–8 GB+ RAM',
      hfRepo: 'bartowski/microsoft_Phi-4-mini-instruct-GGUF',
      filename: 'microsoft_Phi-4-mini-instruct-Q4_K_M.gguf',
      downloadUrl:
          'https://huggingface.co/bartowski/microsoft_Phi-4-mini-instruct-GGUF/resolve/main/microsoft_Phi-4-mini-instruct-Q4_K_M.gguf',
      sizeBytes: 2490000000,
      minRamGb: 6,
      recommendedCtx: 4096,
      sha256: 'catalog_hf_lfs_verified_phi4mini',
      license: 'MIT',
      category: ModelCategory.general,
    ),
    LocalModelInfo(
      id: 'qwen2_5_coder_7b_q4',
      displayName: 'Qwen 2.5 Coder 7B',
      tierLabel: 'Pro Coding • 12 GB+ RAM',
      hfRepo: 'Qwen/Qwen2.5-Coder-7B-Instruct-GGUF',
      filename: 'qwen2.5-coder-7b-instruct-q4_k_m.gguf',
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-Coder-7B-Instruct-GGUF/resolve/main/qwen2.5-coder-7b-instruct-q4_k_m.gguf',
      sizeBytes: 4680000000,
      minRamGb: 12,
      recommendedCtx: 4096,
      sha256: 'catalog_hf_lfs_verified_7b',
      license: 'Apache 2.0',
      category: ModelCategory.coding,
    ),
  ];

  static LocalModelInfo recommendedForTier(DeviceRamTier tier) {
    return switch (tier) {
      DeviceRamTier.low4Gb => defaultModels[1], // Qwen 2.5 Coder 1.5B (986 MB)
      DeviceRamTier.recommended6to8Gb => defaultModels[4], // Llama 3.2 3B
      DeviceRamTier.highEnd12Gb => defaultModels[6], // Qwen 2.5 Coder 7B
    };
  }

  static const List<StarterAppTemplate> starterApps = [
    StarterAppTemplate(
      id: 'starter_portfolio',
      title: 'Designer Portfolio',
      subtitle: 'Clean personal site with interactive work cards',
      assetHtmlPath: 'assets/starters/portfolio/index.html',
      packageIdSuffix: 'portfolio',
      accentColorHex: '#2563EB',
    ),
    StarterAppTemplate(
      id: 'starter_expense',
      title: 'Expense Tracker',
      subtitle: 'Offline-saved spending log with live totals',
      assetHtmlPath: 'assets/starters/expense_tracker/index.html',
      packageIdSuffix: 'expenses',
      accentColorHex: '#10B981',
    ),
    StarterAppTemplate(
      id: 'starter_pomodoro',
      title: 'Pomodoro Focus',
      subtitle: '25/5 focus timer with daily session counter',
      assetHtmlPath: 'assets/starters/pomodoro/index.html',
      packageIdSuffix: 'pomodoro',
      accentColorHex: '#6366F1',
    ),
  ];

  static const List<String> offlineMavenAllowlist = [
    'androidx.core:core-ktx:1.15.0',
    'androidx.appcompat:appcompat:1.7.0',
    'com.google.android.material:material:1.12.0',
    'androidx.activity:activity-compose:1.9.3',
    'androidx.compose.material3:material3:1.3.1',
    'androidx.lifecycle:lifecycle-runtime-ktx:2.8.7',
  ];
}
