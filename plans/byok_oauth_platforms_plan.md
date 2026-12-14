# BYOK Expansion Plan: OAuth PKCE, Multi-Platform Presets, Key Auto-Detect & Live "Test All"

## Goal
Make connecting external AI platforms nearly effortless—supporting 1-tap OAuth PKCE sign-in via OpenRouter (with Gmail/Google in browser), free-tier & coding presets (GitHub Models, Hugging Face Router, DeepSeek, Mistral, Cerebras, Together, Fireworks, Nvidia NIM, xAI, Perplexity), automatic key-prefix recognition, and concurrent "Test All" latency/model benchmarking.

---

## Architecture & Options Covered

### Option 1: OpenRouter 1-Tap OAuth PKCE Login
Zero new pub dependencies (`crypto`, `shelf`, `url_launcher`, and `dio` are already in `pubspec.yaml`, and `127.0.0.1` cleartext loopback is already allowed in `android/app/src/main/res/xml/network_security_config.xml`).

1. **New Service**: `lib/core/services/openrouter_oauth_service.dart`
   - Generates a cryptographically secure `code_verifier` (`Random.secure()`, >= 43 URL-safe characters) and derives `S256` `code_challenge = base64UrlEncode(sha256(ascii(code_verifier)))` without `=` padding.
   - Binds an ephemeral local HTTP callback listener via `shelf_io.serve(..., InternetAddress.loopbackIPv4, 0)` on `http://127.0.0.1:<port>/callback`.
   - Launches `https://openrouter.ai/auth?callback_url=<encoded>&code_challenge=<challenge>&code_challenge_method=S256` in an external browser via `url_launcher`.
   - Serves a clean HTML confirmation page on callback reception, parses `?code=...`, closes the local HTTP server in `finally`, and posts `{ "code": code, "code_verifier": verifier }` to `https://openrouter.ai/api/v1/auth/keys` to retrieve `{ "key": "sk-or-v1-..." }`.
   - Handles user cancellation, timeout (3 minutes), and HTTP/exchange errors gracefully without leaving dangling sockets.
2. **UI Flow** (`lib/ui/sheets/model_manager_sheet.dart`):
   - Prominent **"Sign in with OpenRouter (1-Tap • ChatGPT, Claude, DeepSeek, Gemini)"** card at the top of the `Custom API Keys` tab.
   - Displays a progress spinner with a **Cancel** button while awaiting browser callback.
   - On success: saves key to `SecureVault`, calls `RemoteAiService.instance.fetchAvailableModels(...)` to populate models, creates/updates the `OpenRouter` `CustomAiProvider`, runs `testConnection(...)`, and activates it.

---

### Option 2: Expanded AI Platform Presets & Categories
Upgrade `CustomAiPreset` in `lib/core/services/remote_ai_service.dart` with a `CustomAiPresetCategory` (`freeAndOAuth`, `cloud`, `selfHosted`) and expanded preset list (all over HTTPS using existing `CustomAiProtocol.openAiCompatible` / `gemini` / `anthropic`):

| Category | Preset | Protocol | Base URL | Default Model | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Free / Account | **OpenRouter** | `openAiCompatible` | `https://openrouter.ai/api/v1` | `qwen/qwen-2.5-coder-32b-instruct` | Supports 1-tap OAuth PKCE + 300+ models |
| Free / Account | **Google Gemini** | `gemini` | `https://generativelanguage.googleapis.com/v1beta` | `gemini-2.5-flash` | Free API tier in AI Studio |
| Free / Account | **GitHub Models** | `openAiCompatible` | `https://models.inference.ai.azure.com` | `gpt-4o-mini` | Free rate-limited tier with GitHub token (`github_pat_` / `ghp_`) |
| Free / Account | **Hugging Face Router** | `openAiCompatible` | `https://router.huggingface.co/v1` | `Qwen/Qwen2.5-Coder-32B-Instruct` | Supports **Use Saved HF Token** (`hf_...`) from `SecureVault` |
| Free / Account | **Groq** | `openAiCompatible` | `https://api.groq.com/openai/v1` | `llama-3.3-70b-versatile` | Free tier / fast LPU inference |
| Free / Account | **Cerebras** | `openAiCompatible` | `https://api.cerebras.ai/v1` | `llama-3.3-70b` | Free tier / ultra-fast inference (`csk-`) |
| Free / Account | **Nvidia NIM** | `openAiCompatible` | `https://integrate.api.nvidia.com/v1` | `deepseek-ai/deepseek-r1` | Free developer credits (`nvapi-`) |
| Major Cloud | **DeepSeek** | `openAiCompatible` | `https://api.deepseek.com/v1` | `deepseek-chat` | Coding & reasoning (`deepseek-reasoner`) |
| Major Cloud | **OpenAI** | `openAiCompatible` | `https://api.openai.com/v1` | `gpt-4o-mini` | GPT-4o / GPT-4.1 / o3-mini |
| Major Cloud | **Anthropic Claude** | `anthropic` | `https://api.anthropic.com/v1` | `claude-sonnet-4-6` | Native Messages API |
| Major Cloud | **Mistral AI** | `openAiCompatible` | `https://api.mistral.ai/v1` | `codestral-latest` | Coding & general Mistral models |
| Major Cloud | **xAI (Grok)** | `openAiCompatible` | `https://api.x.ai/v1` | `grok-3-mini` | Grok API (`xai-`) |
| Major Cloud | **Together AI** | `openAiCompatible` | `https://api.together.xyz/v1` | `Qwen/Qwen2.5-Coder-32B-Instruct` | Hosted open models |
| Major Cloud | **Fireworks AI** | `openAiCompatible` | `https://api.fireworks.ai/inference/v1` | `accounts/fireworks/models/deepseek-v3` | Low-latency hosted inference |
| Major Cloud | **Perplexity** | `openAiCompatible` | `https://api.perplexity.ai` | `sonar` | Web-grounded search/Q&A (Chats mode) |
| Self-Hosted | **FreeLLMAPI** | `openAiCompatible` | `http://127.0.0.1:3001/v1` | `auto` | Self-hosted gateway (`freellmapi.co`) supporting `auto`, `auto:smart`, `auto:fast`, `auto:reliable` + `/v1/models` |
| Self-Hosted | **Custom URL** | `openAiCompatible` | `http://127.0.0.1:11434/v1` | `qwen2.5-coder:7b` | Local Ollama/vLLM/LM Studio; also check `network_security_config.xml` if Wi-Fi LAN HTTP (`192.168.x.x`) is opted in |

