# Plan: Thread-Scoped Generation, Instant Stop, Full Chat Memory & Whole-Project Code Context

## Diagnosed Root Causes

1. **Wrong Stop button shown in New / Other Chats**
   - `WorkspaceState` tracks global `isGenerating` and `streamingMessageId` without `streamingProjectId`.
   - `ChatTab` shows **Stop** purely on `ws.isGenerating`, `startNewChat` / `startNewBuilderDraft` return early while `isGenerating` is true, and `openProject(p)` swaps `activeProject`/`messages` while `_completeStream` writes back against the newly selected `activeProject`.
2. **Stop button unreliable or slow**
   - **Local GGUF**: `InferenceService.runGenerationJob` (`stopFlag.set(false)`) and `LlamaBridge.generate` (`cancelRequested.set(false)`) wipe out a Stop request sent before the worker starts decoding; `nimo_llama_jni.cpp` checks `g_cancel_requested` only between chunks/tokens with no `llama_set_abort_callback`; `WorkspaceController.stopGeneration()` waits indefinitely if `InferenceService` already exited without emitting `done=true`.
   - **Remote BYOK**: `RemoteAiService.stopStream()` cancels `CancelToken`, which does not immediately break an idle `await for (final line in lines)` SSE stream until the next chunk/timeout arrives.
3. **Limited Conversation Memory (only last 4 messages in Chats, 0 in Builder)**
   - `PromptBuilder.buildChatPrompt` (`lib/core/ai/prompt_builder.dart`) hard-caps `history.sublist(history.length - 4)` and flattens history into plain text inside one user block.
   - `PromptBuilder.buildTurnPrompt` receives no conversation history at all.
4. **Builder Blind to Multi-File Codebase -> Rewrites Whole App**
   - `PromptBuilder.buildTurnPrompt` sends only `activeFilePath` (truncated to 2,400 chars on 4 GB or 6,000 chars otherwise) plus a 1-line-per-file `SymbolIndexer` outline. Files not currently focused are unseen by the model, causing it to regenerate entire projects instead of fixing the broken file.

---

## Implementation Plan

### Phase 1: Thread-Scoped Background Generation (`WorkspaceState` & UI)
1. **`lib/state/app_providers.dart` (`WorkspaceState` & `WorkspaceController`)**:
   - Add `streamingProjectId` and `streamingProjectTitle` to `WorkspaceState`, plus computed helper `bool get isGeneratingInCurrentProject => isGenerating && streamingProjectId != null && streamingProjectId == activeProject?.id;`.
   - Allow `startNewChat()`, `startNewBuilderDraft()`, `switchWorkspaceSection()`, and `openProject()` to switch freely while another thread is generating in background (do **not** silently drop user clicks!). Note: keep single-model execution safe by either telling the user if they try to *send* a second concurrent prompt while Chat 1 is busy, or offering a `"Stop other task & Send here"` prompt.
   - Scope `_flushBatch()` and `_completeStream()` strictly to `streamingProjectId`:
     - Always persist streamed content, file writes (`ProjectWorkspace.writeGeneratedFile` + `Documents/NimoAI` sync), and `MessageStatus` to `streamingProjectId` in SQLite/disk—even if the user switched UI to Chat 2!
     - Only mutate `state.messages` / `state.files` in-memory when `state.activeProject?.id == streamingProjectId`; otherwise refresh `state.projects` and trigger a toast/notification (`"Finished in <Project>"`).
2. **`lib/ui/tabs/chat_tab.dart` & `lib/ui/shell/workspace_shell.dart`**:
   - Show the **Stop** button only when `ws.isGeneratingInCurrentProject` is `true`.
   - When `ws.isGenerating && !ws.isGeneratingInCurrentProject`, show a compact top/composer banner: `"Running in ${ws.streamingProjectTitle ?? 'another thread'} • Open"` with quick **Open** & **Stop** buttons.
   - Add a live pulsing dot on the active running thread in the sidebar drawer!

