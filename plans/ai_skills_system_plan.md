# Plan: Hybrid Single-Pass `SKILL.md` System ("Add Skills")

## Goal
Give users a fast, mobile-safe **AI Skills** system (`Settings → AI Skills` + Composer `/skill` picker & quick chips) that:
- Follows the open **Agent Skills (`SKILL.md`, agentskills.io)** YAML frontmatter (`name`, `description`) + Markdown instructions format.
- Works identically for **offline local GGUF models** (`Qwen 2.5`, `Llama 3.2`, etc.) and **Cloud BYOK providers** in a **single inference pass** (`< 2ms` local Dart matching, zero extra LLM calls).
- Protects local `2048`/`4096` context limits and `llama.cpp` KV-cache prefix reuse (`nimo_llama_jni.cpp:324-341`).

---

## Architecture Overview (Approach C)

1. **Three Activation Modes**:
   - **`auto`**: Scored deterministically before prompt build against user text, `modeScope` (`chat` / `builder` / `both`), and active `project.framework`.
   - **`always`**: Globally pinned across turns (injected cleanly inside `<<NIMO_SYS>>` after `buildImmutableSystemPrefix` so KV cache stays warm across multi-turn chats).
   - **`manual`**: Activated only when the user types `/skill-slug` or selects the skill chip in the composer (`ChatTab`).
2. **RAM-Tier & Local-vs-Remote Budgets**:
   - **Local `low4Gb` (`2048` ctx)**: max **1** active skill, preferring compact rules (`<= 900` chars).
   - **Local `recommended6to8Gb` / `highEnd12Gb` (`4096` ctx)**: max **2** active skills (`<= 1,800` chars combined).
   - **Cloud BYOK (`isRemoteModel: true`)**: up to **4** active skills (`<= 6,000` chars combined).
3. **Cache-Safe Prompt Placement**:
   - `always` pinned skills -> appended once inside `<<NIMO_SYS>>` (after the immutable core rules, before `<<NIMO_USER>>`).
   - Per-turn `auto` or `/slash` skills -> injected inside the current `<<NIMO_TURN_USER>>` block so `<<NIMO_SYS>>` + prior turn KV cache stays intact.

---

## Implementation Steps

### Phase 1: Entities, Catalog & SQLite Persistence (`v8`)
1. **`lib/data/models/entities.dart`**:
   - Add enums:
     - `SkillModeScope { chat, builder, both }`
     - `SkillActivation { auto, always, manual }`
     - `SkillSource { builtin, custom, imported }`
   - Add `AiSkill` class:
     - `id`, `slug` (lowercase `a-z`, `0-9`, `-`, max 64 chars per `SKILL.md` spec), `title`, `description` (trigger phrasing, up to 1024 chars), `triggerKeywords` (comma-separated custom trigger words for deterministic `auto` matching), `instructions` (Markdown body), `compactInstructions` (optional short rules for 4 GB local models), `modeScope`, `frameworkFilter` (`'all'`, `'html'`, `'react'`, `'next'`, `'flutter'`, `'kotlin'`), `activation`, `source`, `isEnabled`, `createdAt`, `updatedAt`.
   - Add `SkillsState` / `toSkillMd()` / serialization helpers cleanly.
2. **`lib/data/catalog/skill_catalog.dart` (new)**:
   - Provide curated offline-friendly **Built-in Starter Skills** (disabled or `auto` by default, low token footprint):
     1. `ui-ux-polish` (Builder, all frameworks) — clean visual hierarchy, accessible contrast, responsive mobile spacing, zero cliché clutter.
     2. `offline-pwa-storage` (Builder, HTML/React/Next) — reliable `localStorage` / `IndexedDB` persistence + import/export JSON state.
     3. `flutter-clean-mvvm` (Builder, Flutter) — clean `StatefulWidget` / controller separation, Material 3 theming, and null-safe widgets.
     4. `security-accessibility-audit` (Builder, all frameworks) — XSS-safe DOM updates (`textContent` vs `innerHTML`), ARIA labels, keyboard/touch targets.
     5. `step-by-step-tutor` (Chat, `manual`/`auto`) — concise step-by-step explanations with examples when user asks to learn/explain.
     6. `strict-code-reviewer` (Both, `manual`) — crisp bug/edge-case/performance review checklist.
