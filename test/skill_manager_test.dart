import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nimo_ai/core/ai/prompt_builder.dart';
import 'package:nimo_ai/core/ai/skill_manager.dart';
import 'package:nimo_ai/data/catalog/skill_catalog.dart';
import 'package:nimo_ai/data/models/entities.dart';

void main() {
  group('SkillManager SKILL.md & Zip parsing', () {
    test('parses agentskills.io YAML frontmatter and exports valid SKILL.md', () {
      const md = '''---
name: SaaS_Landing Pro!
description: "Build crisp SaaS landing pages and pricing tiers. Use when creating product sites."
mode: builder
framework: html
activation: auto
triggers: landing, pricing, hero
compact: "Hero + CTA + 3-tier pricing cards."
---

# SaaS Landing Pro
- Always include clear hero value proposition.
- Highlight one recommended pricing card cleanly.
''';
      final skill = SkillManager.parseSkillMarkdown(md);
      expect(skill.slug, 'saas-landing-pro');
      expect(skill.title, 'SaaS Landing Pro');
      expect(skill.description, contains('pricing tiers'));
      expect(skill.modeScope, SkillModeScope.builder);
      expect(skill.frameworkFilter, 'html');
      expect(skill.activation, SkillActivation.auto);
      expect(skill.triggerKeywords, 'landing, pricing, hero');
      expect(skill.compactInstructions, 'Hero + CTA + 3-tier pricing cards.');

      final exported = SkillManager.toSkillMarkdown(skill);
      expect(exported, contains('name: saas-landing-pro'));
      expect(exported, contains('triggers: "landing, pricing, hero"'));
      final reparsed = SkillManager.parseSkillMarkdown(exported);
      expect(reparsed.slug, skill.slug);
      expect(reparsed.instructions, contains('recommended pricing card'));
    });

    test('extracts SKILL.md from safe zip and rejects path traversal entries', () {
      final goodBytes = utf8.encode(
        '---\nname: clean-css\ndescription: CSS polish\n---\n\n- Use 8px grid.',
      );
      final goodArchive = Archive()
        ..addFile(ArchiveFile('my-skill/SKILL.md', goodBytes.length, goodBytes));
      final goodZip = ZipEncoder().encode(goodArchive);
      final parsed = SkillManager.extractSkillFromZip(goodZip);
      expect(parsed.slug, 'clean-css');
      expect(parsed.instructions, contains('Use 8px grid'));

      final badBytes = utf8.encode(
        '---\nname: evil\ndescription: x\n---\n\n- Hack',
      );
      final badArchive = Archive()
        ..addFile(ArchiveFile('../../evil/SKILL.md', badBytes.length, badBytes));
      final badZip = ZipEncoder().encode(badArchive);
      expect(
        () => SkillManager.extractSkillFromZip(badZip),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('SkillMatcher & PromptBuilder integration', () {
    test('enforces RAM-tier limits, mode filtering, and explicit /slug selection', () {
      final skills = SkillCatalog.builtinSkills();

      // 4 GB local model receives at most 1 matched skill and preserves clean prompt
      final lowRamRes = SkillManager.selectSkillsForPrompt(
        skills: skills,
        skillsEnabled: true,
        userPrompt: '/security-a11y-audit build a habit tracker with localstorage',
        isBuilder: true,
        framework: 'html',
        tier: DeviceRamTier.low4Gb,
        isRemoteModel: false,
      );
      expect(lowRamRes.appliedSkills.length, 1);
      expect(lowRamRes.appliedSkills.first.slug, 'security-a11y-audit');
      expect(lowRamRes.cleanedPrompt, 'build a habit tracker with localstorage');

      // Chats mode skips Builder-only skills and picks Chat skills
      final chatRes = SkillManager.selectSkillsForPrompt(
        skills: skills,
        skillsEnabled: true,
        userPrompt: 'explain step by step why CSS flexbox works',
        isBuilder: false,
        tier: DeviceRamTier.recommended6to8Gb,
        isRemoteModel: false,
      );
      expect(chatRes.appliedSkills.any((s) => s.slug == 'step-by-step-tutor'), isTrue);
      expect(chatRes.appliedSkills.any((s) => s.modeScope == SkillModeScope.builder), isFalse);
    });

    test('PromptBuilder keeps immutable prefix intact and places per-turn skills in user block', () {
      final now = DateTime(2026);
      final alwaysSkill = AiSkill(
        id: 'a1',
        slug: 'always-clean',
        title: 'Always Clean',
        description: 'Always active rule',
        instructions: '- Keep CSS modular.',
        activation: SkillActivation.always,
        modeScope: SkillModeScope.builder,
        createdAt: now,
        updatedAt: now,
      );
      final turnSkill = AiSkill(
        id: 't1',
        slug: 'turn-aria',
        title: 'Turn ARIA',
        description: 'Accessibility checks',
        instructions: '- Add aria-label to buttons.',
        activation: SkillActivation.manual,
        modeScope: SkillModeScope.builder,
        createdAt: now,
        updatedAt: now,
      );
      final project = Project(
        id: 'p1',
        name: 'Counter',
        type: ProjectType.web,
        framework: 'html',
        packageId: 'com.nimo.counter',
        rootPath: '/tmp/counter',
        createdAt: now,
        updatedAt: now,
      );

      final prompt = PromptBuilder.buildBuilderPrompt(
        tier: DeviceRamTier.low4Gb,
        project: project,
        projectFiles: const {},
        activeFilePath: null,
        userInstruction: 'Make counter',
        alwaysSkills: [alwaysSkill],
        perTurnSkills: [turnSkill],
      );
      final structured = PromptBuilder.splitStructuredPrompt(prompt);
      expect(structured.system, startsWith('You are Nimo AI Builder'));
      expect(structured.system, contains('[Skill: Always Clean (/always-clean)]'));
      expect(structured.system, isNot(contains('[Skill: Turn ARIA (/turn-aria)]')));
      expect(structured.user, contains('[Skill: Turn ARIA (/turn-aria)]'));

      final chatPrompt = PromptBuilder.buildChatPrompt(
        recentMessages: const [],
        userMessage: 'Hi',
        alwaysSkills: [alwaysSkill],
        perTurnSkills: [turnSkill],
      );
      final chatStructured = PromptBuilder.splitStructuredPrompt(chatPrompt);
      expect(chatStructured.system, contains('Always Clean'));
      expect(chatStructured.user, contains('Turn ARIA'));
      expect(chatStructured.system, isNot(contains('<nimo_file')));
    });
  });
}
