import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/ai/prompt_builder.dart';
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
}