### Phase 2: Instant, Race-Free Stop (C++, Kotlin, Remote SSE, Dart)
1. **C++ Native Abort (`android/app/src/main/cpp/nimo_llama_jni.cpp`)**:
   - Track `std::atomic<uint64_t> g_active_generation_id{0}` or pass session ID, and register `llama_set_abort_callback(g_ctx, [](void*){ return g_cancel_requested.load(); }, nullptr)` before prompt eval and clear/reset on completion so even heavy `llama_decode` batches abort immediately.
2. **Kotlin Service (`InferenceService.kt`, `LlamaBridge.kt`, `MainActivity.kt`)**:
   - Pass `sessionId` to `stopGeneration(sessionId)` and record `cancelledSessionId`: if `ACTION_STOP_GEN` arrives for `sessionId` *before* `runGenerationJob` / `LlamaBridge.generate` starts, abort immediately instead of resetting `stopFlag` to `false`.
   - If `stopGeneration` is called when `InferenceService.isRunning == false`, immediately emit/ack stopped status rather than leaving Flutter hanging.
3. **Remote SSE Teardown (`lib/core/services/remote_ai_service.dart`)**:
   - Store the active `StreamSubscription<String>? _lineSub` alongside `CancelToken` and an explicit `_sessionStopped` flag.
   - `stopStream()` immediately cancels `_lineSub`, calls `cancelToken.cancel('Stopped by user')`, and completes/emits `InferenceTokenEvent(sessionId: ..., isDone: true, isStopped: true)` cleanly once.
4. **Dart Fail-Safe (`WorkspaceController.stopGeneration()`)**:
   - Pass `state.streamingMessageId` to native/remote stop, schedule a short watchdog check (e.g. `1200ms`) via `getServiceStatus()`, and if native service/remote stream is no longer active without having delivered `isDone`, finalize the message as `MessageStatus.stopped` so **Stop** never gets stuck.

### Phase 3: Full Conversation Memory (20+ Messages & Multi-Turn Roles)
1. **Structured Chat Turns in `PromptBuilder` & `RemoteAiService`**:
   - Replace the 4-message `.sublist(history.length - 4)` cap in `PromptBuilder.buildChatPrompt` with a token/char-budgeted selector:
     - **Remote BYOK models** (`isRemoteModel: true`): Keep up to **30–40 recent messages** within a ~24,000-character budget, passed as structured `{role, content}` conversation turns (`messages` for OpenAI/Anthropic, `contents` for Gemini).
     - **Local GGUF models**: Fit as many recent turns backward as possible within the device RAM budget (~3,200 chars for `low4Gb` / `n_ctx = 2048`; ~8,500 chars for `6–12 GB` / `n_ctx = 4096`), compacting overflow older messages into a brief `'Earlier context summary'` header instead of silently losing everything before message #17.
   - Format local multi-turn history using clean turn tags (`<<NIMO_TURN_USER>>` / `<<NIMO_TURN_ASSISTANT>>` parsed in `nimo_llama_jni.cpp` when applying `llama_chat_apply_template`, falling back cleanly if absent) so on-device chat templates (Qwen/Llama/Gemma) preserve real `user`/`assistant` roles too!
   - Fix `PromptBuilder.buildChatPrompt` wording when `isRemoteModel: true` so it doesn't tell cloud models they are "running locally on-device".

### Phase 4: Full-Code Reading & Surgical Edit Mode in Builder
1. **Multi-File Context Injection (`PromptBuilder.buildTurnPrompt`)**:
   - Pass recent Builder chat history (`recentMessages`, up to last 6 turns within budget) so the Builder remembers what bug the user reported or what it changed last turn.
   - Instead of reading *only* `activeFilePath`, gather **full source contents across project files** ordered by relevance:
     1. Files explicitly referenced in `userInstruction` (filename or path match)
     2. Currently focused `activeFilePath`
     3. Core runtime & entrypoint files (`index.html`, `app.js`, `style.css`, `lib/main.dart`, `lib/app.dart`, `pubspec.yaml`, `src/App.jsx`, `app/page.tsx`, `MainActivity.kt`)
     4. All remaining source files (`README.md` only if space remains)
   - Budgets:
     - **Remote BYOK**: Up to **~36,000 characters** of project source files (covering entire typical small/medium web & Flutter projects completely without truncation).
     - **Local GGUF**: Up to **~9,500 chars** (`6–12 GB`) / **~3,800 chars** (`4 GB`), showing untouched remaining files in `Files outline` so no file is invisible.
