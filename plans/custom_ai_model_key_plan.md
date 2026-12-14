# Plan: Custom AI Model & API Key (BYOK) with Professional UI/UX

## Goal
Let users optionally connect their own AI API key (OpenAI, Google Gemini, Anthropic Claude, OpenRouter, Groq, or any OpenAI-compatible URL such as local LAN Ollama/LM Studio) alongside local on-device GGUF models—with Android Keystore security, real-time SSE streaming into Nimo AI's Builder & Chats pipelines, and a clean, uncluttered Material 3 UI/UX.

---

## 1. Security & Data Layer
**Files:** `lib/core/security/secure_vault.dart`, `lib/data/models/entities.dart`, `lib/data/db/app_database.dart`

1. **Keystore Secret Storage (`SecureVault`):**
   - Store each provider's API key only in `FlutterSecureStorage` (`nimo_custom_ai_key_<id>`).
   - Add `saveCustomAiKey(id, key)`, `readCustomAiKey(id)`, `deleteCustomAiKey(id)`.
   - Never persist API keys in SQLite, `SharedPreferences`, or logs (`AppLogger` redacts/omits secrets).
2. **Provider Metadata Entity (`CustomAiProvider`):**
   - Enum `CustomAiProtocol { openAiCompatible, gemini, anthropic }`.
   - Fields: `id`, `label`, `protocol`, `baseUrl`, `modelId`, `isActive`, `createdAt`, `lastTestedOk`.
3. **SQLite Schema (DB v6 in `AppDatabase`):**
   - Add `custom_ai_providers` table (`id`, `label`, `protocol`, `base_url`, `model_id`, `is_active`, `last_tested_ok`, `created_at`).
   - Mutually exclusive activation: activating a `CustomAiProvider` clears `models.is_active = 0` (and unloads local GGUF RAM if user chooses or automatically on switch), while activating a local `.gguf` clears `custom_ai_providers.is_active = 0`.

---

## 2. Unified Remote Streaming Engine
**Files:** `lib/core/services/remote_ai_service.dart`, `lib/core/ai/prompt_builder.dart`

1. **Reuse `InferenceTokenEvent` & `PromptBuilder`:**
   - Parse `PromptBuilder`'s `<<NIMO_SYS>>` and `<<NIMO_USER>>` markers via a shared helper `PromptBuilder.splitSystemAndUser(prompt)`.
   - Emit standard `InferenceTokenEvent(sessionId, seq, token, isDone, isStopped, error)` events so `SentinelStreamParser`, `PreflightValidator`, `LiveMilestoneCard`, and `Documents/NimoAI` sync work identically to local inference.
2. **Protocol Adapters (`Dio` + `ResponseType.stream` + `CancelToken`):**
   - **OpenAI-Compatible (`POST <baseUrl>/chat/completions`):** Parses `data: {"choices":[{"delta":{"content":...}}]}` SSE chunks (supports OpenAI, OpenRouter, Groq, DeepSeek, Together, Ollama/LM Studio).
   - **Google Gemini (`POST <baseUrl>/models/<modelId>:streamGenerateContent?alt=sse`):** Sends `systemInstruction` + `contents` and parses `candidates[0].content.parts[*].text`.
   - **Anthropic Claude (`POST <baseUrl>/messages`):** Sends `system` + `messages` with `x-api-key` and `anthropic-version`, parsing `content_block_delta` SSE events.
3. **Connection Tester (`testProviderConnection(...)`):**
   - Lightweight verification call (`max_tokens: 8` or `GET /models`) with clear human-readable diagnostics (401 invalid key, 404 bad model/URL, timeout, network offline).
4. **Cancellation & Background Continuity:**
   - `stopGeneration()` cancels the active `Dio` `CancelToken` immediately.
   - Increase `maxTokens` for cloud models (`4096` for Builder, `2048` for Chats) so multi-file Flutter/Web outputs never truncate early.

---

## 3. State & Privacy Guard
**Files:** `lib/state/app_providers.dart`, `lib/ui/tabs/chat_tab.dart`

1. **Unified Active AI Target (`activeAiTargetProvider`):**
   - Resolves whether current active target is:
     - **Offline Local GGUF** (`LocalModelInfo` + `ModelRuntimeStatus`)
     - **Custom Cloud / LAN API** (`CustomAiProvider`)
     - **None configured**
2. **Explicit Cloud Consent Guard:**
   - Because Nimo AI is offline-first, when sending a **Builder** prompt with a non-loopback `CustomAiProvider` for the first time on a project (or per session toggle), show a concise privacy notice confirming project context will be sent to `<provider label>` (`SecretScanner` can also warn if any secret exists in project files before sending).
