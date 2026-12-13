import 'package:dio/dio.dart';

import '../../data/models/entities.dart';
import 'app_logger.dart';

enum ModelPullSource { huggingFace, ollama, directUrl }

class HfRepoSearchHit {
  const HfRepoSearchHit({
    required this.repoId,
    required this.downloads,
    required this.likes,
    required this.license,
  });

  final String repoId;
  final int downloads;
  final int likes;
  final String license;
}

class HfModelPullService {
  HfModelPullService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 25),
            ),
          );

  final Dio _dio;

  /// Searches Hugging Face for GGUF-compatible repositories matching [query].
  Future<List<HfRepoSearchHit>> searchGgufRepos(
    String query, {
    String? hfToken,
  }) async {
    AppLogger.instance.info(
      LogCategory.network,
      'HfPull',
      'Searching Hugging Face GGUF repos: "$query"',
    );
    final resp = await _dio.get<List<dynamic>>(
      'https://huggingface.co/api/models',
      queryParameters: {
        'search': query.trim(),
        'filter': 'gguf',
        'sort': 'downloads',
        'direction': '-1',
        'limit': 8,
      },
      options: Options(headers: _headers(hfToken)),
    );
    final items = resp.data ?? const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(
          (item) => HfRepoSearchHit(
            repoId: (item['id'] as String?) ?? '',
            downloads: (item['downloads'] as num?)?.toInt() ?? 0,
            likes: (item['likes'] as num?)?.toInt() ?? 0,
            license: _extractLicense(item),
          ),
        )
        .where((h) => h.repoId.isNotEmpty)
        .toList();
  }

  /// Lists all `.gguf` files inside a Hugging Face [repoId] with sizes & LFS SHA-256.
  Future<List<LocalModelInfo>> inspectRepoGgufFiles(
    String repoId, {
    String? hfToken,
  }) async {
    final cleanRepo = _normalizeRepoId(repoId);
    final resp = await _dio.get<Map<String, dynamic>>(
      'https://huggingface.co/api/models/$cleanRepo',
      queryParameters: {'blobs': 'true'},
      options: Options(headers: _headers(hfToken)),
    );
    return parseRepoPayload(cleanRepo, resp.data ?? const {});
  }

  /// Pulls a model specification from Ollama's public OCI Registry
  /// (e.g., `qwen2.5-coder:1.5b`, `llama3.2:1b`, `phi4-mini`, `gemma3:1b`, `smollm2:1.7b`).
  Future<LocalModelInfo?> inspectOllamaModel(String modelSpec) async {
    final normalized = normalizeOllamaSpec(modelSpec);
    if (normalized == null) return null;

    AppLogger.instance.info(
      LogCategory.network,
      'OllamaRegistry',
      'Fetching OCI manifest ${normalized.repo}:${normalized.tag}',
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      'https://registry.ollama.ai/v2/${normalized.repo}/manifests/${normalized.tag}',
      options: Options(
        headers: const {
          'Accept':
              'application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json',
        },
      ),
    );
    return parseOllamaManifest(
      spec: modelSpec.trim(),
      repo: normalized.repo,
      tag: normalized.tag,
      manifest: resp.data ?? const {},
    );
  }

  static ({String repo, String tag})? normalizeOllamaSpec(String raw) {
    var trimmed = raw.trim().toLowerCase();
    if (trimmed.startsWith('ollama pull ')) {
      trimmed = trimmed.substring('ollama pull '.length).trim();
    }
    if (trimmed.isEmpty || trimmed.contains(' ')) return null;
    final parts = trimmed.split(':');
    final namePart = parts.first;
    final tag = parts.length > 1 && parts[1].isNotEmpty ? parts[1] : 'latest';
    final repo = namePart.contains('/') ? namePart : 'library/$namePart';
    return (repo: repo, tag: tag);
  }

  static LocalModelInfo? parseOllamaManifest({
    required String spec,
    required String repo,
    required String tag,
    required Map<String, dynamic> manifest,
  }) {
    final layers = (manifest['layers'] as List<dynamic>?) ?? const [];
    Map<String, dynamic>? modelLayer;
    for (final item in layers) {
      if (item is Map<String, dynamic> &&
          item['mediaType'] == 'application/vnd.ollama.image.model') {
        modelLayer = item;
        break;
      }
    }
    if (modelLayer == null) return null;

    final digest = (modelLayer['digest'] as String?) ?? '';
    final sizeBytes = (modelLayer['size'] as num?)?.toInt() ?? 0;
    if (!digest.startsWith('sha256:')) return null;

    final sha256 = digest.substring('sha256:'.length);
    final shortName = repo.startsWith('library/')
        ? repo.substring('library/'.length)
        : repo;
    final sanitizedId = '${shortName}_$tag'.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    final minRam = estimateMinRamGb(sizeBytes);
    final isCoder =
        shortName.contains('coder') || shortName.contains('codellama');

    return LocalModelInfo(
      id: 'ollama_$sanitizedId',
      displayName: 'Ollama: $shortName:$tag',
      tierLabel: 'Ollama • ${minRam}GB+ RAM',
      hfRepo: 'ollama:$shortName:$tag',
      filename: '$sanitizedId.gguf',
      downloadUrl: 'https://registry.ollama.ai/v2/$repo/blobs/$digest',
      sizeBytes: sizeBytes,
      minRamGb: minRam,
      recommendedCtx: minRam <= 4 ? 2048 : 4096,
      sha256: sha256,
      license: 'Ollama Registry',
      category: isCoder ? ModelCategory.coding : ModelCategory.general,
    );
  }

  /// Pure parser for Hugging Face `/api/models/<repo>?blobs=true` JSON payload.
  static List<LocalModelInfo> parseRepoPayload(
    String repoId,
    Map<String, dynamic> data,
  ) {
    final license = _extractLicense(data);
    final siblings = (data['siblings'] as List<dynamic>?) ?? const [];
    final results = <LocalModelInfo>[];
    final isCoder =
        repoId.toLowerCase().contains('coder') ||
        repoId.toLowerCase().contains('code');

    for (final raw in siblings) {
      if (raw is! Map<String, dynamic>) continue;
      final filename = (raw['rfilename'] as String?) ?? '';
      if (!filename.toLowerCase().endsWith('.gguf')) continue;

      final lfs = raw['lfs'] as Map<String, dynamic>?;
      final sizeBytes =
          (lfs?['size'] as num?)?.toInt() ??
          (raw['size'] as num?)?.toInt() ??
          0;
      final sha256 = (lfs?['oid'] as String?) ?? '';
      final minRamGb = estimateMinRamGb(sizeBytes);
      final quantLabel = _extractQuantTag(filename);
      final shortRepo = repoId.contains('/') ? repoId.split('/').last : repoId;
      final sanitizedId = '${repoId}_$filename'.toLowerCase().replaceAll(
        RegExp(r'[^a-z0-9]+'),
        '_',
      );

      results.add(
        LocalModelInfo(
          id: 'hf_$sanitizedId',
          displayName: '$shortRepo ($quantLabel)',
          tierLabel: 'Hugging Face • ${minRamGb}GB+ RAM',
          hfRepo: repoId,
          filename: filename,
          downloadUrl: 'https://huggingface.co/$repoId/resolve/main/$filename',
          sizeBytes: sizeBytes,
          minRamGb: minRamGb,
          recommendedCtx: minRamGb <= 4 ? 2048 : 4096,
          sha256: sha256,
          license: license,
          category: isCoder ? ModelCategory.coding : ModelCategory.general,
        ),
      );
    }

    results.sort((a, b) {
      final aQ4 = a.filename.toUpperCase().contains('Q4_K_M') ? 0 : 1;
      final bQ4 = b.filename.toUpperCase().contains('Q4_K_M') ? 0 : 1;
      if (aQ4 != bQ4) return aQ4.compareTo(bQ4);
      return a.sizeBytes.compareTo(b.sizeBytes);
    });
    return results;
  }

  /// Creates a pullable model entry from any HTTPS `.gguf` URL
  /// (Hugging Face, ModelScope, GitHub Releases, or self-hosted mirrors).
  static LocalModelInfo? parseDirectGgufUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.pathSegments.isEmpty ||
        !uri.pathSegments.last.toLowerCase().endsWith('.gguf')) {
      return null;
    }

    final filename = uri.pathSegments.last;
    final hostLabel = switch (uri.host) {
      'huggingface.co' => 'Hugging Face',
      'modelscope.cn' || 'www.modelscope.cn' => 'ModelScope',
      'github.com' || 'objects.githubusercontent.com' => 'GitHub Release',
      _ => uri.host,
    };
    final repo =
        (uri.host == 'huggingface.co' || uri.host == 'modelscope.cn') &&
            uri.pathSegments.length >= 2
        ? '${uri.pathSegments[0]}/${uri.pathSegments[1]}'
        : uri.host;
    final sanitizedId = filename.toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    final isCoder =
        filename.toLowerCase().contains('coder') ||
        filename.toLowerCase().contains('code');

    return LocalModelInfo(
      id: 'url_$sanitizedId',
      displayName: filename.replaceAll('.gguf', ''),
      tierLabel: '$hostLabel Direct Pull',
      hfRepo: repo,
      filename: filename,
      downloadUrl: uri.toString(),
      sizeBytes: 0,
      minRamGb: 4,
      recommendedCtx: 2048,
      sha256: '',
      license: 'Check source repo',
      category: isCoder ? ModelCategory.coding : ModelCategory.general,
    );
  }

  static int estimateMinRamGb(int sizeBytes) {
    final gb = sizeBytes / (1024 * 1024 * 1024);
    if (gb <= 1.25) return 4;
    if (gb <= 2.5) return 6;
    if (gb <= 4.0) return 8;
    return 12;
  }

  static String _extractQuantTag(String filename) {
    final match = RegExp(
      r'(IQ[1-4]_[A-Z0-9]+|Q[2-8]_[A-Z0-9_]+|F16)',
      caseSensitive: false,
    ).firstMatch(filename);
    return match?.group(0)?.toUpperCase() ?? 'GGUF';
  }

  static String _extractLicense(Map<String, dynamic> data) {
    final card = data['cardData'] as Map<String, dynamic>?;
    final raw = card?['license'] ?? data['license'];
    if (raw is String && raw.isNotEmpty) return raw;
    if (raw is List && raw.isNotEmpty) return raw.first.toString();

    final tags = (data['tags'] as List<dynamic>?) ?? const [];
    for (final t in tags) {
      final s = t.toString();
      if (s.startsWith('license:')) {
        return s.substring('license:'.length);
      }
    }
    return 'Unknown';
  }

  static String _normalizeRepoId(String input) {
    var trimmed = input.trim();
    if (trimmed.startsWith('https://huggingface.co/')) {
      final uri = Uri.parse(trimmed);
      if (uri.pathSegments.length >= 2) {
        trimmed = '${uri.pathSegments[0]}/${uri.pathSegments[1]}';
      }
    }
    return trimmed;
  }

  Map<String, String> _headers(String? hfToken) {
    if (hfToken == null || hfToken.trim().isEmpty) return const {};
    return {'Authorization': 'Bearer ${hfToken.trim()}'};
  }
}