- **UI Upgrade in `_CustomProvidersSection`**:
  - Render categorized preset filter/chips (`Free Tier & OAuth` | `Cloud APIs` | `Custom / Local`).
  - Add a 1-tap **"Use Saved HF Token"** button inside the editor when Hugging Face Router is selected and `SecureVault.readHuggingFaceToken()` is present.

---

### Option 3: Smart API Key Prefix Auto-Detection
Add `@visibleForTesting static CustomAiPreset? detectPresetFromApiKey(String apiKey)` in `RemoteAiService`:
- Unambiguous prefix table:
  - `sk-or-` -> OpenRouter
  - `sk-ant-` -> Anthropic Claude
  - `AIza` -> Google Gemini
  - `gsk_` -> Groq
  - `hf_` -> Hugging Face Router
  - `github_pat_` / `ghp_` -> GitHub Models
  - `nvapi-` -> Nvidia NIM
  - `xai-` -> xAI (Grok)
  - `pplx-` -> Perplexity
  - `csk-` -> Cerebras
  - `freellmapi-` -> FreeLLMAPI
  - `sk-proj-` / `sk-svcacct-` -> OpenAI
- Deliberately leaves generic `sk-` ambiguous (since OpenAI legacy keys, DeepSeek, Mistral, and Together can use `sk-` / raw hex tokens) so explicit preset choices are never overwritten accidentally.
- **Editor UX**: When pasting a key that matches an unambiguous prefix while adding a new provider (or when the current Base URL still matches a preset), show an inline action banner/auto-switch to the detected preset and automatically run `fetchAvailableModels(...)` so available models appear immediately.

---

### Option 4: Concurrent "Test All" Saved Providers Scanner
1. Track per-provider live test status in `ModelManagerSheet` (`Map<String, ({bool testing, bool? ok, String message, int? latencyMs})>`).
2. Add a **"Test All"** button next to `SAVED PROVIDERS (N)` when `providers.isNotEmpty`.
3. Runs `RemoteAiService.instance.testConnection(...)` across all saved providers concurrently (`Future.wait`), optionally refreshes model count where supported, updates `lastTestedOk` in SQLite when verification succeeds, and renders each card's live latency badge (e.g., `218ms • Verified` vs error reason).
4. Add a quick **"Switch Model"** model-picker trigger on existing provider cards so users can swap available models fetched from that endpoint without re-entering credentials.

---

## Verification Plan
1. **Unit tests** (`test/remote_ai_service_test.dart`):
   - `RemoteAiService.detectPresetFromApiKey` for all prefixes (`sk-or-`, `sk-ant-`, `AIza`, `gsk_`, `hf_`, `github_pat_`, `ghp_`, `nvapi-`, `xai-`, `pplx-`, `csk-`, `freellmapi-`, `sk-proj-`) and ambiguous/empty keys returning `null`.
   - `OpenRouterOAuthService` PKCE verifier/challenge derivation (`S256`, base64url no-padding length >= 43) and callback HTTP parsing + code exchange against a mocked `Dio`.
   - Presets uniqueness & normalized HTTPS/loopback URL checks across all 17 presets.
2. **Widget tests** (`test/widget_test.dart`):
   - Verify categorized presets (`Free Tier & OAuth` / `Cloud APIs`), OpenRouter 1-tap login card, and **Test All** / editor key auto-detection rendering cleanly.
3. **Compilation & Tests**:
   - Run `flutter test` with proxy vars cleared and `.\gradlew.bat :app:compileReleaseKotlin --no-daemon` with Android Studio JBR.
