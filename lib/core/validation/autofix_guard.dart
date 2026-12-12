import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Caps "Fix Automatically" retries at 2 attempts with error-hash deduplication
/// so small 1.5B models do not loop endlessly on the exact same error.
class AutoFixGuard {
  AutoFixGuard({this.maxRetries = 2});

  final int maxRetries;
  final Map<String, int> _errorCounts = {};

  bool canAttemptFix(String errorText) {
    final hash = _hashError(errorText);
    final count = _errorCounts[hash] ?? 0;
    return count < maxRetries;
  }

  void recordAttempt(String errorText) {
    final hash = _hashError(errorText);
    _errorCounts[hash] = (_errorCounts[hash] ?? 0) + 1;
  }

  int attemptsFor(String errorText) => _errorCounts[_hashError(errorText)] ?? 0;

  void reset() => _errorCounts.clear();

  String _hashError(String errorText) {
    final normalized = errorText.trim().toLowerCase().replaceAll(
      RegExp(r'\s+'),
      ' ',
    );
    return sha256.convert(utf8.encode(normalized)).toString().substring(0, 16);
  }
}
