import '../models/entities.dart';

class SkillTemplateOption {
  const SkillTemplateOption({
    required this.id,
    required this.label,
    required this.title,
    required this.description,
    required this.triggerKeywords,
    required this.modeScope,
    required this.activation,
    required this.instructions,
    required this.compactInstructions,
  });

  final String id;
  final String label;
  final String title;
  final String description;
  final String triggerKeywords;
  final SkillModeScope modeScope;
  final SkillActivation activation;
  final String instructions;
  final String compactInstructions;
}

class SkillCatalog {
  static final DateTime _seedEpoch = DateTime.utc(2026, 1, 1);

  static List<AiSkill> builtinSkills() => [
    AiSkill(
      id: 'builtin_ui_ux_polish',
      slug: 'ui-ux-polish',
      title: 'UI/UX Polish & Responsive',
      description:
          'Clean spacing, accessible contrast, modern typography, and responsive mobile-first layouts. Use when building websites, dashboards, forms, or landing pages.',
      triggerKeywords:
          'ui, ux, design, layout, landing, dashboard, responsive, css, polish, theme',
      instructions: '''- Use a clear visual hierarchy with intentional whitespace (8dp/16dp/24dp rhythm) and readable typography.
- Avoid generic purple-neon blobs, heavy nested borders, or cramped mobile cards; use subtle surface elevation.
- Ensure touch targets are at least 44x44px, text meets WCAG AA contrast, and layouts adapt cleanly from 360px mobile to desktop.''',
      compactInstructions:
          'Clean 8dp/16dp spacing, mobile-first layout (360px+), >=44px tap targets, accessible contrast, subtle elevation without nested borders.',
      modeScope: SkillModeScope.builder,
      frameworkFilter: 'all',
      activation: SkillActivation.auto,
      source: SkillSource.builtin,
      isEnabled: true,
      createdAt: _seedEpoch,
      updatedAt: _seedEpoch,
    ),
    AiSkill(
      id: 'builtin_offline_pwa_storage',
      slug: 'offline-pwa-storage',
      title: 'Offline PWA Storage',
      description:
          'Reliable client-side persistence with localStorage or IndexedDB plus JSON export/import. Use when building trackers, notes, budgets, habits, or offline tools.',
      triggerKeywords:
          'offline, storage, save, localstorage, indexeddb, tracker, notes, todo, habit, backup',
      instructions: '''- Persist all user records automatically under a namespaced key (e.g. `nimo_<app>_v1`) with try/catch JSON guards.
- Provide instant optimistic UI updates after every add/edit/delete action and preserve state across reloads.
- Include lightweight JSON export/import or Clear Data confirmation when appropriate.''',
      compactInstructions:
          'Persist state safely in namespaced localStorage/IndexedDB with try/catch JSON recovery and immediate UI sync on updates.',
      modeScope: SkillModeScope.builder,
      frameworkFilter: 'html',
      activation: SkillActivation.auto,
      source: SkillSource.builtin,
      isEnabled: true,
      createdAt: _seedEpoch,
      updatedAt: _seedEpoch,
    ),
    AiSkill(
      id: 'builtin_flutter_clean_mvvm',
      slug: 'flutter-clean-mvvm',
      title: 'Flutter Clean MVVM',
      description:
          'Clean separation of Flutter models, controllers, and Material 3 views with null-safety. Use when creating Flutter mobile apps.',
      triggerKeywords:
          'flutter, dart, mobile, widget, state, material, mvvm, provider',
      instructions: '''- Separate data models (`lib/models/`), state/controller logic (`lib/controllers/`), and UI screens/widgets (`lib/views/`).
- Use `Theme.of(context).colorScheme` and Material 3 components rather than hardcoded colors; handle loading and empty states cleanly.
- Ensure every import uses exact package paths from `pubspec.yaml`.''',
      compactInstructions:
          'Split Flutter models/controllers/views, use ColorScheme tokens (M3), empty states, and valid package imports.',
      modeScope: SkillModeScope.builder,
      frameworkFilter: 'flutter',
      activation: SkillActivation.auto,
      source: SkillSource.builtin,
      isEnabled: true,
      createdAt: _seedEpoch,
      updatedAt: _seedEpoch,
    ),
    AiSkill(
      id: 'builtin_security_a11y_audit',
      slug: 'security-a11y-audit',
      title: 'Security & Accessibility Guard',
      description:
          'Safe DOM rendering without XSS, strict input validation, semantic HTML, and ARIA labels. Use when building forms, auth flows, calculators, or data apps.',
      triggerKeywords:
          'security, xss, auth, form, validation, sanitize, aria, accessibility, audit',
      instructions: '''- Never pass raw user strings into `innerHTML` or `eval`; render user content via `textContent` or `createElement`.
- Validate numeric/text inputs gracefully with clear inline error feedback instead of silent failures.
- Use semantic elements (`<main>`, `<button>`, `<label for=...>`) and `aria-label` on icon-only controls.''',
      compactInstructions:
          'Avoid innerHTML/eval with user input (use textContent), validate inputs inline, and add semantic tags + aria-label.',
      modeScope: SkillModeScope.builder,
      frameworkFilter: 'all',
      activation: SkillActivation.manual,
      source: SkillSource.builtin,
      isEnabled: true,
      createdAt: _seedEpoch,
      updatedAt: _seedEpoch,
    ),
    AiSkill(
      id: 'builtin_step_by_step_tutor',
      slug: 'step-by-step-tutor',
      title: 'Step-by-Step Tutor',
      description:
          'Clear, patient explanations broken into numbered steps with a quick real-world example. Use when asking how something works, studying, or debugging concepts.',
      triggerKeywords:
          'explain, teach, tutor, learn, step by step, why, how does, understand, example',
      instructions: '''- Start with a crisp 1-sentence plain-English summary before diving into details.
- Break complex topics into 3-5 short numbered steps and include one concrete example or analogy.
- End with a quick recap or follow-up check question.''',
      compactInstructions:
          'Start with 1-sentence TL;DR, use 3-5 numbered steps + 1 concise example, then finish with a brief recap.',
      modeScope: SkillModeScope.chat,
      frameworkFilter: 'all',
      activation: SkillActivation.auto,
      source: SkillSource.builtin,
      isEnabled: true,
      createdAt: _seedEpoch,
      updatedAt: _seedEpoch,
    ),
    AiSkill(
      id: 'builtin_strict_code_reviewer',
      slug: 'strict-code-reviewer',
      title: 'Strict Code Reviewer',
      description:
          'Focuses on correctness bugs, edge cases, state races, and minimal safe patches. Use when reviewing code or fixing subtle bugs.',
      triggerKeywords:
          'review, audit, bug, fix, edge case, race, refactor, optimize',
      instructions: '''- Identify concrete bugs, null/boundary failures, and async race conditions ordered by severity.
- Prefer minimal, surgical edits that preserve existing architecture and public contracts.
- Never silently drop error handling or mask missing state.''',
      compactInstructions:
          'Prioritize real bugs/edge cases/races first, and make minimal surgical fixes preserving existing contracts.',
      modeScope: SkillModeScope.both,
      frameworkFilter: 'all',
      activation: SkillActivation.manual,
      source: SkillSource.builtin,
      isEnabled: true,
      createdAt: _seedEpoch,
      updatedAt: _seedEpoch,
    ),
  ];

