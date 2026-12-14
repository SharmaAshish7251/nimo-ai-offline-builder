import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../data/models/entities.dart';
import '../ai/prompt_builder.dart';
import 'app_logger.dart';
import 'native_bridge.dart';

enum CustomAiPresetCategory { freeAndAccount, cloud, selfHosted }

class CustomAiPreset {
  const CustomAiPreset({
    required this.id,
    required this.label,
    required this.protocol,
    required this.baseUrl,
    required this.defaultModelId,
    required this.subtitle,
    this.category = CustomAiPresetCategory.cloud,
    this.quickModelSuggestions = const [],
  });

  final String id;
  final String label;
  final CustomAiProtocol protocol;
  final String baseUrl;
  final String defaultModelId;
  final String subtitle;
  final CustomAiPresetCategory category;
  final List<String> quickModelSuggestions;
}

class RemoteAiService {
  RemoteAiService._({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(minutes: 5),
            ),
          );

  static final RemoteAiService instance = RemoteAiService._();

  @visibleForTesting
  factory RemoteAiService.forTest(Dio dio) => RemoteAiService._(dio: dio);

  final Dio _dio;
  final _tokenController = StreamController<InferenceTokenEvent>.broadcast();
  CancelToken? _activeCancel;
  String? _activeSessionId;
  StreamSubscription<String>? _activeLineSub;
  Completer<void>? _activeStreamDone;
  bool _stopRequested = false;

  Stream<InferenceTokenEvent> get tokenStream => _tokenController.stream;
  bool get isStreaming => _activeCancel != null && !_activeCancel!.isCancelled;

