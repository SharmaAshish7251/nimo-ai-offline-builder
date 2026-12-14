import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:url_launcher/url_launcher.dart';

typedef OAuthLauncher = Future<bool> Function(Uri url);

/// Handles OpenRouter OAuth PKCE sign-in using an ephemeral local loopback
/// HTTP listener (`http://127.0.0.1:<port>/callback`) and `url_launcher`.
class OpenRouterOAuthService {
  OpenRouterOAuthService._({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  static final OpenRouterOAuthService instance = OpenRouterOAuthService._();

  @visibleForTesting
  factory OpenRouterOAuthService.forTest(Dio dio) =>
      OpenRouterOAuthService._(dio: dio);

  final Dio _dio;
  HttpServer? _activeServer;
  Completer<String?>? _pendingCode;

  bool get isInProgress => _pendingCode != null && !_pendingCode!.isCompleted;

  /// Cancels any ongoing OAuth callback wait and closes the loopback server.
  Future<void> cancel() async {
    final pending = _pendingCode;
    if (pending != null && !pending.isCompleted) {
      pending.complete(null);
    }
    _pendingCode = null;
    await _closeServer();
  }

  /// Generates a URL-safe random PKCE `code_verifier` (length >= 43).
  @visibleForTesting
  static String generateCodeVerifier([int length = 64]) {
    const charset =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';
    final rng = Random.secure();
    final chars = List<String>.generate(
      length,
      (_) => charset[rng.nextInt(charset.length)],
    );
    return chars.join();
  }

  /// Computes RFC 7636 `S256` `code_challenge` from [verifier].
  @visibleForTesting
  static String computeCodeChallenge(String verifier) {
    final digest = sha256.convert(ascii.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  /// Builds the OpenRouter PKCE authorization URL.
  @visibleForTesting
  static Uri buildAuthorizeUri({
    required String callbackUrl,
    required String codeChallenge,
  }) {
    return Uri.https('openrouter.ai', '/auth', {
      'callback_url': callbackUrl,
      'code_challenge': codeChallenge,
      'code_challenge_method': 'S256',
    });
  }

  /// Exchanges an OpenRouter authorization [code] + [codeVerifier] for an API key.
  @visibleForTesting
  Future<String> exchangeCodeForKey({
    required String code,
    required String codeVerifier,
  }) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      'https://openrouter.ai/api/v1/auth/keys',
      data: {
        'code': code,
        'code_verifier': codeVerifier,
        'code_challenge_method': 'S256',
      },
      options: Options(
        headers: const {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      ),
    );
    final data = resp.data ?? const <String, dynamic>{};
    final key = (data['key'] as String?)?.trim() ?? '';
    if (key.isEmpty) {
      throw StateError('OpenRouter did not return an API key.');
    }
    return key;
  }

  /// Opens the browser for OpenRouter sign-in and waits for the loopback PKCE callback.
  /// Returns `null` if cancelled by user, or throws on failure/timeout.
  Future<String?> authenticateWithBrowser({
    OAuthLauncher? launcher,
    Duration timeout = const Duration(minutes: 3),
  }) async {
    await cancel();

    final verifier = generateCodeVerifier();
    final challenge = computeCodeChallenge(verifier);
    final codeCompleter = Completer<String?>();
    _pendingCode = codeCompleter;

    final server = await shelf_io.serve((shelf.Request req) {
      if (req.url.path == 'callback' || req.url.path.isEmpty) {
        final error = req.url.queryParameters['error'];
        final code = req.url.queryParameters['code'];
        if (!codeCompleter.isCompleted) {
          if (error != null && error.isNotEmpty) {
            codeCompleter.completeError(
              StateError('OpenRouter sign-in error: $error'),
            );
          } else if (code != null && code.trim().isNotEmpty) {
            codeCompleter.complete(code.trim());
          }
        }
        const html = '''
<!doctype html>
<html>
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width,initial-scale=1" />
    <title>Nimo AI Connected</title>
    <style>
      body{font-family:system-ui,sans-serif;background:#0f172a;color:#f8fafc;display:flex;min-height:100vh;align-items:center;justify-content:center;margin:0;padding:24px;text-align:center}
      .card{max-width:380px;background:#1e293b;border:1px solid #334155;border-radius:16px;padding:24px}
      h2{margin:0 0 8px;font-size:20px;color:#38bdf8}
      p{margin:0;color:#cbd5e1;font-size:14px;line-height:1.5}
    </style>
  </head>
  <body>
    <div class="card">
      <h2>Connected to Nimo AI</h2>
      <p>Your OpenRouter key was received safely. You can close this browser tab and return to Nimo AI.</p>
    </div>
  </body>
</html>''';
        return shelf.Response.ok(
          html,
          headers: const {'content-type': 'text/html; charset=utf-8'},
        );
      }
      return shelf.Response.notFound('Not found');
    }, InternetAddress.loopbackIPv4, 0);

    _activeServer = server;
    final callbackUrl = 'http://127.0.0.1:${server.port}/callback';
    final authUri = buildAuthorizeUri(
      callbackUrl: callbackUrl,
      codeChallenge: challenge,
    );

    try {
      final launched =
          await (launcher?.call(authUri) ??
              launchUrl(authUri, mode: LaunchMode.externalApplication));
      if (!launched) {
        throw StateError('Could not launch browser for OpenRouter login.');
      }

      final code = await codeCompleter.future.timeout(
        timeout,
        onTimeout: () =>
            throw TimeoutException('Timed out waiting for OpenRouter sign-in.'),
      );
      if (code == null || code.isEmpty) {
        return null;
      }
      return await exchangeCodeForKey(code: code, codeVerifier: verifier);
    } finally {
      _pendingCode = null;
      await _closeServer();
    }
  }

  Future<void> _closeServer() async {
    final s = _activeServer;
    _activeServer = null;
    if (s != null) {
      await s.close(force: true);
    }
  }
}
