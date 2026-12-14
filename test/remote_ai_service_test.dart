import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/ai/prompt_builder.dart';
import 'package:nimo_ai/core/services/openrouter_oauth_service.dart';
import 'package:nimo_ai/core/services/remote_ai_service.dart';
import 'package:nimo_ai/data/models/entities.dart';

void main() {
  group('RemoteAiService helpers', () {
    test('normalizeBaseUrl strips trailing slashes and whitespace', () {
      expect(
        RemoteAiService.normalizeBaseUrl('  https://api.openai.com/v1///  '),
        'https://api.openai.com/v1',
      );
      expect(
        RemoteAiService.normalizeBaseUrl('http://192.168.1.50:11434/v1/'),
        'http://192.168.1.50:11434/v1',
      );
    });

    test('extractSseDelta parses OpenAI streaming delta and full message', () {
      const streamPayload =
          '{"choices":[{"delta":{"content":"Hello"},"finish_reason":null}]}';
      expect(
        RemoteAiService.extractSseDelta(
          CustomAiProtocol.openAiCompatible,
          streamPayload,
        ),
        'Hello',
      );

      const nonStreamPayload =
          '{"choices":[{"message":{"content":"Hi there"}}]}';
      expect(
        RemoteAiService.extractSseDelta(
          CustomAiProtocol.openAiCompatible,
          nonStreamPayload,
        ),
        'Hi there',
      );
    });

    test('extractSseDelta parses Gemini candidates parts', () {
      const geminiPayload =
          '{"candidates":[{"content":{"parts":[{"text":"Part 1"},{"text":" Part 2"}]}}]}';
      expect(
        RemoteAiService.extractSseDelta(CustomAiProtocol.gemini, geminiPayload),
        'Part 1 Part 2',
      );
    });

    test('extractSseDelta parses Anthropic content_block_delta events', () {
      const anthropicDelta =
          '{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Claude chunk"}}';
      expect(
        RemoteAiService.extractSseDelta(
          CustomAiProtocol.anthropic,
          anthropicDelta,
        ),
        'Claude chunk',
      );

      const nonDelta = '{"type":"message_start","message":{"id":"msg_1"}}';
      expect(
        RemoteAiService.extractSseDelta(CustomAiProtocol.anthropic, nonDelta),
        isNull,
      );
    });

    test('extractSseDelta returns null cleanly for malformed JSON', () {
      expect(
        RemoteAiService.extractSseDelta(
          CustomAiProtocol.openAiCompatible,
          '{broken',
        ),
        isNull,
      );
    });
  });

  group('CustomAiProvider local LAN detection', () {
    test('detects localhost and private RFC1918 addresses as local LAN', () {
      final localOllama = CustomAiProvider(
        id: 'p1',
        label: 'Ollama',
        protocol: CustomAiProtocol.openAiCompatible,
        baseUrl: 'http://192.168.1.12:11434/v1',
        modelId: 'qwen2.5-coder:7b',
        createdAt: DateTime(2026),
      );
      final cloudOpenAi = CustomAiProvider(
        id: 'p2',
        label: 'OpenAI',
        protocol: CustomAiProtocol.openAiCompatible,
        baseUrl: 'https://api.openai.com/v1',
        modelId: 'gpt-4o-mini',
        createdAt: DateTime(2026),
      );

      expect(localOllama.isLocalNetworkEndpoint, isTrue);
      expect(cloudOpenAi.isLocalNetworkEndpoint, isFalse);
    });
  });

  group('PromptBuilder.splitSystemAndUser', () {
    test('separates <<NIMO_SYS>> and <<NIMO_USER>> blocks cleanly', () {
      const prompt =
          '<<NIMO_SYS>>\nYou are Nimo.\n<<NIMO_USER>>\nExplain closures.';
      final parts = PromptBuilder.splitSystemAndUser(prompt);
      expect(parts.system, 'You are Nimo.');
      expect(parts.user, 'Explain closures.');
    });

    test('falls back cleanly when markers are absent', () {
      final parts = PromptBuilder.splitSystemAndUser('Hello world');
      expect(parts.system, isEmpty);
      expect(parts.user, 'Hello world');
    });
  });

  group('RemoteAiService presets & key auto-detection', () {
    test('contains all 17 unique presets with normalized URLs', () {
      final ids = RemoteAiService.presets.map((p) => p.id).toSet();
      expect(RemoteAiService.presets.length, 17);
      expect(ids.length, 17);
      expect(
        ids,
        containsAll([
          'openrouter',
          'gemini',
          'github_models',
          'hf_router',
          'groq',
          'cerebras',
          'nvidia_nim',
          'deepseek',
          'openai',
          'anthropic',
          'mistral',
          'xai',
          'together',
          'fireworks',
          'perplexity',
          'freellmapi',
          'custom_url',
        ]),
      );
      for (final preset in RemoteAiService.presets) {
        expect(
          RemoteAiService.normalizeBaseUrl(preset.baseUrl),
          preset.baseUrl,
        );
      }
    });

    test('detectPresetFromApiKey identifies all unambiguous prefixes', () {
      expect(
        RemoteAiService.detectPresetFromApiKey('sk-or-v1-abc1234567')?.id,
        'openrouter',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('sk-ant-api03-xyz')?.id,
        'anthropic',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('AIzaSyD-sample-key')?.id,
        'gemini',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('gsk_sampleGroqKey')?.id,
        'groq',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('hf_sampleToken123')?.id,
        'hf_router',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('github_pat_11ABC')?.id,
        'github_models',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('ghp_sampleclassic')?.id,
        'github_models',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('nvapi-sample123')?.id,
        'nvidia_nim',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('xai-sampleGrok')?.id,
        'xai',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('pplx-samplePerp')?.id,
        'perplexity',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('csk-sampleCerebras')?.id,
        'cerebras',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('freellmapi-unified-123')?.id,
        'freellmapi',
      );
      expect(
        RemoteAiService.detectPresetFromApiKey('sk-proj-openai123')?.id,
        'openai',
      );
      expect(RemoteAiService.detectPresetFromApiKey('sk-ambiguous'), isNull);
      expect(RemoteAiService.detectPresetFromApiKey('  '), isNull);
    });
  });

  group('OpenRouterOAuthService PKCE', () {
    test('generates PKCE verifier/challenge and builds authorize URI', () {
      final verifier = OpenRouterOAuthService.generateCodeVerifier();
      expect(verifier.length, greaterThanOrEqualTo(43));

      final challenge = OpenRouterOAuthService.computeCodeChallenge('test-verifier-12345');
      expect(challenge.contains('='), isFalse);
      expect(challenge.contains('+'), isFalse);
      expect(challenge.contains('/'), isFalse);

      final uri = OpenRouterOAuthService.buildAuthorizeUri(
        callbackUrl: 'http://127.0.0.1:45123/callback',
        codeChallenge: challenge,
      );
      expect(uri.host, 'openrouter.ai');
      expect(uri.path, '/auth');
      expect(
        uri.queryParameters['callback_url'],
        'http://127.0.0.1:45123/callback',
      );
      expect(uri.queryParameters['code_challenge'], challenge);
      expect(uri.queryParameters['code_challenge_method'], 'S256');
    });

    test('exchanges authorization code for API key cleanly', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            expect(options.path, 'https://openrouter.ai/api/v1/auth/keys');
            expect(options.data['code'], 'auth_code_123');
            expect(options.data['code_verifier'], 'verifier_xyz');
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {'key': 'sk-or-v1-minted-key'},
              ),
            );
          },
        ),
      );

      final oauth = OpenRouterOAuthService.forTest(dio);
      final mintedKey = await oauth.exchangeCodeForKey(
        code: 'auth_code_123',
        codeVerifier: 'verifier_xyz',
      );
      expect(mintedKey, 'sk-or-v1-minted-key');
    });
  });

  group('RemoteAiService multi-turn payloads', () {
    test('serializes structured multi-turn roles across OpenAI, Gemini, and Anthropic', () {
      const split = (
        system: 'Be concise.',
        turns: [
          (role: 'user', content: 'Hi'),
          (role: 'assistant', content: 'Hello!'),
        ],
        user: 'What did I say first?',
      );

      final openai = RemoteAiService.buildRequestPayload(
        protocol: CustomAiProtocol.openAiCompatible,
        modelId: 'gpt-4o-mini',
        split: split,
        maxTokens: 1024,
      );
      final oaiMsgs = openai['messages'] as List<dynamic>;
      expect(oaiMsgs.length, 4);
      expect((oaiMsgs[0] as Map)['role'], 'system');
      expect((oaiMsgs[1] as Map)['role'], 'user');
      expect((oaiMsgs[2] as Map)['role'], 'assistant');
      expect((oaiMsgs[3] as Map)['content'], 'What did I say first?');

      final gemini = RemoteAiService.buildRequestPayload(
        protocol: CustomAiProtocol.gemini,
        modelId: 'gemini-2.5-flash',
        split: split,
        maxTokens: 1024,
      );
      final contents = gemini['contents'] as List<dynamic>;
      expect(contents.length, 3);
      expect((contents[1] as Map)['role'], 'model');

      final claude = RemoteAiService.buildRequestPayload(
        protocol: CustomAiProtocol.anthropic,
        modelId: 'claude-sonnet-4-6',
        split: split,
        maxTokens: 1024,
      );
      expect(claude['system'], 'Be concise.');
      expect((claude['messages'] as List).length, 3);
    });
  });
}