  static const List<CustomAiPreset> presets = [
    CustomAiPreset(
      id: 'openrouter',
      label: 'OpenRouter',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://openrouter.ai/api/v1',
      defaultModelId: 'qwen/qwen-2.5-coder-32b-instruct',
      subtitle: '1-tap OAuth • ChatGPT, Claude, DeepSeek, Gemini',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: [
        'qwen/qwen-2.5-coder-32b-instruct:free',
        'deepseek/deepseek-chat-v3-0324:free',
        'openai/gpt-4o-mini',
        'anthropic/claude-sonnet-4',
      ],
    ),
    CustomAiPreset(
      id: 'gemini',
      label: 'Google Gemini',
      protocol: CustomAiProtocol.gemini,
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
      defaultModelId: 'gemini-2.5-flash',
      subtitle: 'Free AI Studio tier • Gemini 2.5 Flash / Pro',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: [
        'gemini-2.5-flash',
        'gemini-2.5-pro',
        'gemini-2.0-flash',
      ],
    ),
    CustomAiPreset(
      id: 'github_models',
      label: 'GitHub Models',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://models.inference.ai.azure.com',
      defaultModelId: 'gpt-4o-mini',
      subtitle: 'Free GitHub token • GPT-4o, DeepSeek, Llama',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: [
        'gpt-4o-mini',
        'gpt-4o',
        'DeepSeek-R1',
        'Meta-Llama-3.3-70B-Instruct',
      ],
    ),
    CustomAiPreset(
      id: 'hf_router',
      label: 'Hugging Face Router',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://router.huggingface.co/v1',
      defaultModelId: 'Qwen/Qwen2.5-Coder-32B-Instruct',
      subtitle: 'Reuses HF token • Open coding & chat models',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: [
        'Qwen/Qwen2.5-Coder-32B-Instruct',
        'deepseek-ai/DeepSeek-V3',
        'meta-llama/Llama-3.3-70B-Instruct',
      ],
    ),
    CustomAiPreset(
      id: 'groq',
      label: 'Groq',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.groq.com/openai/v1',
      defaultModelId: 'llama-3.3-70b-versatile',
      subtitle: 'Free tier • Ultra-fast LPU Llama / Qwen',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: [
        'llama-3.3-70b-versatile',
        'qwen/qwen3-32b',
        'llama-3.1-8b-instant',
      ],
    ),
    CustomAiPreset(
      id: 'cerebras',
      label: 'Cerebras',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.cerebras.ai/v1',
      defaultModelId: 'llama-3.3-70b',
      subtitle: 'Free tier • Instant token speed',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: ['llama-3.3-70b', 'qwen-3-32b', 'llama3.1-8b'],
    ),
    CustomAiPreset(
      id: 'nvidia_nim',
      label: 'Nvidia NIM',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://integrate.api.nvidia.com/v1',
      defaultModelId: 'deepseek-ai/deepseek-r1',
      subtitle: 'Free dev credits • DeepSeek, Qwen, Nemotron',
      category: CustomAiPresetCategory.freeAndAccount,
      quickModelSuggestions: [
        'deepseek-ai/deepseek-r1',
        'qwen/qwen2.5-coder-32b-instruct',
        'meta/llama-3.3-70b-instruct',
      ],
    ),
    CustomAiPreset(
      id: 'deepseek',
      label: 'DeepSeek',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.deepseek.com/v1',
      defaultModelId: 'deepseek-chat',
      subtitle: 'DeepSeek V3 / R1 • High-value coding & reasoning',
      category: CustomAiPresetCategory.cloud,
      quickModelSuggestions: ['deepseek-chat', 'deepseek-reasoner'],
    ),
    CustomAiPreset(
      id: 'openai',
      label: 'OpenAI',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.openai.com/v1',
      defaultModelId: 'gpt-4o-mini',
      subtitle: 'GPT-4o mini, GPT-4.1, o3-mini',
      category: CustomAiPresetCategory.cloud,
      quickModelSuggestions: ['gpt-4o-mini', 'gpt-4.1', 'o3-mini'],
    ),
    CustomAiPreset(
      id: 'anthropic',
      label: 'Anthropic Claude',
      protocol: CustomAiProtocol.anthropic,
      baseUrl: 'https://api.anthropic.com/v1',
      defaultModelId: 'claude-sonnet-4-6',
      subtitle: 'Claude Sonnet / Haiku',
      category: CustomAiPresetCategory.cloud,
      quickModelSuggestions: [
        'claude-sonnet-4-6',
        'claude-haiku-4-5',
        'claude-opus-4-6',
      ],
    ),
    CustomAiPreset(
      id: 'mistral',
      label: 'Mistral AI',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.mistral.ai/v1',
      defaultModelId: 'codestral-latest',
      subtitle: 'Codestral & Mistral Large',
      category: CustomAiPresetCategory.cloud,
      quickModelSuggestions: [
        'codestral-latest',
        'mistral-large-latest',
        'mistral-small-latest',
      ],
    ),
    CustomAiPreset(
      id: 'xai',
      label: 'xAI (Grok)',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.x.ai/v1',
      defaultModelId: 'grok-3-mini',
      subtitle: 'Grok 3 / Grok 3 mini',
      category: CustomAiPresetCategory.cloud,
      quickModelSuggestions: ['grok-3-mini', 'grok-3'],
    ),
    CustomAiPreset(
      id: 'together',
      label: 'Together AI',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.together.xyz/v1',
      defaultModelId: 'Qwen/Qwen2.5-Coder-32B-Instruct',
      subtitle: 'Qwen Coder, DeepSeek, Llama hosted',
      category: CustomAiPresetCategory.cloud,
    ),
    CustomAiPreset(
      id: 'fireworks',
      label: 'Fireworks AI',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.fireworks.ai/inference/v1',
      defaultModelId: 'accounts/fireworks/models/deepseek-v3',
      subtitle: 'Low-latency Qwen / DeepSeek serverless',
      category: CustomAiPresetCategory.cloud,
    ),
    CustomAiPreset(
      id: 'perplexity',
      label: 'Perplexity',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.perplexity.ai',
      defaultModelId: 'sonar',
      subtitle: 'Web-grounded Q&A (best for Chats mode)',
      category: CustomAiPresetCategory.cloud,
      quickModelSuggestions: ['sonar', 'sonar-pro'],
    ),
    CustomAiPreset(
      id: 'freellmapi',
      label: 'FreeLLMAPI',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'http://127.0.0.1:3001/v1',
      defaultModelId: 'auto',
      subtitle: 'Self-hosted proxy (freellmapi.co) • auto / fast / smart',
      category: CustomAiPresetCategory.selfHosted,
      quickModelSuggestions: [
        'auto',
        'auto:smart',
        'auto:fast',
        'auto:reliable',
      ],
    ),
    CustomAiPreset(
      id: 'custom_url',
      label: 'Custom URL',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'http://127.0.0.1:11434/v1',
      defaultModelId: 'qwen2.5-coder:7b',
      subtitle: 'Local Ollama, LM Studio, vLLM, or custom endpoint',
      category: CustomAiPresetCategory.selfHosted,
    ),
  ];

