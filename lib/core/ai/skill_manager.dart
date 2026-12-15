import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';

import '../../data/models/entities.dart';

class SkillSelectionResult {
  const SkillSelectionResult({
    required this.alwaysSkills,
    required this.perTurnSkills,
    required this.appliedSkills,
    required this.cleanedPrompt,
  });

  final List<AiSkill> alwaysSkills;
  final List<AiSkill> perTurnSkills;
  final List<AiSkill> appliedSkills;
  final String cleanedPrompt;

  static SkillSelectionResult empty(String prompt) => SkillSelectionResult(
    alwaysSkills: const [],
    perTurnSkills: const [],
    appliedSkills: const [],
    cleanedPrompt: prompt,
  );
}

class SkillManager {
  static const _stopWords = <String>{
    'the',
    'and',
    'for',
    'with',
    'that',
    'this',
    'from',
    'into',
    'your',
    'when',
    'make',
    'build',
    'create',
    'app',
    'use',
    'using',
    'are',
    'can',
    'you',
    'want',
    'need',
  };

  /// Normalizes any display name or raw slug to agentskills.io format
  /// (`a-z`, `0-9`, `-`, max 64 chars, no leading/trailing hyphen).
  static String sanitizeSlug(String raw) {
    var slug = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9-]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (slug.length > 64) {
      slug = slug.substring(0, 64).replaceAll(RegExp(r'-+$'), '');
    }
    if (slug.isEmpty) return 'custom-skill';
    return slug;
  }

  static String deriveTitleFromSlug(String slug) {
    final parts = slug
        .split('-')
        .where((p) => p.isNotEmpty)
        .map((p) => '${p[0].toUpperCase()}${p.substring(1)}');
    final joined = parts.join(' ');
    return joined.isEmpty ? 'Custom Skill' : joined;
  }

  /// Parses an agentskills.io `SKILL.md` document (YAML frontmatter + Markdown)
  /// or plain Markdown text into an [AiSkill].
  static AiSkill parseSkillMarkdown(
    String raw, {
    SkillSource source = SkillSource.imported,
    String? existingId,
  }) {
    final normalized = raw.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      throw const FormatException('Skill content cannot be empty.');
    }

    final meta = <String, String>{};
    var body = normalized;

    final fmMatch = RegExp(
      r'^---\s*\n([\s\S]*?)\n---\s*(?:\n([\s\S]*))?$',
    ).firstMatch(normalized);

    if (fmMatch != null) {
      final fmBlock = fmMatch.group(1) ?? '';
      body = (fmMatch.group(2) ?? '').trim();
      String? currentKey;
      final buf = StringBuffer();

      void flushKey() {
        if (currentKey != null) {
          meta[currentKey!] = _stripYamlQuotes(buf.toString().trim());
        }
        currentKey = null;
        buf.clear();
      }

      for (final rawLine in fmBlock.split('\n')) {
        final lineTrim = rawLine.trimRight();
        final kvMatch = RegExp(
          r'^([A-Za-z0-9_-]+)\s*:\s*(.*)$',
        ).firstMatch(lineTrim);
        if (kvMatch != null && !rawLine.startsWith(' ') && !rawLine.startsWith('\t')) {
          flushKey();
          currentKey = kvMatch.group(1)!.toLowerCase();
          final val = kvMatch.group(2)!.trim();
          if (val != '|' && val != '>') {
            buf.write(val);
          }
        } else if (currentKey != null &&
            (rawLine.startsWith('  ') || rawLine.startsWith('\t'))) {
          if (buf.isNotEmpty) buf.write(' ');
          buf.write(rawLine.trim());
        }
      }
      flushKey();
    }

    var headingTitle = '';
    if (body.isNotEmpty) {
      final headingMatch = RegExp(r'^#\s+(.+)$', multiLine: true).firstMatch(body);
      if (headingMatch != null) {
        headingTitle = headingMatch.group(1)!.trim();
      }
    }

    final rawName = meta['name']?.trim() ?? '';
    final rawTitle = meta['title']?.trim() ?? '';
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (headingTitle.isNotEmpty
              ? headingTitle
              : (rawName.isNotEmpty
                    ? deriveTitleFromSlug(rawName)
                    : 'Custom Skill'));
    final slug = sanitizeSlug(rawName.isNotEmpty ? rawName : title);

    var description = meta['description']?.trim() ?? '';
    if (description.isEmpty && body.isNotEmpty) {
      final lines = body
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'))
          .take(2)
          .join(' ');
      description = lines.length > 240 ? '${lines.substring(0, 237)}...' : lines;
    }
    if (description.isEmpty) {
      description = 'Custom instructions for $title.';
    }
    if (description.length > 1024) {
      description = description.substring(0, 1024);
    }

    final instructions = body.isNotEmpty ? body : description;
    final triggers =
        (meta['triggers'] ?? meta['keywords'] ?? '').trim();
    final compact = (meta['compact'] ?? '').trim();
    final modeScope = switch ((meta['mode'] ?? '').toLowerCase()) {
      'chat' || 'chats' => SkillModeScope.chat,
      'both' || 'all' => SkillModeScope.both,
      _ => SkillModeScope.builder,
    };
    final activation = switch ((meta['activation'] ?? '').toLowerCase()) {
      'always' || 'pinned' => SkillActivation.always,
      'manual' => SkillActivation.manual,
      _ => SkillActivation.auto,
    };
    final frameworkFilter = (meta['framework'] ?? 'all').trim().toLowerCase();

    final now = DateTime.now();
    return AiSkill(
      id: existingId ?? 'skill_${slug}_${now.microsecondsSinceEpoch}',
      slug: slug,
      title: title,
      description: description,
      triggerKeywords: triggers,
      instructions: instructions,
      compactInstructions: compact,
      modeScope: modeScope,
      frameworkFilter: frameworkFilter.isEmpty ? 'all' : frameworkFilter,
      activation: activation,
      source: source,
      isEnabled: true,
      createdAt: now,
      updatedAt: now,
    );
  }

  static String _stripYamlQuotes(String value) {
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      return value.substring(1, value.length - 1).trim();
    }
    return value;
  }

  static String _escapeYamlString(String value) {
    final singleLine = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    final escaped = singleLine.replaceAll('"', '\\"');
    return '"$escaped"';
  }

  /// Exports [skill] as a valid agentskills.io `SKILL.md` file.
  static String toSkillMarkdown(AiSkill skill) {
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: ${sanitizeSlug(skill.slug)}')
      ..writeln('description: ${_escapeYamlString(skill.description)}')
      ..writeln('title: ${_escapeYamlString(skill.title)}')
      ..writeln('mode: ${skill.modeScope.name}')
      ..writeln('framework: ${skill.frameworkFilter}')
      ..writeln('activation: ${skill.activation.name}');
    if (skill.triggerKeywords.trim().isNotEmpty) {
      buf.writeln('triggers: ${_escapeYamlString(skill.triggerKeywords)}');
    }
    if (skill.compactInstructions.trim().isNotEmpty) {
      buf.writeln('compact: ${_escapeYamlString(skill.compactInstructions)}');
    }
    buf
      ..writeln('---')
      ..writeln()
      ..writeln(skill.instructions.trim());
    return buf.toString();
  }

  /// Extracts a `SKILL.md` (and optional bounded `references/*.md`) from a
  /// `.zip` bundle while rejecting path-traversal entries.
  static AiSkill extractSkillFromZip(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    ArchiveFile? skillMdEntry;
    final refEntries = <ArchiveFile>[];

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/').trim();
      final decoded = _safeDecodePercent(normalized);
      if (decoded.startsWith('/') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(decoded) ||
          decoded.contains('\u0000')) {
        throw FormatException('Unsafe zip path rejected: ${entry.name}');
      }
      final parts = decoded.split('/').where((s) => s.isNotEmpty).toList();
      if (parts.isEmpty || parts.any((s) => s == '..' || s == '.')) {
        throw FormatException('Unsafe zip traversal rejected: ${entry.name}');
      }
      final baseLower = parts.last.toLowerCase();
      if (baseLower == 'skill.md') {
        if (skillMdEntry == null || parts.length < skillMdEntry.name.split('/').length) {
          skillMdEntry = entry;
        }
      } else if (baseLower.endsWith('.md') && parts.contains('references')) {
        refEntries.add(entry);
      } else if (skillMdEntry == null && baseLower.endsWith('.md')) {
        skillMdEntry = entry;
      }
    }

    if (skillMdEntry == null) {
      throw const FormatException('No SKILL.md or markdown file found in archive.');
    }

    var content = utf8.decode(
      skillMdEntry.content as List<int>,
      allowMalformed: true,
    );
    if (refEntries.isNotEmpty) {
      final refBuf = StringBuffer(content.trimRight());
      var added = 0;
      for (final ref in refEntries.take(2)) {
        final refText = utf8
            .decode(ref.content as List<int>, allowMalformed: true)
            .trim();
        if (refText.isEmpty) continue;
        final clipped = refText.length > 1500
            ? '${refText.substring(0, 1497)}...'
            : refText;
        refBuf
          ..writeln('\n')
          ..writeln('## Reference: ${ref.name.split('/').last}')
          ..writeln(clipped);
        added++;
        if (added >= 2) break;
      }
      content = refBuf.toString();
    }

    return parseSkillMarkdown(content, source: SkillSource.imported);
  }

  static String _safeDecodePercent(String input) {
    try {
      return Uri.decodeFull(input);
    } catch (_) {
      return input;
    }
  }

  /// Deterministically picks `always`, `/slash`, thread-pinned, and `auto`
  /// matched skills within the active model's RAM/token budget.
  static SkillSelectionResult selectSkillsForPrompt({
    required List<AiSkill> skills,
    required bool skillsEnabled,
    required String userPrompt,
    required bool isBuilder,
    String framework = 'all',
    Set<String> pinnedSkillIds = const {},
    required DeviceRamTier tier,
    required bool isRemoteModel,
  }) {
    final trimmedPrompt = userPrompt.trim();
    if (!skillsEnabled || skills.isEmpty || trimmedPrompt.isEmpty) {
      return SkillSelectionResult.empty(trimmedPrompt);
    }

    final enabledBySlug = <String, AiSkill>{};
    for (final s in skills) {
      if (s.isEnabled) {
        enabledBySlug[s.slug.toLowerCase()] = s;
      }
    }
    if (enabledBySlug.isEmpty) {
      return SkillSelectionResult.empty(trimmedPrompt);
    }

    // Detect explicit /slug commands anywhere in the prompt
    final explicitSlugs = <String>{};
    final slashRe = RegExp(r'(?:^|\s)/([a-z0-9][a-z0-9-]{0,63})(?=\s|$)');
    var cleaned = trimmedPrompt.replaceAllMapped(slashRe, (m) {
      final candidate = m.group(1)!.toLowerCase();
      if (enabledBySlug.containsKey(candidate)) {
        explicitSlugs.add(candidate);
        return ' ';
      }
      return m.group(0)!;
    }).replaceAll(RegExp(r'\s+'), ' ').trim();

    if (cleaned.isEmpty && explicitSlugs.isNotEmpty) {
      cleaned = 'Apply the selected skill instructions to this request.';
    } else if (cleaned.isEmpty) {
      cleaned = trimmedPrompt;
    }

    bool modeCompatible(AiSkill s) {
      if (s.modeScope == SkillModeScope.both) return true;
      return isBuilder
          ? s.modeScope == SkillModeScope.builder
          : s.modeScope == SkillModeScope.chat;
    }

    bool frameworkCompatible(AiSkill s) {
      if (!isBuilder) return true;
      final filter = s.frameworkFilter.trim().toLowerCase();
      if (filter.isEmpty || filter == 'all') return true;
      return filter == framework.toLowerCase();
    }

    final useCompact = !isRemoteModel && tier == DeviceRamTier.low4Gb;
    final maxCount = isRemoteModel
        ? 4
        : (tier == DeviceRamTier.low4Gb ? 1 : 2);
    final maxChars = isRemoteModel
        ? 6000
        : (tier == DeviceRamTier.low4Gb ? 900 : 1800);

    final promptTokens = _tokenize(cleaned);
    final lowerPrompt = cleaned.toLowerCase();

    final scored = <({AiSkill skill, int priority, int score, bool isAlways})>[];
    for (final s in skills) {
      if (!s.isEnabled) continue;
      final isSlashed = explicitSlugs.contains(s.slug.toLowerCase());
      final isThreadPinned = pinnedSkillIds.contains(s.id);
      final isExplicit = isSlashed || isThreadPinned;

      if (!isExplicit && (!modeCompatible(s) || !frameworkCompatible(s))) {
        continue;
      }
      if (isExplicit && !modeCompatible(s) && s.modeScope != SkillModeScope.both) {
        // Explicit slash/pin still works in its own prompt if user forces it
      }

      if (isSlashed || isThreadPinned) {
        scored.add((skill: s, priority: 0, score: 100, isAlways: false));
        continue;
      }

      if (s.activation == SkillActivation.always) {
        scored.add((skill: s, priority: 1, score: 50, isAlways: true));
        continue;
      }

      if (s.activation == SkillActivation.auto) {
        final score = _scoreAutoSkill(s, lowerPrompt, promptTokens);
        if (score >= 4) {
          scored.add((skill: s, priority: 2, score: score, isAlways: false));
        }
      }
    }

    if (scored.isEmpty) {
      return SkillSelectionResult.empty(cleaned);
    }

    scored.sort((a, b) {
      final pCmp = a.priority.compareTo(b.priority);
      if (pCmp != 0) return pCmp;
      final sCmp = b.score.compareTo(a.score);
      if (sCmp != 0) return sCmp;
      return b.skill.updatedAt.compareTo(a.skill.updatedAt);
    });

    final alwaysSkills = <AiSkill>[];
    final perTurnSkills = <AiSkill>[];
    final appliedSkills = <AiSkill>[];
    var usedChars = 0;

    for (final item in scored) {
      if (appliedSkills.length >= maxCount) break;
      final body = item.skill.effectiveBody(compact: useCompact);
      if (body.isEmpty) continue;
      if (appliedSkills.isNotEmpty && usedChars + body.length > maxChars) {
        continue;
      }
      appliedSkills.add(item.skill);
      usedChars += min(body.length, maxChars);
      if (item.isAlways) {
        alwaysSkills.add(item.skill);
      } else {
        perTurnSkills.add(item.skill);
      }
    }

    return SkillSelectionResult(
      alwaysSkills: alwaysSkills,
      perTurnSkills: perTurnSkills,
      appliedSkills: appliedSkills,
      cleanedPrompt: cleaned,
    );
  }

  static int _scoreAutoSkill(
    AiSkill skill,
    String lowerPrompt,
    Set<String> promptTokens,
  ) {
    var score = 0;

    // 1. Explicit trigger keywords (strongest signal)
    final keywords = skill.triggerKeywords
        .split(',')
        .map((k) => k.trim().toLowerCase())
        .where((k) => k.length >= 2);
    for (final kw in keywords) {
      if (kw.contains(' ')) {
        if (lowerPrompt.contains(kw)) score += 10;
      } else if (promptTokens.contains(kw) || lowerPrompt.contains(kw)) {
        score += 8;
      }
    }

    // 2. Slug & title overlap
    for (final tok in _tokenize('${skill.slug.replaceAll('-', ' ')} ${skill.title}')) {
      if (promptTokens.contains(tok)) {
        score += 5;
      }
    }

    // 3. Description word overlap
    var descHits = 0;
    for (final tok in _tokenize(skill.description)) {
      if (promptTokens.contains(tok)) {
        descHits++;
        if (descHits >= 4) break;
      }
    }
    score += descHits * 2;
    return score;
  }

  static Set<String> _tokenize(String text) {
    return RegExp(r'[a-z0-9]{2,}')
        .allMatches(text.toLowerCase())
        .map((m) => m.group(0)!)
        .where((w) => !_stopWords.contains(w))
        .toSet();
  }

  static String formatSkillsBlock(
    List<AiSkill> skills, {
    required bool compact,
    required bool isSystemBlock,
  }) {
    if (skills.isEmpty) return '';
    final buf = StringBuffer()
      ..writeln(
        isSystemBlock
            ? 'Active skills (follow carefully):'
            : 'Applied skills for this request:',
      );
    for (final skill in skills) {
      final body = skill.effectiveBody(compact: compact);
      if (body.isEmpty) continue;
      buf
        ..writeln('[Skill: ${skill.title} (/${skill.slug})]')
        ..writeln(body);
    }
    return buf.toString().trim();
  }
}
