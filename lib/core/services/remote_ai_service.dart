import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../data/models/entities.dart';
import '../ai/prompt_builder.dart';
import 'app_logger.dart';
import 'native_bridge.dart';

class CustomAiPreset {
  const CustomAiPreset({
    required this.id,
    required this.label,
    required this.protocol,
    required this.baseUrl,
    required this.defaultModelId,
    required this.subtitle,
  });

  final String id;
  final String label;
  final CustomAiProtocol protocol;
  final String baseUrl;
  final String defaultModelId;
  final String subtitle;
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

  Stream<InferenceTokenEvent> get tokenStream => _tokenController.stream;
  bool get isStreaming => _activeCancel != null && !_activeCancel!.isCancelled;

  static const List<CustomAiPreset> presets = [
    CustomAiPreset(
      id: 'openai',
      label: 'OpenAI',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.openai.com/v1',
      defaultModelId: 'gpt-4o-mini',
      subtitle: 'GPT-4o mini, GPT-4.1, o3-mini',
    ),
    CustomAiPreset(
      id: 'gemini',
      label: 'Google Gemini',
      protocol: CustomAiProtocol.gemini,
      baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
      defaultModelId: 'gemini-2.5-flash',
      subtitle: 'Gemini 2.5 Flash / Pro',
    ),
    CustomAiPreset(
      id: 'anthropic',
      label: 'Anthropic Claude',
      protocol: CustomAiProtocol.anthropic,
      baseUrl: 'https://api.anthropic.com/v1',
      defaultModelId: 'claude-sonnet-4-6',
      subtitle: 'Claude Sonnet / Haiku',
    ),
    CustomAiPreset(
      id: 'openrouter',
      label: 'OpenRouter',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://openrouter.ai/api/v1',
      defaultModelId: 'qwen/qwen-2.5-coder-32b-instruct',
      subtitle: 'Multi-provider gateway',
    ),
    CustomAiPreset(
      id: 'groq',
      label: 'Groq',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'https://api.groq.com/openai/v1',
      defaultModelId: 'llama-3.3-70b-versatile',
      subtitle: 'Ultra-fast Llama / Qwen',
    ),
    CustomAiPreset(
      id: 'custom_url',
      label: 'Custom URL',
      protocol: CustomAiProtocol.openAiCompatible,
      baseUrl: 'http://192.168.1.10:11434/v1',
      defaultModelId: 'qwen2.5-coder:7b',
      subtitle: 'Local Ollama, LM Studio, vLLM',
    ),
  ];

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
          final resp = await _dio.get<Map<String, dynamic>>(
            '$cleanBase/models',
            options: Options(
              headers: {
                if (cleanKey.isNotEmpty) 'Authorization': 'Bearer $cleanKey',
              },
            ),
          );
          final data = resp.data?['data'] as List<dynamic>? ?? const [];
          return data
              .map((e) => (e as Map<String, dynamic>)['id'] as String? ?? '')
              .where((id) => id.isNotEmpty)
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

    final split = PromptBuilder.splitSystemAndUser(prompt);
    final cleanBase = normalizeBaseUrl(provider.baseUrl);
    final cleanKey = apiKey.trim();

    unawaited(
      _runStream(
        sessionId: sessionId,
        provider: provider,
        cleanBase: cleanBase,
        cleanKey: cleanKey,
        systemPrompt: split.system,
        userPrompt: split.user,
        maxTokens: maxTokens,
        cancelToken: cancelToken,
      ),
    );
    return true;
  }

  void stopStream() {
    final token = _activeCancel;
    if (token != null && !token.isCancelled) {
      token.cancel('Stopped by user');
    }
    _activeCancel = null;
  }

  Future<void> _runStream({
    required String sessionId,
    required CustomAiProvider provider,
    required String cleanBase,
    required String cleanKey,
    required String systemPrompt,
    required String userPrompt,
    required int maxTokens,
    required CancelToken cancelToken,
  }) async {
    var seq = 0;
    try {
      final Response<ResponseBody> response;
      switch (provider.protocol) {
        case CustomAiProtocol.openAiCompatible:
          final messages = <Map<String, String>>[
            if (systemPrompt.isNotEmpty)
              {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ];
          response = await _dio.post<ResponseBody>(
            '$cleanBase/chat/completions',
            data: {
              'model': provider.modelId,
              'messages': messages,
              'max_tokens': maxTokens,
              'temperature': 0.2,
              'stream': true,
            },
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
            data: {
              if (systemPrompt.isNotEmpty)
                'systemInstruction': {
                  'parts': [
                    {'text': systemPrompt},
                  ],
                },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': userPrompt},
                  ],
                },
              ],
              'generationConfig': {
                'maxOutputTokens': maxTokens,
                'temperature': 0.2,
              },
            },
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: {'Content-Type': 'application/json'},
            ),
          );
        case CustomAiProtocol.anthropic:
          response = await _dio.post<ResponseBody>(
            '$cleanBase/messages',
            data: {
              'model': provider.modelId,
              'max_tokens': maxTokens,
              if (systemPrompt.isNotEmpty) 'system': systemPrompt,
              'messages': [
                {'role': 'user', 'content': userPrompt},
              ],
              'stream': true,
            },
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

      await for (final line in lines) {
        if (cancelToken.isCancelled) break;
        final trimmed = line.trim();
        if (!trimmed.startsWith('data:')) continue;
        final payload = trimmed.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;

        final delta = extractSseDelta(provider.protocol, payload);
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
      }

      seq++;
      _tokenController.add(
        InferenceTokenEvent(
          sessionId: sessionId,
          seq: seq,
          token: '',
          isDone: true,
          isStopped: cancelToken.isCancelled,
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