3. **`lib/data/db/app_database.dart`**:
   - Bump DB `version` from `7` to `8`.
   - Add `skills` table (`CREATE TABLE IF NOT EXISTS skills ...` with index on `(is_enabled, activation, updated_at)`) in both `_onCreate` and `_onUpgrade` (`oldVersion < 8`).
   - Add `listSkills()`, `upsertSkill(AiSkill)`, `deleteSkill(String id)`, `seedBuiltinSkillsIfEmpty()`.

### Phase 2: `SKILL.md` Parser, Import/Export & Deterministic Matcher
1. **`lib/core/ai/skill_manager.dart` (new)**:
   - **`parseSkillMarkdown(String raw)`**:
     - Parses standard YAML frontmatter (`--- ... ---`) extracting `name` (sanitized to valid slug), `description`, optional `mode`, `framework`, `activation`, `compact` block, plus the Markdown instruction body.
     - Falls back gracefully when plain Markdown (heading `# Title` + body) is pasted without YAML frontmatter.
   - **`toSkillMarkdown(AiSkill skill)`**:
     - Serializes back to a valid `SKILL.md` file compatible with Antigravity / Claude / OpenAI Codex / agentskills.io.
   - **`extractSkillArchiveZip(List<int> bytes)`**:
     - Uses existing `archive` package (`pubspec.yaml`) to read `SKILL.md` (and optional `references/*.md` up to safe cap) from an imported `.zip` bundle via `PathGuard` path-traversal checks.
   - **`selectSkillsForPrompt(...)`**:
     - Parses explicit `/slug` mentions from user input + UI-pinned skill IDs + `always` skills + top-scoring `auto` skills (keyword/token overlap against `description` & `slug`, filtered by `modeScope` and `project.framework`).
     - Enforces RAM-tier limits (`low4Gb`: 1 skill / 900 chars; `6-12 GB`: 2 skills / 1,800 chars; `isRemoteModel`: 4 skills / 6,000 chars), preferring `compactInstructions` on `low4Gb` devices.
     - Returns `{alwaysSkills, perTurnSkills, matchedSlugs, cleanedPrompt}` (strips leading `/slug` command cleanly when matched).

### Phase 3: PromptBuilder & Controller Integration
1. **`lib/core/ai/prompt_builder.dart`**:
   - Accept optional `List<AiSkill> pinnedSkills` and `List<AiSkill> turnSkills` (or formatted blocks) in `buildChatPrompt` and `buildBuilderPrompt` / `buildTurnPrompt`.
   - Keep `buildImmutableSystemPrefix(...)` untouched at token index 0; append global `always` skills at the end of `<<NIMO_SYS>>`, and append per-turn `/slash` / `auto` skills inside the active `<<NIMO_TURN_USER>>` section.
   - Never expose Builder sentinel XML rules in `Chats` mode even if a skill targets `both`.
2. **`lib/state/app_providers.dart`**:
   - Add `SkillsController` + `skillsProvider` (`SkillsState`: `skills`, `enabled`, `pinnedIdsForThread`).
   - Persist global Skills toggle (`SharedPreferences`, e.g., `'nimo_skills_enabled'`), load & seed built-ins on init.
   - Wire `WorkspaceController.sendPrompt(...)` (`L1772-L1859`) to invoke `SkillManager.selectSkillsForPrompt(...)` for both Cloud BYOK and Local GGUF prompts, logging matched skills to `AppLogger` (`LogCategory.chat`).
   - Add helper methods on `SkillsController`: `addCustomSkill`, `updateSkill`, `toggleSkill`, `deleteSkill`, `importFromMarkdown`, `importFromUrl` (via `dio` HTTPS check), and `exportSkillMd`.