  static CustomAiPreset? detectPresetFromApiKey(String rawKey) {
    final key = rawKey.trim();
    if (key.isEmpty) return null;

    String? matchedId;
    if (key.startsWith('sk-or-')) {
      matchedId = 'openrouter';
    } else if (key.startsWith('sk-ant-')) {
      matchedId = 'anthropic';
    } else if (key.startsWith('AIza')) {
      matchedId = 'gemini';
    } else if (key.startsWith('gsk_')) {
      matchedId = 'groq';
    } else if (key.startsWith('hf_')) {
      matchedId = 'hf_router';
    } else if (key.startsWith('github_pat_') || key.startsWith('ghp_')) {
      matchedId = 'github_models';
    } else if (key.startsWith('nvapi-')) {
      matchedId = 'nvidia_nim';
    } else if (key.startsWith('xai-')) {
      matchedId = 'xai';
    } else if (key.startsWith('pplx-')) {
      matchedId = 'perplexity';
    } else if (key.startsWith('csk-')) {
      matchedId = 'cerebras';
    } else if (key.startsWith('freellmapi-')) {
      matchedId = 'freellmapi';
    } else if (key.startsWith('sk-proj-') || key.startsWith('sk-svcacct-')) {
      matchedId = 'openai';
    }

    if (matchedId == null) return null;
    return presets.where((p) => p.id == matchedId).firstOrNull;
  }

  Future<Map<String, ({bool ok, String message, int latencyMs})>>
  testAllProviders({
    required List<CustomAiProvider> providers,
    required Future<String?> Function(String providerId) readKey,
  }) async {
    final entries = await Future.wait(
      providers.map((p) async {
        final key = await readKey(p.id) ?? '';
        final res = await testConnection(
          protocol: p.protocol,
          baseUrl: p.baseUrl,
          modelId: p.modelId,
          apiKey: key,
        );
        return MapEntry(p.id, res);
      }),
    );
    return Map.fromEntries(entries);
  }