3. **Seamless `sendPrompt` & `regenerateFor`:**
   - Route to `RemoteAiService` when a `CustomAiProvider` is active; route to `NativeBridge.startGeneration` when a local GGUF is active.

---

## 4. Professional UI/UX Design
**Files:** `lib/ui/sheets/model_manager_sheet.dart`, `lib/ui/shell/workspace_shell.dart`, `lib/ui/widgets/custom_provider_dialog.dart`

1. **Top AppBar AI Pill (`WorkspaceShell`):**
   - **Local GGUF active:** Green dot (loaded) / Amber dot (unloaded) + model name (e.g., `Qwen 2.5`)
   - **Custom API active:** Distinct Cloud/Bolt icon + sky/indigo dot + provider/model short name (e.g., `Gemini 2.5` or `GPT-4o mini`) + tooltip `"Using custom API key • Tap to switch"`
2. **Clean Segmented View inside `ModelManagerSheet`:**
   - Top segmented switcher: **`Local Offline`** | **`Custom API Keys`** (keeps the sheet focused instead of burying API keys in a crowded scroll list).
   - **Under `Local Offline`:** Existing `LocalModelStatusCard` + Hugging Face/Ollama/URL pull + GGUF catalog.
   - **Under `Custom API Keys`:**
     - **Active Connection Banner** showing currently active key/model, latency/test badge, and 1-tap **Switch back to Offline GGUF**.
     - **Quick Preset Grid** (clean pill cards with icons):
       - **OpenAI** (`https://api.openai.com/v1`, `gpt-4o-mini`)
       - **Google Gemini** (`https://generativelanguage.googleapis.com/v1beta`, `gemini-2.5-flash`)
       - **Anthropic** (`https://api.anthropic.com/v1`, `claude-sonnet-4-6`)
       - **OpenRouter** (`https://openrouter.ai/api/v1`, `qwen/qwen-2.5-coder-32b-instruct`)
       - **Groq** (`https://api.groq.com/openai/v1`, `llama-3.3-70b-versatile`)
       - **Custom URL** (Ollama / LM Studio / self-hosted endpoint)
     - **Saved Providers List:** Card per saved provider with masked key hint (`••••1234`), verified test badge, **Test**, **Use Model** / **Active**, **Edit**, and **Delete** buttons.
3. **Add / Edit Custom Provider Sheet/Dialog (`_CustomProviderSheet`):**
   - Clean rounded Material 3 dialog/sheet matching `_showStyledInputDialog`:
     - Preset selector chips at top (auto-fills Protocol, Base URL, and suggested Model ID)
     - Label, Base URL, Model ID, and obscured API Key field with eye toggle + paste button
     - Inline **"Test Connection"** button with animated loading/success/error banner right inside the sheet before saving!

---

## 4. Included High-Impact Enhancements
1. **Rich Markdown & Code Cards (`lib/ui/widgets/markdown_message_view.dart` + `chat_tab.dart`):**
   - Render headings, lists, bold/italic, inline code, and fenced code blocks using `CustomSyntaxHighlighter` with per-block **Copy** buttons.
   - Show token count (`• N tokens`) alongside response timing, and a **Retry with Offline Model** action if a cloud request fails while offline.
2. **Auto-Fetch Models & Connection Tester (`RemoteAiService` + `ModelManagerSheet`):**
   - Fetch available models from `/models` (OpenAI, OpenRouter, Groq, Ollama, Gemini) into a quick selector, plus inline **Test Connection** status.
3. **Folder-Grouped File Picker & Whole-Turn Undo (`code_tab.dart`, `project_workspace.dart`, `app_database.dart`):**
   - Group project files by folder (`lib/screens/`, `src/`, etc.) in the Code file picker and add **Undo last AI turn** (`checkpointMessageId` rollback across all modified files).

> **Deferred Asset-Bundling Phase (requires external vendor binaries):** Bundling offline React/Sucrase JS assets for `PreviewTab` and a signed/16 KB-aligned `webview_base.apk` template for `PathAPackager`.

---

## 5. Verification
- Unit tests in `test/remote_ai_service_test.dart` and `test/ai_pipeline_test.dart`:
  - SSE stream parsing for OpenAI-compatible, Gemini, and Anthropic payloads
  - `PromptBuilder.splitSystemAndUser` preservation
  - `CancelToken` stop handling & error mapping (401/404/network)
- Widget test verifying `ModelManagerSheet` switching between **Local Offline** and **Custom API Keys** tabs and preset selection.
- Run `flutter analyze --no-pub`, `flutter test`, and Kotlin release compile check.