  static const List<SkillTemplateOption> starterTemplates = [
    SkillTemplateOption(
      id: 'blank',
      label: 'Blank',
      title: '',
      description: '',
      triggerKeywords: '',
      modeScope: SkillModeScope.builder,
      activation: SkillActivation.auto,
      instructions: '',
      compactInstructions: '',
    ),
    SkillTemplateOption(
      id: 'design_style',
      label: 'Design Style',
      title: 'SaaS Landing Pro',
      description:
          'Use when building modern product landing pages, pricing tables, or hero sections.',
      triggerKeywords: 'landing, hero, pricing, saas, marketing, waitlist',
      modeScope: SkillModeScope.builder,
      activation: SkillActivation.auto,
      instructions:
          '- Lead with a crisp hero headline, concise value proposition, and high-contrast primary CTA.\n- Structure comparison/pricing cards clearly with a single highlighted tier.\n- Keep mobile padding generous and typography clean.',
      compactInstructions:
          'Hero + primary CTA above fold, clean pricing cards with 1 highlighted tier, generous mobile spacing.',
    ),
    SkillTemplateOption(
      id: 'stack_rule',
      label: 'Stack Rule',
      title: 'API & State Guard',
      description:
          'Use when building apps that fetch REST APIs, manage async loading states, or handle forms.',
      triggerKeywords: 'api, fetch, json, async, loading, retry, error',
      modeScope: SkillModeScope.builder,
      activation: SkillActivation.auto,
      instructions:
          '- Wrap every network call in try/catch with visible loading, empty, and retryable error states.\n- Disable duplicate submit actions while requests are in flight.\n- Normalize and sanitize parsed payloads before rendering.',
      compactInstructions:
          'Handle loading/empty/retry states around every async fetch, guard duplicate submits, and sanitize parsed data.',
    ),
    SkillTemplateOption(
      id: 'qa_review',
      label: 'QA Review',
      title: 'QA & Edge Case Check',
      description:
          'Use when verifying edge cases, empty inputs, or debugging tricky logic.',
      triggerKeywords: 'test, qa, debug, verify, edge case, broken',
      modeScope: SkillModeScope.both,
      activation: SkillActivation.manual,
      instructions:
          '- Check empty input, zero/negative numbers, duplicate entries, and offline reload paths.\n- Report root cause before proposing fixes.\n- Keep fixes focused on the failing path.',
      compactInstructions:
          'Check empty/zero/duplicate/reload edge cases and state root cause before patching.',
    ),
    SkillTemplateOption(
      id: 'chat_persona',
      label: 'Chat Persona',
      title: 'Executive Brief Writer',
      description:
          'Use when drafting concise emails, summaries, bullet notes, or action plans in Chats.',
      triggerKeywords: 'summarize, email, brief, bullet, rewrite, concise',
      modeScope: SkillModeScope.chat,
      activation: SkillActivation.manual,
      instructions:
          '- Keep replies scannable with a 1-line bottom line up front followed by concise action bullets.\n- Avoid filler intros or repetitive sign-offs.\n- Match clear, direct everyday wording.',
      compactInstructions:
          'Start with 1-line summary, then concise action bullets with zero filler.',
    ),
  ];
}
