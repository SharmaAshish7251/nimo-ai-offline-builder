class SecretFinding {
  const SecretFinding({required this.filePath, required this.kind});

  final String filePath;
  final String kind;
}

class SecretScanner {
  static final List<(String kind, RegExp pattern)> _rules = [
    ('GitHub Classic Token', RegExp(r'ghp_[A-Za-z0-9]{20,}')),
    ('GitHub Fine-Grained Token', RegExp(r'github_pat_[A-Za-z0-9_]{22,}')),
    ('Google / Firebase API Key', RegExp(r'AIza[0-9A-Za-z\-_]{30,}')),
    ('OpenAI / Provider Secret Key', RegExp(r'sk-[A-Za-z0-9]{20,}')),
    ('Stripe Live Secret Key', RegExp(r'sk_live_[A-Za-z0-9]{16,}')),
    ('AWS Access Key ID', RegExp(r'AKIA[0-9A-Z]{16}')),
    (
      'Private Key Block',
      RegExp(r'-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----'),
    ),
    (
      'Hardcoded Keystore Password',
      RegExp(
        r'(storePassword|keyPassword)\s*=\s*["\x27][^"\x27]{4,}["\x27]',
      ),
    ),
  ];

  static List<SecretFinding> scanFiles(Map<String, String> files) {
    final findings = <SecretFinding>[];
    for (final entry in files.entries) {
      for (final (kind, pattern) in _rules) {
        if (pattern.hasMatch(entry.value)) {
          findings.add(SecretFinding(filePath: entry.key, kind: kind));
        }
      }
    }
    return findings;
  }
}
