import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../security/path_guard.dart';

class WebPreviewService {
  WebPreviewService._();
  static final WebPreviewService instance = WebPreviewService._();

  HttpServer? _tempBrowserServer;
  String? _servedProjectRoot;

  static String virtualOriginFor(String projectId) =>
      'https://$projectId.nimo.local';

  static String virtualEntryUrl(String projectId, {String page = 'index.html'}) {
    final cleanPage = PathGuard.sanitizeRelativeRoute(page);
    return '${virtualOriginFor(projectId)}/$cleanPage';
  }

  /// Serves files inside [projectRoot] via `flutter_inappwebview` `shouldInterceptRequest`
  /// on an isolated per-project virtual origin (`https://<project_id>.nimo.local/`).
  Future<WebResourceResponse?> interceptRequest({
    required String projectId,
    required String projectRoot,
    required WebResourceRequest request,
    String? carryOverAccentHex,
  }) async {
    final uri = request.url;
    final expectedHost = '$projectId.nimo.local';
    if (uri.host != expectedHost) {
      // Block any accidental external CDN requests cleanly
      return WebResourceResponse(
        contentType: 'text/plain',
        data: Uint8List(0),
        statusCode: 403,
        reasonPhrase: 'Blocked offline',
        headers: _securityHeaders(expectedHost),
      );
    }

    final rel = PathGuard.sanitizeRelativeRoute(uri.path);
    if (rel == 'vendor/lucide-icons.js') {
      final vendor = await rootBundle.load('assets/vendor/lucide-icons.js');
      return WebResourceResponse(
        contentType: 'application/javascript',
        data: vendor.buffer.asUint8List(),
        statusCode: 200,
        reasonPhrase: 'OK',
        headers: _securityHeaders(expectedHost),
      );
    }

    try {
      final file = PathGuard.resolveSafeFile(
        projectRoot: projectRoot,
        relativePath: rel,
      );
      if (!file.existsSync()) {
        return WebResourceResponse(
          contentType: 'text/html',
          data: Uint8List.fromList(
            utf8.encode('<h3>File not found: $rel</h3>'),
          ),
          statusCode: 404,
          reasonPhrase: 'Not Found',
          headers: _securityHeaders(expectedHost),
        );
      }

      var bytes = await file.readAsBytes();
      final mime = _mimeTypeFor(rel);

      if (rel.toLowerCase().endsWith('.html') && carryOverAccentHex != null) {
        final html = utf8.decode(bytes, allowMalformed: true);
        final injected = _injectThemeAccent(html, carryOverAccentHex);
        bytes = Uint8List.fromList(utf8.encode(injected));
      }

      return WebResourceResponse(
        contentType: mime,
        data: bytes,
        statusCode: 200,
        reasonPhrase: 'OK',
        headers: _securityHeaders(expectedHost),
      );
    } on PathSecurityException {
      return WebResourceResponse(
        contentType: 'text/plain',
        data: Uint8List.fromList(utf8.encode('Blocked path traversal')),
        statusCode: 403,
        reasonPhrase: 'Forbidden',
        headers: _securityHeaders(expectedHost),
      );
    }
  }

  /// Temporary loopback HTTP server strictly for the user-initiated "Open in browser" action.
  Future<Uri> startTemporaryBrowserServer({required String projectRoot}) async {
    await stopTemporaryBrowserServer();
    _servedProjectRoot = projectRoot;

    final handler = shelf.Pipeline().addHandler((shelf.Request req) async {
      final rel = PathGuard.sanitizeRelativeRoute(req.url.path);
      if (rel == 'vendor/lucide-icons.js') {
        final vendor = await rootBundle.load('assets/vendor/lucide-icons.js');
        return shelf.Response.ok(
          vendor.buffer.asUint8List(),
          headers: {'content-type': 'application/javascript; charset=utf-8'},
        );
      }
      try {
        final file = PathGuard.resolveSafeFile(
          projectRoot: _servedProjectRoot!,
          relativePath: rel,
        );
        if (!file.existsSync()) {
          return shelf.Response.notFound('Not found');
        }
        return shelf.Response.ok(
          await file.readAsBytes(),
          headers: {'content-type': '${_mimeTypeFor(rel)}; charset=utf-8'},
        );
      } on PathSecurityException {
        return shelf.Response.forbidden('Forbidden');
      }
    });

    _tempBrowserServer = await shelf_io.serve(
      handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    return Uri.parse('http://127.0.0.1:${_tempBrowserServer!.port}/index.html');
  }

  Future<void> stopTemporaryBrowserServer() async {
    await _tempBrowserServer?.close(force: true);
    _tempBrowserServer = null;
    _servedProjectRoot = null;
  }

  static bool isBlockedExternalScheme(Uri? uri) {
    if (uri == null) return false;
    const blocked = {'intent', 'file', 'content', 'tel', 'mailto', 'sms'};
    return blocked.contains(uri.scheme.toLowerCase());
  }

  Map<String, String> _securityHeaders(String host) => {
    'Content-Security-Policy':
        "default-src 'self' https://$host 'unsafe-inline' 'unsafe-eval'; "
        "connect-src 'none'; object-src 'none'; img-src 'self' data: blob:;",
    'X-Content-Type-Options': 'nosniff',
  };

  String _injectThemeAccent(String html, String hex) {
    final styleTag = '<style>:root{--nimo-accent:$hex !important;}</style>';
    if (html.contains('</head>')) {
      return html.replaceFirst('</head>', '$styleTag</head>');
    }
    return '$styleTag$html';
  }

  String _mimeTypeFor(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.html') || lower.endsWith('.htm')) return 'text/html';
    if (lower.endsWith('.css')) return 'text/css';
    if (lower.endsWith('.js') || lower.endsWith('.mjs')) {
      return 'application/javascript';
    }
    if (lower.endsWith('.json')) return 'application/json';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    return 'text/plain';
  }
}