2. **Surgical Edit Enforcement (`buildImmutableSystemPrefix`)**:
   - When `projectFiles.isNotEmpty` (modifying an existing app):
     - Instruct the model explicitly: *"READ ALL PROVIDED PROJECT FILES BEFORE EDITING. Preserve existing working files and features. Output ONLY the modified or newly added file(s) using `<nimo_edit>` (SEARCH/REPLACE) or updated `<nimo_file>`; NEVER rewrite or erase unrelated existing files from scratch."*
     - Even on `4 GB` tier, clarify `<nimo_file>` rule for *existing projects* so it outputs only changed files rather than regenerating unchanged files.

### Phase 5: Persistent On-Device SQLite Memory (< 5 MB Disk Footprint)
1. **Schema v7 (`lib/data/db/app_database.dart` & `lib/data/models/entities.dart`)**:
   - Add `memory_summary TEXT NOT NULL DEFAULT ''` column on `projects` (holds ~1 KB rolling digest of earlier turns per thread/app when messages exceed the live prompt window).
   - Add `memories` table (`id`, `scope` [`'global'` | `'project'`], `project_id`, `fact`, `source`, `created_at`, `updated_at`) for durable facts (e.g., user stack preferences, theme choices, project architecture rules) capped cleanly (e.g., max 50 global facts + 30 per-project facts, ~100–200 bytes each -> < 20 KB total).
   - Add CRUD helpers: `listMemories({String? projectId})`, `upsertMemory(MemoryFact)`, `deleteMemory(String id)`, `clearMemories({String? projectId})`, plus storage-size helper estimating memory DB bytes.
2. **Lightweight Auto-Memory & Compaction (`lib/core/ai/memory_manager.dart` + `PromptBuilder`)**:
   - Deterministic, zero-extra-LLM-cost extractors on user messages (`"remember that ..."`, `"always use ..."`, `"prefer ..."`, framework/package choices) plus optional `<nimo_memory>...</nimo_memory>` tag support so AI turns never slow down with extra blocking model calls.
   - Deterministic rolling-summary builder (`MemoryManager.buildRollingSummary(...)`) that folds older user+assistant pairs dropped past the sliding context budget into `project.memory_summary` (~800–1,200 chars), preserving early context across 20–100+ message threads even on `n_ctx = 2048` local models.
   - Inject saved global + project memory facts + `project.memory_summary` concisely into `PromptBuilder.buildChatPrompt` and `PromptBuilder.buildTurnPrompt`.
3. **Settings UI (`lib/ui/sheets/memory_manager_sheet.dart` + `lib/ui/shell/workspace_shell.dart`)**:
   - Add **AI Memory** item in the sidebar `Settings` menu showing count & on-device size (e.g. `14 facts • 18 KB on device`), letting the user toggle memory injection on/off, add/edit/delete individual facts, view thread rolling summaries, or **Clear All Memory** in one tap.

---

## Verification Plan
1. **Unit Tests**:
   - `test/ai_pipeline_test.dart`:
     - Verify `buildChatPrompt` preserves **20+ messages** on remote BYOK & high-RAM local, and compacts older turns via `memorySummary` instead of dropping everything at 4 messages.
     - Verify `buildTurnPrompt` includes multiple project files (not just `activeFilePath`), prioritizes files mentioned in `userInstruction`, includes recent Builder turns + memory facts, and emits surgical existing-project edit instructions.
     - Verify `MemoryManager` extracts deterministic preferences (`"remember..."` / `"always use..."`) and rolls older turns cleanly within char caps.
   - `test/remote_ai_service_test.dart`:
     - Verify multi-turn message serialization and immediate `stopStream()` cancellation mid-stream emitting `isDone: true, isStopped: true`.
   - `WorkspaceState` tests checking `isGeneratingInCurrentProject` vs other-project generation.
2. **Compilation & Widget Tests**:
   - `flutter test` with proxy vars cleared.
   - `.\gradlew.bat :app:compileReleaseKotlin --no-daemon` (validating C++ JNI `nimo_llama_jni.cpp` + Kotlin `InferenceService.kt` + Flutter release AOT compilation).
