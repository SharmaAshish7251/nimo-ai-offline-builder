import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/services/hf_model_pull_service.dart';
import 'package:nimo_ai/data/catalog/model_catalog.dart';
import 'package:nimo_ai/data/models/entities.dart';

void main() {
  group('HfModelPullService & Multi-Hub Pullers', () {
    test('parses repo GGUF files, LFS SHA-256, and RAM fit', () {
      final payload = {
        'cardData': {'license': 'apache-2.0'},
        'siblings': [
          {'rfilename': 'README.md', 'size': 2048},
          {
            'rfilename': 'qwen2.5-coder-1.5b-instruct-q4_k_m.gguf',
            'lfs': {
              'size': 986000000,
              'oid': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            },
          },
          {
            'rfilename': 'qwen2.5-coder-1.5b-instruct-q8_0.gguf',
            'lfs': {
              'size': 1650000000,
              'oid': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
            },
          },
        ],
      };

      final models = HfModelPullService.parseRepoPayload(
        'Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF',
        payload,
      );

      expect(models.length, 2);
      expect(models.first.filename, 'qwen2.5-coder-1.5b-instruct-q4_k_m.gguf');
      expect(models.first.minRamGb, 4);
      expect(models.first.category, ModelCategory.coding);
      expect(models.first.sha256.length, 64);
    });

    test('parses Ollama Registry OCI manifest GGUF layer and SHA-256', () {
      final spec = HfModelPullService.normalizeOllamaSpec('ollama pull qwen2.5-coder:1.5b');
      expect(spec?.repo, 'library/qwen2.5-coder');
      expect(spec?.tag, '1.5b');

      final model = HfModelPullService.parseOllamaManifest(
        spec: 'qwen2.5-coder:1.5b',
        repo: spec!.repo,
        tag: spec.tag,
        manifest: {
          'layers': [
            {
              'mediaType': 'application/vnd.ollama.image.template',
              'digest': 'sha256:1111',
              'size': 120,
            },
            {
              'mediaType': 'application/vnd.ollama.image.model',
              'digest': 'sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
              'size': 986000000,
            },
          ],
        },
      );

      expect(model, isNotNull);
      expect(model!.displayName, 'Ollama: qwen2.5-coder:1.5b');
      expect(model.sha256, 'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc');
      expect(
        model.downloadUrl,
        'https://registry.ollama.ai/v2/library/qwen2.5-coder/blobs/sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      );
      expect(model.category, ModelCategory.coding);
    });

    test('parses ModelScope, GitHub Releases, and HTTPS .gguf URLs cleanly', () {
      final modelScope = HfModelPullService.parseDirectGgufUrl(
        'https://modelscope.cn/models/Qwen/Qwen2.5-Coder-1.5B-Instruct-GGUF/resolve/master/qwen2.5-coder-1.5b-instruct-q4_k_m.gguf',
      );
      expect(modelScope, isNotNull);
      expect(modelScope!.tierLabel, contains('ModelScope'));

      final github = HfModelPullService.parseDirectGgufUrl(
        'https://github.com/org/repo/releases/download/v1.0/smollm2-1.7b-q4.gguf',
      );
      expect(github, isNotNull);
      expect(github!.tierLabel, contains('GitHub Release'));

      expect(HfModelPullService.parseDirectGgufUrl('http://insecure.example/m.gguf'), isNull);
    });

    test('picks appropriate default recommended model per RAM tier', () {
      expect(
        ModelCatalog.recommendedForTier(DeviceRamTier.low4Gb).minRamGb,
        4,
      );
      expect(
        ModelCatalog.recommendedForTier(DeviceRamTier.recommended6to8Gb).minRamGb,
        6,
      );
      expect(
        ModelCatalog.recommendedForTier(DeviceRamTier.highEnd12Gb).minRamGb,
        12,
      );
    });
  });
}
