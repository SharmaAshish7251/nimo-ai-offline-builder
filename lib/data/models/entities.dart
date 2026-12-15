enum ProjectType { web, androidNative, flutter, chatOnly }

enum MessageStatus { streaming, complete, stopped, error }

enum BuildTargetFormat { apk, aab, zip, github, vercel }

enum DeviceRamTier { low4Gb, recommended6to8Gb, highEnd12Gb }

class Project {
  const Project({
    required this.id,
    required this.name,
    required this.type,
    required this.framework,
    required this.packageId,
    required this.rootPath,
    required this.createdAt,
    required this.updatedAt,
    this.githubRepo,
    this.vercelProjectId,
    this.isPinned = false,
    this.memorySummary = '',
  });

  final String id;
  final String name;
  final ProjectType type;
  final String framework;
  final String packageId;
  final String rootPath;
  final String? githubRepo;
  final String? vercelProjectId;
  final bool isPinned;
  final String memorySummary;
  final DateTime createdAt;
  final DateTime updatedAt;

  Project copyWith({
    String? name,
    ProjectType? type,
    String? framework,
    String? packageId,
    String? githubRepo,
    String? vercelProjectId,
    bool? isPinned,
    String? memorySummary,
    DateTime? updatedAt,
  }) {
    return Project(
      id: id,
      name: name ?? this.name,
      type: type ?? this.type,
      framework: framework ?? this.framework,
      packageId: packageId ?? this.packageId,
      rootPath: rootPath,
      githubRepo: githubRepo ?? this.githubRepo,
      vercelProjectId: vercelProjectId ?? this.vercelProjectId,
      isPinned: isPinned ?? this.isPinned,
      memorySummary: memorySummary ?? this.memorySummary,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

enum MemoryScope { global, project }

class MemoryFact {
  const MemoryFact({
    required this.id,
    required this.scope,
    required this.fact,
    required this.createdAt,
    required this.updatedAt,
    this.projectId,
    this.source = 'auto',
  });

  final String id;
  final MemoryScope scope;
  final String? projectId;
  final String fact;
  final String source; // 'auto' | 'user'
  final DateTime createdAt;
  final DateTime updatedAt;

  MemoryFact copyWith({
    MemoryScope? scope,
    String? projectId,
    String? fact,
    String? source,
    DateTime? updatedAt,
  }) {
    return MemoryFact(
      id: id,
      scope: scope ?? this.scope,
      projectId: projectId ?? this.projectId,
      fact: fact ?? this.fact,
      source: source ?? this.source,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.projectId,
    required this.role,
    required this.content,
    required this.status,
    required this.createdAt,
    this.lastAckedSeq = 0,
    this.writtenFiles = const [],
    this.followUpChips = const [],
    this.responseTimeMs,
    this.firstTokenMs,
    this.tokenCount,
  });

  final String id;
  final String projectId;
  final String role; // 'user' | 'assistant' | 'system'
  final String content;
  final int lastAckedSeq;
  final MessageStatus status;
  final DateTime createdAt;
  final List<String> writtenFiles;
  final List<String> followUpChips;
  final int? responseTimeMs;
  final int? firstTokenMs;
  final int? tokenCount;

  ChatMessage copyWith({
    String? content,
    int? lastAckedSeq,
    MessageStatus? status,
    List<String>? writtenFiles,
    List<String>? followUpChips,
    int? responseTimeMs,
    int? firstTokenMs,
    int? tokenCount,
  }) {
    return ChatMessage(
      id: id,
      projectId: projectId,
      role: role,
      content: content ?? this.content,
      lastAckedSeq: lastAckedSeq ?? this.lastAckedSeq,
      status: status ?? this.status,
      createdAt: createdAt,
      writtenFiles: writtenFiles ?? this.writtenFiles,
      followUpChips: followUpChips ?? this.followUpChips,
      responseTimeMs: responseTimeMs ?? this.responseTimeMs,
      firstTokenMs: firstTokenMs ?? this.firstTokenMs,
      tokenCount: tokenCount ?? this.tokenCount,
    );
  }
}

class FileCheckpoint {
  const FileCheckpoint({
    required this.id,
    required this.projectId,
    required this.messageId,
    required this.filePath,
    required this.previousContent,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String messageId;
  final String filePath;
  final String? previousContent; // null means file did not exist before edit
  final DateTime createdAt;
}

enum CustomAiProtocol { openAiCompatible, gemini, anthropic }

class CustomAiProvider {
  const CustomAiProvider({
    required this.id,
    required this.label,
    required this.protocol,
    required this.baseUrl,
    required this.modelId,
    required this.createdAt,
    this.isActive = false,
    this.lastTestedOk = false,
  });

  final String id;
  final String label;
  final CustomAiProtocol protocol;
  final String baseUrl;
  final String modelId;
  final bool isActive;
  final bool lastTestedOk;
  final DateTime createdAt;

  bool get isLocalNetworkEndpoint {
    final uri = Uri.tryParse(baseUrl);
    final host = uri?.host.toLowerCase() ?? '';
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.');
  }

  CustomAiProvider copyWith({
    String? label,
    CustomAiProtocol? protocol,
    String? baseUrl,
    String? modelId,
    bool? isActive,
    bool? lastTestedOk,
  }) {
    return CustomAiProvider(
      id: id,
      label: label ?? this.label,
      protocol: protocol ?? this.protocol,
      baseUrl: baseUrl ?? this.baseUrl,
      modelId: modelId ?? this.modelId,
      isActive: isActive ?? this.isActive,
      lastTestedOk: lastTestedOk ?? this.lastTestedOk,
      createdAt: createdAt,
    );
  }
}

enum ModelCategory { coding, general }

class LocalModelInfo {
  const LocalModelInfo({
    required this.id,
    required this.displayName,
    required this.tierLabel,
    required this.hfRepo,
    required this.filename,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.minRamGb,
    required this.recommendedCtx,
    required this.sha256,
    required this.license,
    this.category = ModelCategory.coding,
    this.localPath,
    this.isVerified = true,
    this.isActive = false,
    this.downloadProgress = 0.0,
    this.isDownloading = false,
    this.isPaused = false,
  });

  final String id;
  final String displayName;
  final String tierLabel; // Fast | Balanced | Pro
  final String hfRepo;
  final String filename;
  final String downloadUrl;
  final int sizeBytes;
  final int minRamGb;
  final int recommendedCtx;
  final String sha256;
  final String license;
  final ModelCategory category;
  final String? localPath;
  final bool isVerified;
  final bool isActive;
  final double downloadProgress;
  final bool isDownloading;
  final bool isPaused;

  bool get isDownloaded => localPath != null && localPath!.isNotEmpty;

  String get sizeReadable {
    final gb = sizeBytes / (1024 * 1024 * 1024);
    if (gb >= 1.0) return '${gb.toStringAsFixed(2)} GB';
    final mb = sizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(0)} MB';
  }

  LocalModelInfo copyWith({
    String? localPath,
    bool? isVerified,
    bool? isActive,
    double? downloadProgress,
    bool? isDownloading,
    bool? isPaused,
  }) {
    return LocalModelInfo(
      id: id,
      displayName: displayName,
      tierLabel: tierLabel,
      hfRepo: hfRepo,
      filename: filename,
      downloadUrl: downloadUrl,
      sizeBytes: sizeBytes,
      minRamGb: minRamGb,
      recommendedCtx: recommendedCtx,
      sha256: sha256,
      license: license,
      category: category,
      localPath: localPath ?? this.localPath,
      isVerified: isVerified ?? this.isVerified,
      isActive: isActive ?? this.isActive,
      downloadProgress: downloadProgress ?? this.downloadProgress,
      isDownloading: isDownloading ?? this.isDownloading,
      isPaused: isPaused ?? this.isPaused,
    );
  }
}

class BuildRecord {
  const BuildRecord({
    required this.id,
    required this.projectId,
    required this.projectName,
    required this.format,
    required this.pathUsed,
    required this.status,
    required this.outputPathOrUrl,
    required this.logSummary,
    required this.createdAt,
  });

  final String id;
  final String projectId;
  final String projectName;
  final BuildTargetFormat format;
  final String pathUsed;
  final String status; // 'success' | 'failed'
  final String outputPathOrUrl;
  final String logSummary;
  final DateTime createdAt;
}

class NotificationInboxItem {
  const NotificationInboxItem({
    required this.id,
    required this.title,
    required this.body,
    required this.receivedAt,
    this.deepLink,
    this.isRead = false,
  });

  final String id;
  final String title;
  final String body;
  final String? deepLink;
  final DateTime receivedAt;
  final bool isRead;
}

class DeviceProfile {
  const DeviceProfile({
    required this.totalRamMb,
    required this.availableRamMb,
    required this.freeStorageMb,
    required this.performanceCores,
    required this.recommendedThreads,
    required this.recommendedCtx,
    required this.tier,
    required this.benchmarkDone,
  });

  final int totalRamMb;
  final int availableRamMb;
  final int freeStorageMb;
  final int performanceCores;
  final int recommendedThreads;
  final int recommendedCtx;
  final DeviceRamTier tier;
  final bool benchmarkDone;

  factory DeviceProfile.fallback4Gb() => const DeviceProfile(
    totalRamMb: 4096,
    availableRamMb: 1900,
    freeStorageMb: 8192,
    performanceCores: 4,
    recommendedThreads: 4,
    recommendedCtx: 2048,
    tier: DeviceRamTier.low4Gb,
    benchmarkDone: false,
  );
}

class StarterAppTemplate {
  const StarterAppTemplate({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.assetHtmlPath,
    required this.packageIdSuffix,
    required this.accentColorHex,
  });

  final String id;
  final String title;
  final String subtitle;
  final String assetHtmlPath;
  final String packageIdSuffix;
  final String accentColorHex;
}

enum SkillModeScope { chat, builder, both }

enum SkillActivation { auto, always, manual }

enum SkillSource { builtin, custom, imported }

class AiSkill {
  const AiSkill({
    required this.id,
    required this.slug,
    required this.title,
    required this.description,
    required this.instructions,
    required this.createdAt,
    required this.updatedAt,
    this.triggerKeywords = '',
    this.compactInstructions = '',
    this.modeScope = SkillModeScope.builder,
    this.frameworkFilter = 'all',
    this.activation = SkillActivation.auto,
    this.source = SkillSource.custom,
    this.isEnabled = true,
  });

  final String id;
  final String slug;
  final String title;
  final String description;
  final String triggerKeywords;
  final String instructions;
  final String compactInstructions;
  final SkillModeScope modeScope;
  final String frameworkFilter; // 'all' | 'html' | 'react' | 'next' | 'flutter' | 'kotlin'
  final SkillActivation activation;
  final SkillSource source;
  final bool isEnabled;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Picks compact rules on low-RAM local devices when available.
  String effectiveBody({required bool compact}) {
    if (compact && compactInstructions.trim().isNotEmpty) {
      return compactInstructions.trim();
    }
    return instructions.trim();
  }

  AiSkill copyWith({
    String? slug,
    String? title,
    String? description,
    String? triggerKeywords,
    String? instructions,
    String? compactInstructions,
    SkillModeScope? modeScope,
    String? frameworkFilter,
    SkillActivation? activation,
    SkillSource? source,
    bool? isEnabled,
    DateTime? updatedAt,
  }) {
    return AiSkill(
      id: id,
      slug: slug ?? this.slug,
      title: title ?? this.title,
      description: description ?? this.description,
      triggerKeywords: triggerKeywords ?? this.triggerKeywords,
      instructions: instructions ?? this.instructions,
      compactInstructions: compactInstructions ?? this.compactInstructions,
      modeScope: modeScope ?? this.modeScope,
      frameworkFilter: frameworkFilter ?? this.frameworkFilter,
      activation: activation ?? this.activation,
      source: source ?? this.source,
      isEnabled: isEnabled ?? this.isEnabled,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