### Phase 4: UI (`Settings → AI Skills` + Composer Quick Picker & `/slash` Autocomplete)
1. **`lib/ui/sheets/skills_manager_sheet.dart` (new)**:
   - Styled cleanly to match [memory_manager_sheet.dart](file:///d:/Dev%20AI/App/nimo-ai/lib/ui/sheets/memory_manager_sheet.dart) (Material 3 bottom sheet, global enable switch, filter chips: `All | Builder | Chats | Custom`).
   - **Built-in & Installed Skills List**: toggle switch, mode badge (`Builder` / `Chats` / `Both`), activation chip (`Auto` / `Always` / `Manual`), `/slug` label, character size, edit/export/delete actions.
   - **Add & Edit Custom Skill Editor** (accessible via `+ New Skill` at the top of `SkillsManagerSheet` and `+ Create Custom Skill` inside the composer picker):
     - Quick starter templates (*Blank*, *Design System / Style*, *Stack & Architecture Rule*, *QA / Reviewer*, *Chat Persona*).
     - Fields: Title, `/slug` (auto-generated from title, editable), Description (`"Use when..."`), Trigger Keywords (comma-separated for reliable `Auto` matching), Mode (`Chats / Builder / Both`), Framework filter, Activation (`Auto / Always / Manual`), Markdown Instructions, and optional Short Rule for 4 GB local models.
     - Actions on skills: Toggle On/Off, Edit custom skill, **Duplicate built-in to customize**, Export/Share as `SKILL.md`, and Delete custom skill.
   - **Import `SKILL.md` Sheet**:
     - **Paste `SKILL.md` / Markdown**
     - **Import from URL** (HTTPS raw `SKILL.md`, e.g. GitHub raw URL)
     - **Import `.md` / `.zip` file from device** (Android `ACTION_OPEN_DOCUMENT` picker via [MainActivity.kt](file:///d:/Dev%20AI/App/nimo-ai/android/app/src/main/kotlin/com/example/nimo_ai/MainActivity.kt) + `NativeBridge`)
   - **Export / Share `SKILL.md`** via `share_plus` (`already in pubspec.yaml`).
2. **`lib/ui/shell/workspace_shell.dart`**:
   - Add `AI Skills` (`FontAwesomeIcons.wandMagicSparkles`) inside Settings in `_AppDrawer`, directly below `AI Memory` (`L869`), with active count indicator.
3. **`lib/ui/tabs/chat_tab.dart`**:
   - Add a compact **Skills button / active chip strip** in the composer header (`L631-L660`) showing currently pinned skills (`+ Skill` / `×` to unpin for this turn).
   - Add lightweight **`/` command popup** right above the composer when `_inputController.text` starts with `/` so users can tap `/ui-ux-polish`, `/strict-code-reviewer`, or any custom skill instantly.

### Phase 5: Testing & Verification
1. Add unit tests in `test/skill_manager_test.dart`:
   - Parsing valid `SKILL.md` YAML frontmatter + body and plain Markdown fallback.
   - Safe `.zip` `SKILL.md` extraction & `PathGuard` rejection of traversal entries.
   - Deterministic `SkillMatcher` ranking, `/slug` command extraction, `modeScope` & `framework` filtering, and RAM-tier character/count caps (`low4Gb` vs `highEnd12Gb` vs `isRemoteModel`).
   - `PromptBuilder` KV-cache prefix invariant checks (`<<NIMO_SYS>>` prefix stability + `Chats` isolation).
2. Add widget tests in `test/widget_test.dart` covering `Drawer → AI Skills` sheet opening, toggling/creating a custom skill, and composer `/skill` chip selection.
3. Run `flutter analyze` and `flutter test`.
