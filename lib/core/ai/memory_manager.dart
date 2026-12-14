import '../../data/models/entities.dart';

/// Manages lightweight on-device persistent memory:
/// 1) Explicit user preference/rule facts stored in SQLite (`memories`),
/// 2) Per-thread rolling summaries (`projects.memory_summary`) of older turns
///    that exceed the immediate sliding window.
class MemoryManager {
  static final _rememberRe = RegExp(
    r'^(?:please\s+)?(?:remember\s+(?:that\s+)?|always\s+use\s+|never\s+use\s+|i\s+prefer\s+|use\s+my\s+preference[:\s]+)(.+)$',
    caseSensitive: false,
  );

  /// Extracts explicit preference/rule statements from [userPrompt] without
  /// running an extra LLM call.
  static List<MemoryFact> extractExplicitFacts(
    String userPrompt, {
    String? projectId,
  }) {
    final facts = <MemoryFact>[];
    final now = DateTime.now();
    for (final rawLine in userPrompt.split('\n')) {
      final line = rawLine.trim();
      if (line.length < 6 || line.length > 220) continue;
      final match = _rememberRe.firstMatch(line);
      if (match == null) continue;
      final clean = line.replaceAll(RegExp(r'\s+'), ' ').trim();
      final id = 'mem_${clean.toLowerCase().hashCode.abs()}';
      facts.add(
        MemoryFact(
          id: id,
          scope: projectId == null ? MemoryScope.global : MemoryScope.project,
          projectId: projectId,
          fact: clean,
          source: 'auto',
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    return facts;
  }

  /// Compacts [olderMessages] into a bounded ~[maxChars] rolling digest so
  /// 20+ message conversations retain early decisions even on 4 GB models.
  static String buildRollingSummary({
    required List<ChatMessage> olderMessages,
    String existingSummary = '',
    int maxChars = 1000,
  }) {
    final bullets = <String>[];
    if (existingSummary.trim().isNotEmpty) {
      for (final line in existingSummary.split('\n')) {
        final t = line.trim();
        if (t.isNotEmpty) bullets.add(t);
      }
    }

    for (final msg in olderMessages) {
      final content = msg.content.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (content.isEmpty) continue;
      final prefix = msg.role == 'user' ? 'User' : 'AI';
      final snippet = content.length > 110
          ? '${content.substring(0, 107)}...'
          : content;
      final filesNote = msg.writtenFiles.isNotEmpty
          ? ' [files: ${msg.writtenFiles.take(4).join(", ")}]'
          : '';
      final bullet = '- $prefix: $snippet$filesNote';
      if (!bullets.contains(bullet)) {
        bullets.add(bullet);
      }
    }

    if (bullets.isEmpty) return '';

    // Keep most recent bullets within maxChars.
    final kept = <String>[];
    var used = 0;
    for (var i = bullets.length - 1; i >= 0; i--) {
      final b = bullets[i];
      if (used + b.length + 1 > maxChars && kept.isNotEmpty) break;
      kept.insert(0, b);
      used += b.length + 1;
    }
    return kept.join('\n');
  }

  /// Formats global/project facts + optional rolling summary for prompt injection.
  static String formatMemoryBlock({
    required List<MemoryFact> facts,
    String rollingSummary = '',
    int maxChars = 1200,
  }) {
    final buf = StringBuffer();
    if (facts.isNotEmpty) {
      buf.writeln('Saved memory:');
      for (final f in facts.take(12)) {
        final line = '- ${f.fact}';
        if (buf.length + line.length + 2 > maxChars) break;
        buf.writeln(line);
      }
    }
    final summary = rollingSummary.trim();
    if (summary.isNotEmpty && buf.length + 40 < maxChars) {
      if (buf.isNotEmpty) buf.writeln();
      buf.writeln('Earlier thread summary:');
      for (final line in summary.split('\n')) {
        if (buf.length + line.length + 2 > maxChars) break;
        buf.writeln(line);
      }
    }
    return buf.toString().trim();
  }
}