  static String normalizeBaseUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  Future<({bool ok, String message, int latencyMs})> testConnection({
    required CustomAiProtocol protocol,
    required String baseUrl,
    required String modelId,
    required String apiKey,
  }) async {
    final sw = Stopwatch()..start();
    final cleanBase = normalizeBaseUrl(baseUrl);
    final cleanModel = modelId.trim();
    final cleanKey = apiKey.trim();
    if (cleanBase.isEmpty || cleanModel.isEmpty) {
      return (
        ok: false,
        message: 'Base URL and Model ID are required.',
        latencyMs: 0,
      );
    }

    try {
      switch (protocol) {
        case CustomAiProtocol.openAiCompatible:
          final headers = <String, String>{
            'Content-Type': 'application/json',
            if (cleanKey.isNotEmpty) 'Authorization': 'Bearer $cleanKey',
          };
          await _dio.post<Map<String, dynamic>>(
            '$cleanBase/chat/completions',
            data: {
              'model': cleanModel,
              'messages': [
                {'role': 'user', 'content': 'Hi'},
              ],
              'max_tokens': 4,
              'stream': false,
            },
            options: Options(headers: headers),
          );
        case CustomAiProtocol.gemini:
          if (cleanKey.isEmpty) {
            return (
              ok: false,
              message: 'Gemini API key is required.',
              latencyMs: 0,
            );
          }
          await _dio.post<Map<String, dynamic>>(
            '$cleanBase/models/$cleanModel:generateContent',
            queryParameters: {'key': cleanKey},
            data: {
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': 'Hi'},
                  ],
                },
              ],
              'generationConfig': {'maxOutputTokens': 4},
            },
          );
        case CustomAiProtocol.anthropic:
          if (cleanKey.isEmpty) {
            return (
              ok: false,
              message: 'Anthropic API key is required.',
              latencyMs: 0,
            );
          }
          await _dio.post<Map<String, dynamic>>(
            '$cleanBase/messages',
            data: {
              'model': cleanModel,
              'max_tokens': 4,
              'messages': [
                {'role': 'user', 'content': 'Hi'},
              ],
            },
            options: Options(
              headers: {
                'x-api-key': cleanKey,
                'anthropic-version': '2023-06-01',
                'content-type': 'application/json',
              },
            ),
          );
      }
      sw.stop();
      return (
        ok: true,
        message: 'Connected to $cleanModel (${sw.elapsedMilliseconds}ms)',
        latencyMs: sw.elapsedMilliseconds,
      );
    } on DioException catch (e) {
      sw.stop();
      return (
        ok: false,
        message: _formatDioError(e),
        latencyMs: sw.elapsedMilliseconds,
      );
    } catch (e) {
      sw.stop();
      return (
        ok: false,
        message: 'Connection failed: $e',
        latencyMs: sw.elapsedMilliseconds,
      );
    }
  }

  Future<List<String>> fetchAvailableModels({
    required CustomAiProtocol protocol,
    required String baseUrl,
    required String apiKey,
  }) async {
    final cleanBase = normalizeBaseUrl(baseUrl);
    final cleanKey = apiKey.trim();
    if (cleanBase.isEmpty) return const [];

    try {
      switch (protocol) {
        case CustomAiProtocol.openAiCompatible:
          final resp = await _dio.get<dynamic>(
            '$cleanBase/models',
            options: Options(
              headers: {
                if (cleanKey.isNotEmpty) 'Authorization': 'Bearer $cleanKey',
              },
            ),
          );
          final body = resp.data;
          final rawList = body is Map<String, dynamic>
              ? (body['data'] as List<dynamic>? ?? const [])
              : body is List<dynamic>
              ? body
              : const <dynamic>[];
          return rawList
              .map((e) {
                if (e is Map<String, dynamic>) {
                  return (e['id'] as String?) ??
                      (e['name'] as String?) ??
                      '';
                }
                return '';
              })
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
        case CustomAiProtocol.gemini:
          if (cleanKey.isEmpty) return const [];
          final resp = await _dio.get<Map<String, dynamic>>(
            '$cleanBase/models',
            queryParameters: {'key': cleanKey},
          );
          final models = resp.data?['models'] as List<dynamic>? ?? const [];
          return models
              .where((m) {
                final methods =
                    (m as Map<String, dynamic>)['supportedGenerationMethods']
                        as List<dynamic>? ??
                    const [];
                return methods.contains('generateContent');
              })
              .map((m) {
                final name = (m as Map<String, dynamic>)['name'] as String? ?? '';
                return name.startsWith('models/') ? name.substring(7) : name;
              })
              .where((id) => id.isNotEmpty)
              .toList();
        case CustomAiProtocol.anthropic:
          if (cleanKey.isEmpty) {
            return const [
              'claude-sonnet-4-6',
              'claude-opus-4-6',
              'claude-haiku-4-5',
            ];
          }
          try {
            final resp = await _dio.get<Map<String, dynamic>>(
              '$cleanBase/models',
              options: Options(
                headers: {
                  'x-api-key': cleanKey,
                  'anthropic-version': '2023-06-01',
                },
              ),
            );
            final data = resp.data?['data'] as List<dynamic>? ?? const [];
            final ids = data
                .map((e) => (e as Map<String, dynamic>)['id'] as String? ?? '')
                .where((id) => id.isNotEmpty)
                .toList();
            if (ids.isNotEmpty) return ids;
          } catch (_) {}
          return const [
            'claude-sonnet-4-6',
            'claude-opus-4-6',
            'claude-haiku-4-5',
          ];
      }
    } catch (e) {
      AppLogger.instance.warn(
        LogCategory.network,
        'RemoteAiService',
        'Failed to fetch models list: $e',
      );
      return const [];
    }
  }

  Future<bool> startStream({
    required String sessionId,
    required CustomAiProvider provider,
    required String apiKey,
    required String prompt,
    required int maxTokens,
  }) async {
    stopStream();
    final cancelToken = CancelToken();
    _activeCancel = cancelToken;
    _activeSessionId = sessionId;
    _stopRequested = false;

    final split = PromptBuilder.splitStructuredPrompt(prompt);
    final cleanBase = normalizeBaseUrl(provider.baseUrl);
    final cleanKey = apiKey.trim();

    unawaited(
      _runStream(
        sessionId: sessionId,
        provider: provider,
        cleanBase: cleanBase,
        cleanKey: cleanKey,
        split: split,
        maxTokens: maxTokens,
        cancelToken: cancelToken,
      ),
    );
    return true;
  }

  void stopStream() {
    _stopRequested = true;
    final token = _activeCancel;
    if (token != null && !token.isCancelled) {
      token.cancel('Stopped by user');
    }
    _activeCancel = null;
    final sub = _activeLineSub;
    _activeLineSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final done = _activeStreamDone;
    if (done != null && !done.isCompleted) {
      done.complete();
    }
  }

  @visibleForTesting
  static Map<String, dynamic> buildRequestPayload({
    required CustomAiProtocol protocol,
    required String modelId,
    required StructuredPrompt split,
    required int maxTokens,
  }) {
    final normalizedTurns = <PromptTurn>[];
    for (final turn in [
      ...split.turns,
      (role: 'user', content: split.user),
    ]) {
      final text = turn.content.trim();
      if (text.isEmpty) continue;
      if (normalizedTurns.isNotEmpty && normalizedTurns.last.role == turn.role) {
        final prev = normalizedTurns.removeLast();
        normalizedTurns.add((role: turn.role, content: '${prev.content}\n\n$text'));
      } else {
        normalizedTurns.add((role: turn.role, content: text));
      }
    }

    switch (protocol) {
      case CustomAiProtocol.openAiCompatible:
        return {
          'model': modelId,
          'messages': [
            if (split.system.isNotEmpty)
              {'role': 'system', 'content': split.system},
            for (final t in normalizedTurns)
              {'role': t.role, 'content': t.content},
          ],
          'max_tokens': maxTokens,
          'temperature': 0.2,
          'stream': true,
        };
      case CustomAiProtocol.gemini:
        return {
          if (split.system.isNotEmpty)
            'systemInstruction': {
              'parts': [
                {'text': split.system},
              ],
            },
          'contents': [
            for (final t in normalizedTurns)
              {
                'role': t.role == 'assistant' ? 'model' : 'user',
                'parts': [
                  {'text': t.content},
                ],
              },
          ],
          'generationConfig': {
            'maxOutputTokens': maxTokens,
            'temperature': 0.2,
          },
        };
      case CustomAiProtocol.anthropic:
        return {
          'model': modelId,
          'max_tokens': maxTokens,
          if (split.system.isNotEmpty) 'system': split.system,
          'messages': [
            for (final t in normalizedTurns)
              {'role': t.role, 'content': t.content},
          ],
          'stream': true,
        };
    }
  }

  Future<void> _runStream({
    required String sessionId,
    required CustomAiProvider provider,
    required String cleanBase,
    required String cleanKey,
    required StructuredPrompt split,
    required int maxTokens,
    required CancelToken cancelToken,
  }) async {
    var seq = 0;
    try {
      final payload = buildRequestPayload(
        protocol: provider.protocol,
        modelId: provider.modelId,
        split: split,
        maxTokens: maxTokens,
      );
      final Response<ResponseBody> response;
      switch (provider.protocol) {
        case CustomAiProtocol.openAiCompatible:
          response = await _dio.post<ResponseBody>(
            '$cleanBase/chat/completions',
            data: payload,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: {
                'Content-Type': 'application/json',
                'Accept': 'text/event-stream',
                if (cleanKey.isNotEmpty) 'Authorization': 'Bearer $cleanKey',
              },
            ),
          );
        case CustomAiProtocol.gemini:
          response = await _dio.post<ResponseBody>(
            '$cleanBase/models/${provider.modelId}:streamGenerateContent',
            queryParameters: {'key': cleanKey, 'alt': 'sse'},
            data: payload,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: {'Content-Type': 'application/json'},
            ),
          );
        case CustomAiProtocol.anthropic:
          response = await _dio.post<ResponseBody>(
            '$cleanBase/messages',
            data: payload,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: {
                'x-api-key': cleanKey,
                'anthropic-version': '2023-06-01',
                'content-type': 'application/json',
                'accept': 'text/event-stream',
              },
            ),
          );
      }

      final body = response.data;
      if (body == null) {
        seq++;
        _tokenController.add(
          InferenceTokenEvent(
            sessionId: sessionId,
            seq: seq,
            token: '',
            isDone: true,
            error: 'Empty stream response from ${provider.label}.',
          ),
        );
        return;
      }

      final lines = body.stream
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());

      final done = Completer<void>();
      _activeStreamDone = done;
      _activeLineSub = lines.listen(
        (line) {
          if (cancelToken.isCancelled || _stopRequested) {
            if (!done.isCompleted) done.complete();
            return;
          }
          final trimmed = line.trim();
          if (!trimmed.startsWith('data:')) return;
          final rawPayload = trimmed.substring(5).trim();
          if (rawPayload.isEmpty || rawPayload == '[DONE]') return;

          final delta = extractSseDelta(provider.protocol, rawPayload);
          if (delta != null && delta.isNotEmpty) {
            seq++;
            _tokenController.add(
              InferenceTokenEvent(
                sessionId: sessionId,
                seq: seq,
                token: delta,
                isDone: false,
              ),
            );
          }
        },
        onError: (Object err, StackTrace st) {
          if (!done.isCompleted) done.completeError(err, st);
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
        cancelOnError: true,
      );

      await done.future;

      seq++;
      _tokenController.add(
        InferenceTokenEvent(
          sessionId: sessionId,
          seq: seq,
          token: '',
          isDone: true,
          isStopped: cancelToken.isCancelled || _stopRequested,
        ),
      );
    } on DioException catch (e) {
      final isCancelled = CancelToken.isCancel(e) || cancelToken.isCancelled;
      seq++;
      _tokenController.add(
        InferenceTokenEvent(
          sessionId: sessionId,
          seq: seq,
          token: '',
          isDone: true,
          isStopped: isCancelled,
          error: isCancelled ? null : _formatDioError(e),
        ),
      );
    } catch (e) {
      seq++;
      _tokenController.add(
        InferenceTokenEvent(
          sessionId: sessionId,
          seq: seq,
          token: '',
          isDone: true,
          error: 'Remote AI error: $e',
        ),
      );
    } finally {
      if (_activeSessionId == sessionId) {
        _activeCancel = null;
        _activeSessionId = null;
        _activeLineSub = null;
        _activeStreamDone = null;
        _stopRequested = false;
      }
    }
  }

  @visibleForTesting
  static String? extractSseDelta(CustomAiProtocol protocol, String jsonPayload) {
    try {
      final map = jsonDecode(jsonPayload) as Map<String, dynamic>;
      switch (protocol) {
        case CustomAiProtocol.openAiCompatible:
          final choices = map['choices'] as List<dynamic>?;
          if (choices == null || choices.isEmpty) return null;
          final first = choices.first as Map<String, dynamic>;
          final delta = first['delta'] as Map<String, dynamic>?;
          if (delta != null) {
            return delta['content'] as String?;
          }
          final msg = first['message'] as Map<String, dynamic>?;
          return msg?['content'] as String?;
        case CustomAiProtocol.gemini:
          final candidates = map['candidates'] as List<dynamic>?;
          if (candidates == null || candidates.isEmpty) return null;
          final content =
              (candidates.first as Map<String, dynamic>)['content']
                  as Map<String, dynamic>?;
          final parts = content?['parts'] as List<dynamic>?;
          if (parts == null || parts.isEmpty) return null;
          final buf = StringBuffer();
          for (final p in parts) {
            final text = (p as Map<String, dynamic>)['text'] as String?;
            if (text != null) buf.write(text);
          }
          return buf.isEmpty ? null : buf.toString();
        case CustomAiProtocol.anthropic:
          if (map['type'] != 'content_block_delta') return null;
          final delta = map['delta'] as Map<String, dynamic>?;
          if (delta?['type'] != 'text_delta') return null;
          return delta?['text'] as String?;
      }
    } catch (_) {
      return null;
    }
  }

  static String _formatDioError(DioException e) {
    final code = e.response?.statusCode;
    if (code == 401 || code == 403) {
      return 'Authentication failed ($code). Check your API key.';
    }
    if (code == 404) {
      return 'Endpoint or model not found (404). Check Base URL and Model ID.';
    }
    if (code == 429) {
      return 'Rate limit or quota exceeded (429). Wait a moment or switch models.';
    }
    if (e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout) {
      return 'Network unreachable. Check your internet connection or switch to an offline model.';
    }
    final detail = e.response?.data?.toString();
    if (detail != null && detail.isNotEmpty) {
      return 'API error ($code): ${detail.length > 140 ? detail.substring(0, 140) : detail}';
    }
    return e.message ?? 'Remote AI request failed.';
  }
}
