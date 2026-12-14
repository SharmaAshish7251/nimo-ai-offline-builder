import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

class SecureVault {
  SecureVault({
    FlutterSecureStorage? storage,
    LocalAuthentication? localAuth,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _localAuth = localAuth ?? LocalAuthentication();

  final FlutterSecureStorage _storage;
  final LocalAuthentication _localAuth;

  static const _hfTokenKey = 'nimo_hf_token';
  static const _githubTokenKey = 'nimo_github_token';
  static const _githubUserKey = 'nimo_github_user';
  static const _vercelTokenKey = 'nimo_vercel_token';
  static const _vercelUserKey = 'nimo_vercel_user';
  static const _keystorePasswordKey = 'nimo_release_keystore_pw';
  static const _biometricGateKey = 'nimo_biometric_gate_enabled';

  Future<bool> isBiometricGateEnabled() async {
    return (await _storage.read(key: _biometricGateKey)) == 'true';
  }

  Future<void> setBiometricGateEnabled(bool enabled) async {
    await _storage.write(
      key: _biometricGateKey,
      value: enabled ? 'true' : 'false',
    );
  }

  Future<bool> authenticateIfRequired({
    required String reason,
    bool forcePrompt = false,
  }) async {
    final enabled = forcePrompt || await isBiometricGateEnabled();
    if (!enabled) return true;

    try {
      final supported = await _localAuth.isDeviceSupported();
      if (!supported) return true;
      return await _localAuth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
    } on PlatformException {
      return false;
    } on LocalAuthException {
      return false;
    }
  }

  Future<void> saveHuggingFaceToken(String? token) =>
      _writeOrDelete(_hfTokenKey, token);

  Future<String?> readHuggingFaceToken() => _storage.read(key: _hfTokenKey);

  Future<void> saveGitHubAuth({required String token, required String login}) async {
    await _storage.write(key: _githubTokenKey, value: token);
    await _storage.write(key: _githubUserKey, value: login);
  }

  Future<({String? token, String? login})> readGitHubAuth() async {
    return (
      token: await _storage.read(key: _githubTokenKey),
      login: await _storage.read(key: _githubUserKey),
    );
  }

  Future<void> disconnectGitHub() async {
    await _storage.delete(key: _githubTokenKey);
    await _storage.delete(key: _githubUserKey);
  }

  Future<void> saveVercelAuth({required String token, required String login}) async {
    await _storage.write(key: _vercelTokenKey, value: token);
    await _storage.write(key: _vercelUserKey, value: login);
  }

  Future<({String? token, String? login})> readVercelAuth() async {
    return (
      token: await _storage.read(key: _vercelTokenKey),
      login: await _storage.read(key: _vercelUserKey),
    );
  }

  Future<void> disconnectVercel() async {
    await _storage.delete(key: _vercelTokenKey);
    await _storage.delete(key: _vercelUserKey);
  }

  Future<void> saveKeystorePassword(String password) =>
      _storage.write(key: _keystorePasswordKey, value: password);

  Future<String?> readKeystorePassword() =>
      _storage.read(key: _keystorePasswordKey);

  static String _customAiKeyName(String providerId) =>
      'nimo_custom_ai_key_$providerId';

  Future<void> saveCustomAiKey(String providerId, String? apiKey) =>
      _writeOrDelete(_customAiKeyName(providerId), apiKey);

  Future<String?> readCustomAiKey(String providerId) =>
      _storage.read(key: _customAiKeyName(providerId));

  Future<void> deleteCustomAiKey(String providerId) =>
      _storage.delete(key: _customAiKeyName(providerId));

  Future<void> _writeOrDelete(String key, String? value) async {
    if (value == null || value.trim().isEmpty) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: value.trim());
    }
  }
}
