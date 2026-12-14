import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../security/secret_scanner.dart';
import '../security/secure_vault.dart';

class GitHubDeviceCode {
  const GitHubDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresIn,
    required this.intervalSeconds,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final int expiresIn;
  final int intervalSeconds;
}

class PublishResult {
  const PublishResult({
    required this.success,
    required this.url,
    required this.message,
    this.secretFindings = const [],
  });

  final bool success;
  final String url;
  final String message;
  final List<SecretFinding> secretFindings;
}

/// Lightweight pure-HTTPS client for GitHub Push & Vercel Live Deploy (<5 MB RAM, 0 CLI binaries).
class PublishService {
  PublishService({Dio? dio, SecureVault? vault})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 40),
            ),
          ),
      _vault = vault ?? SecureVault();

  final Dio _dio;
  final SecureVault _vault;

  /// Replace with your registered GitHub OAuth App Client ID for Device Flow.
  static const githubClientId = String.fromEnvironment(
    'NIMO_GITHUB_CLIENT_ID',
    defaultValue: 'Ov23liNimoAiDeviceClient',
  );

  Future<GitHubDeviceCode> startGitHubDeviceFlow() async {
    final resp = await _dio.post<Map<String, dynamic>>(
      'https://github.com/login/device/code',
      data: {'client_id': githubClientId, 'scope': 'repo'},
      options: Options(headers: {'Accept': 'application/json'}),
    );
    final data = resp.data ?? {};
    return GitHubDeviceCode(
      deviceCode: data['device_code'] as String,
      userCode: data['user_code'] as String,
      verificationUri:
          (data['verification_uri'] as String?) ??
          'https://github.com/login/device',
      expiresIn: (data['expires_in'] as num?)?.toInt() ?? 900,
      intervalSeconds: (data['interval'] as num?)?.toInt() ?? 5,
    );
  }

  Future<({bool connected, String? login, String? error})>
  pollGitHubDeviceToken(GitHubDeviceCode code) async {
    final resp = await _dio.post<Map<String, dynamic>>(
      'https://github.com/login/oauth/access_token',
      data: {
        'client_id': githubClientId,
        'device_code': code.deviceCode,
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
      },
      options: Options(headers: {'Accept': 'application/json'}),
    );
    final data = resp.data ?? {};
    final token = data['access_token'] as String?;
    if (token != null && token.isNotEmpty) {
      return connectGitHubWithToken(token);
    }
    return (
      connected: false,
      login: null,
      error: (data['error'] as String?) ?? 'authorization_pending',
    );
  }

  Future<({bool connected, String? login, String? error})>
  connectGitHubWithToken(String token) async {
    try {
      final me = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/user',
        options: Options(
          headers: {
            'Authorization': 'Bearer ${token.trim()}',
            'Accept': 'application/vnd.github+json',
          },
        ),
      );
      final login = me.data?['login'] as String?;
      if (login == null) {
        return (connected: false, login: null, error: 'Invalid GitHub user.');
      }
      await _vault.saveGitHubAuth(token: token.trim(), login: login);
      return (connected: true, login: login, error: null);
    } on DioException catch (e) {
      return (
        connected: false,
        login: null,
        error: e.response?.statusMessage ?? e.message ?? 'GitHub auth failed',
      );
    }
  }

  Future<({bool connected, String? login, String? error})>
  connectVercelWithToken(String token) async {
    try {
      final me = await _dio.get<Map<String, dynamic>>(
        'https://api.vercel.com/v2/user',
        options: Options(headers: {'Authorization': 'Bearer ${token.trim()}'}),
      );
      final user = me.data?['user'] as Map<String, dynamic>?;
      final username =
          (user?['username'] as String?) ?? (user?['email'] as String?);
      if (username == null) {
        return (connected: false, login: null, error: 'Invalid Vercel token.');
      }
      await _vault.saveVercelAuth(token: token.trim(), login: username);
      return (connected: true, login: username, error: null);
    } on DioException catch (e) {
      return (
        connected: false,
        login: null,
        error: e.response?.statusMessage ?? e.message ?? 'Vercel auth failed',
      );
    }
  }

  Future<PublishResult> pushToGitHub({
    required String repoName,
    required bool isPrivate,
    required String commitMessage,
    required Map<String, String> files,
    String branch = 'main',
  }) async {
    final secrets = SecretScanner.scanFiles(files);
    if (secrets.isNotEmpty) {
      return PublishResult(
        success: false,
        url: '',
        message: 'Upload blocked: potential secrets detected in project files.',
        secretFindings: secrets,
      );
    }

    final auth = await _vault.readGitHubAuth();
    if (auth.token == null || auth.login == null) {
      return const PublishResult(
        success: false,
        url: '',
        message: 'GitHub account not connected.',
      );
    }

    final headers = {
      'Authorization': 'Bearer ${auth.token}',
      'Accept': 'application/vnd.github+json',
    };
    final owner = auth.login!;

    try {
      // Ensure repo exists (create with auto_init if missing)
      var targetBranch = branch;
      final repoResp = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$owner/$repoName',
        options: Options(
          headers: headers,
          validateStatus: (s) => s == 200 || s == 404,
        ),
      );
      if (repoResp.statusCode == 404) {
        final createdResp = await _dio.post<Map<String, dynamic>>(
          'https://api.github.com/user/repos',
          data: {
            'name': repoName,
            'private': isPrivate,
            'auto_init': true,
            'description': 'Built locally on Android with Nimo AI',
          },
          options: Options(headers: headers),
        );
        targetBranch =
            (createdResp.data?['default_branch'] as String?) ?? branch;
      } else {
        targetBranch = (repoResp.data?['default_branch'] as String?) ?? branch;
      }

      // Fetch base branch ref (handle empty repository cleanly)
      var refResp = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$owner/$repoName/git/ref/heads/$targetBranch',
        options: Options(
          headers: headers,
          validateStatus: (s) => s == 200 || s == 404 || s == 409,
        ),
      );
      if (refResp.statusCode != 200 && files.isNotEmpty) {
        final seedEntry = files.entries.first;
        await _dio.put<Map<String, dynamic>>(
          'https://api.github.com/repos/$owner/$repoName/contents/${seedEntry.key}',
          data: {
            'message': commitMessage,
            'content': base64Encode(utf8.encode(seedEntry.value)),
            'branch': targetBranch,
          },
          options: Options(headers: headers),
        );
        refResp = await _dio.get<Map<String, dynamic>>(
          'https://api.github.com/repos/$owner/$repoName/git/ref/heads/$targetBranch',
          options: Options(headers: headers),
        );
      }

      final parentSha =
          (refResp.data?['object'] as Map<String, dynamic>)['sha'] as String;
      final commitResp = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$owner/$repoName/git/commits/$parentSha',
        options: Options(headers: headers),
      );
      final baseTreeSha =
          (commitResp.data?['tree'] as Map<String, dynamic>)['sha'] as String;

      // Upload blobs
      final treeEntries = <Map<String, String>>[];
      for (final entry in files.entries) {
        final blobResp = await _dio.post<Map<String, dynamic>>(
          'https://api.github.com/repos/$owner/$repoName/git/blobs',
          data: {
            'content': base64Encode(utf8.encode(entry.value)),
            'encoding': 'base64',
          },
          options: Options(headers: headers),
        );
        treeEntries.add({
          'path': entry.key,
          'mode': '100644',
          'type': 'blob',
          'sha': blobResp.data!['sha'] as String,
        });
      }

      // Create tree + commit + update branch ref
      final treeResp = await _dio.post<Map<String, dynamic>>(
        'https://api.github.com/repos/$owner/$repoName/git/trees',
        data: {'base_tree': baseTreeSha, 'tree': treeEntries},
        options: Options(headers: headers),
      );
      final newCommitResp = await _dio.post<Map<String, dynamic>>(
        'https://api.github.com/repos/$owner/$repoName/git/commits',
        data: {
          'message': commitMessage,
          'tree': treeResp.data!['sha'] as String,
          'parents': [parentSha],
        },
        options: Options(headers: headers),
      );
      await _dio.patch<Map<String, dynamic>>(
        'https://api.github.com/repos/$owner/$repoName/git/refs/heads/$targetBranch',
        data: {'sha': newCommitResp.data!['sha'] as String},
        options: Options(headers: headers),
      );

      final htmlUrl = 'https://github.com/$owner/$repoName';
      return PublishResult(
        success: true,
        url: htmlUrl,
        message: 'Pushed ${files.length} files to $owner/$repoName',
      );
    } on DioException catch (e) {
      return PublishResult(
        success: false,
        url: '',
        message:
            e.response?.data?.toString() ?? e.message ?? 'GitHub push failed',
      );
    }
  }

  Future<PublishResult> deployToVercel({
    required String projectName,
    required Map<String, String> files,
  }) async {
    final secrets = SecretScanner.scanFiles(files);
    if (secrets.isNotEmpty) {
      return PublishResult(
        success: false,
        url: '',
        message: 'Deploy blocked: potential secrets detected in project files.',
        secretFindings: secrets,
      );
    }

    final auth = await _vault.readVercelAuth();
    if (auth.token == null) {
      return const PublishResult(
        success: false,
        url: '',
        message: 'Vercel account not connected.',
      );
    }

    final safeSlug = projectName
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final deployName = safeSlug.isEmpty ? 'nimo-ai-app' : safeSlug;
    final headers = {'Authorization': 'Bearer ${auth.token}'};

    try {
      final manifest = <Map<String, dynamic>>[];
      for (final entry in files.entries) {
        final bytes = utf8.encode(entry.value);
        final digest = sha1.convert(bytes).toString();
        await _dio.post<dynamic>(
          'https://api.vercel.com/v2/files',
          data: Stream.fromIterable([bytes]),
          options: Options(
            headers: {
              ...headers,
              'Content-Type': 'application/octet-stream',
              'Content-Length': bytes.length,
              'x-vercel-digest': digest,
            },
            validateStatus: (s) => s == 200 || s == 201,
          ),
        );
        manifest.add({'file': entry.key, 'sha': digest, 'size': bytes.length});
      }

      final depResp = await _dio.post<Map<String, dynamic>>(
        'https://api.vercel.com/v13/deployments',
        data: {
          'name': deployName,
          'files': manifest,
          'projectSettings': {'framework': null},
          'target': 'production',
        },
        options: Options(headers: headers),
      );
      final depId = depResp.data?['id'] as String?;
      var liveUrl = depResp.data?['url'] as String?;

      if (depId == null) {
        return PublishResult(
          success: false,
          url: '',
          message: 'Vercel did not return a deployment ID.',
        );
      }

      String? finalState;
      for (var i = 0; i < 12; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        final poll = await _dio.get<Map<String, dynamic>>(
          'https://api.vercel.com/v13/deployments/$depId',
          options: Options(headers: headers),
        );
        final state = poll.data?['readyState'] as String?;
        finalState = state;
        liveUrl = (poll.data?['url'] as String?) ?? liveUrl;
        if (state == 'READY') break;
        if (state == 'ERROR' || state == 'CANCELED') {
          return PublishResult(
            success: false,
            url: '',
            message: 'Vercel deployment state: $state',
          );
        }
      }
      if (finalState != 'READY') {
        return PublishResult(
          success: false,
          url: '',
          message:
              'Vercel deployment timed out after polling (state: ${finalState ?? 'UNKNOWN'}).',
        );
      }

      final fullUrl = liveUrl == null
          ? ''
          : (liveUrl.startsWith('https://') ? liveUrl : 'https://$liveUrl');
      return PublishResult(
        success: true,
        url: fullUrl,
        message: 'Live on Vercel!',
      );
    } on DioException catch (e) {
      return PublishResult(
        success: false,
        url: '',
        message:
            e.response?.data?.toString() ?? e.message ?? 'Vercel deploy failed',
      );
    }
  }
}
