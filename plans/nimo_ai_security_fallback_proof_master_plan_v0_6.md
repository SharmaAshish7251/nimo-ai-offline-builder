# Nimo AI — Security & Fallback-Proof Master Plan (v0.6)

**Project:** Nimo AI (100% Local On-Device AI Vibe-Coding App)  
**Target Platform:** Android (v1; Flutter codebase kept modular for future iOS)  
**Primary Stack:** Flutter (Dart) + Native Android (Kotlin, Single-Process `InferenceService`) + `llama.cpp` (JNI) + 100% On-Device Build Toolchain  
**Aligned With:** [Nimo_AI_Requirements.md](Nimo_AI_Requirements.md) (v0.6)

---

## 1. High-Level System Architecture

Nimo AI uses a **three-layer, single-process, service-owned architecture** designed so the UI stays at 60fps during token streaming, AI inference and downloads survive Activity/FlutterEngine destruction, **4 GB RAM** devices hit fast first-token times (< 2s on warm prefix), and **100% of inference, preview, and APK/AAB builds run locally on-device** (no remote build server).

```text
+-------------------------------------------------------------------------+
|                        FLUTTER PRESENTATION LAYER                       |
|  Riverpod | go_router | Chat (+Voice) | Code (+Diff) | Preview (+Tap)   |
+------------------------------------+------------------------------------+
                                     |
          MethodChannel / EventChannel + .jsonl cursor replay (same process)
                                     |
+------------------------------------v------------------------------------+
|                       KOTLIN NATIVE ANDROID LAYER                       |
|  InferenceService (ForegroundService — decoupled from Activity)         |
|   - llama.cpp via JNI on dedicated C++ pthread, atomic cancel flag      |
|   - Crash-loop / OOM pre-load safe-mode guard (SharedPreferences)       |
|   - appends sequenced RAW tokens to /files/sessions/<id>.jsonl          |
|   - in-RAM prefix reuse (n_past) + optional disk KV snapshot            |
|   - persistent notification with progress + Stop PendingIntent          |
|  WorkManager Downloader (GGUF & Packs) | Thermal, RAM & Bench Monitor   |
|  ToolRunner (Local Build Orchestrator) | Keystore & FileProvider Export |
+------------------+--------------------------------------+---------------+
                   | (JNI)                                | (in-process / nativeLibDir)
                   v                                      v
+--------------------------------+     +----------------------------------+
|     LOCAL AI ENGINE (C++)      |     |    100% ON-DEVICE TOOLCHAIN       |
| - llama.cpp (GGUF quantized)   |     | - Path A (Web Wrapper, 4 GB+):   |
| - CPU NEON (+ optional Vulkan) |     |   Pre-transpile JS/CSS + pure    |
| - Sentinel XML GBNF + loop     |     |   in-process AXML/ARSC/proto AAB |
|   detector + immutable prefix  |     |   + apksig/JAR sign (0 execve!)  |
| - 16 KB page-aligned .so       |     | - Path B1 (Light Native, 4–6 GB):|
+--------------------------------+     |   direct kotlinc/d8/aapt2 (PoC)  |
                                       | - Path B2 (Full Gradle, 8 GB+):  |
+--------------------------------+     |   JDK 17 + Gradle + offline cache|
|  DART APPLICATION & DATA       |     +----------------------------------+
| - Sentinel stream parser       |
| - Symbol/Outline code indexer  |
| - Pre-flight validator (<200ms)|
| - Path-guarded file ops & diffs|
| - Drift (SQLite) + workspace   |
| - Virtual WebView Interceptor  |
+--------------------------------+
```

### Core Architectural Invariants
1. **Single-process, service-owned LLM:** `InferenceService` runs in the **same Android process**, executing `llama.cpp` on a dedicated native C++ thread decoupled from `MainActivity` / `FlutterEngine`. Activity/Flutter destruction leaves the service alive; reconnect uses direct `MethodChannel` / `EventChannel` with zero cross-process AIDL overhead.
2. **Sequenced single-writer journal:** Kotlin appends `{seq, token}` JSON lines to `/files/sessions/<session_id>.jsonl`. Dart tracks `lastAckedSeq` in Drift, replaying unseen tokens on reconnect, validating file writes into `/files/projects/<project_id>/`, and committing finished messages to Drift.
3. **Immutable prefix caching (`n_past` reuse):** Keeping `[System Prompt + Maven Allowlist + Project Rules]` strictly immutable at the start of the prompt lets `llama.cpp` reuse the in-memory KV cache across turns—cutting time-to-first-token on 4 GB phones from ~20s to **< 2s** without slow 250 MB+ flash snapshots. (Disk `llama_state_save_file` is used only when prompt > 512 tokens, free storage > 1.5 GB, and capped at 1 snapshot <= 350 MB.)
4. **Native JNI crash-loop / OOM safe-mode guard:** Before invoking `llama_load_model`, Kotlin persists a `loading_model_attempt` flag in `SharedPreferences` and clears it on success. If native OOM/SIGSEGV kills the app twice on load, Nimo AI automatically boots in safe inference mode (`n_ctx = 1024`, CPU NEON only, Vulkan disabled) instead of crash-looping.
5. **Mutual exclusion during builds:** The LLM is unloaded (`llama_free`) before spawning any APK/AAB build so 4 GB phones never hold LLM weights + build memory concurrently.
6. **100% local execution behind `ToolRunner`:** Path A runs completely in-process (no external binary `execve` required); Path B1/B2 run from `nativeLibraryDir`; **Project ZIP export** serves as universal fallback.

---

## 2. Confirmed Tech Stack

### 2.1 Flutter Layer (UI & App Logic)
| Responsibility | Package / Technology | Notes |
|---|---|---|
| UI Framework & Theming | **Flutter (Material 3)** + **`dynamic_color`** | System / Light / Dark modes, multi-color accent themes, English & Hindi localization |
| Icons | **`font_awesome_flutter`** (`FaIcon`) | Consistent solid/regular/brand icons (compiled with `--tree-shake-icons` to keep APK small) |
| State Management | **`flutter_riverpod` + `riverpod_annotation`** | Scoped stream state (`select` / `ValueNotifier`) |
| Navigation | **`go_router`** | Workspace tabs, Model Manager, Toolchain Setup, Build History, Settings |
| Local Database | **`drift` + `sqlite3_flutter_libs`** | Projects, messages, `lastAckedSeq`, per-file diffs, models, builds |
| Preview Server | **Virtual `shouldInterceptRequest`** + optional **`shelf`** | Per-project virtual origin inside WebView; `shelf` reserved for temporary "Open in browser" |
| WebView Runtime | **`flutter_inappwebview`** | Sandboxed preview, JS console, Tap-to-Edit DOM inspector, URI scheme blocking |
| Code Editor & Highlighter | **`re_editor` + `re_highlight`** (fallback: WebView CodeMirror 6) | Virtualized lines, multi-language syntax highlighting (HTML/CSS/JS/JSX/Kotlin/Java/XML/Gradle), Light/Dark code themes, inline `+`/`-` diffs |
| Voice Input | **Android `SpeechRecognizer`** (`speech_to_text`) | Mic input + quick prompt chips in Chat for fast mobile vibe coding |
| Background Downloads | **`background_downloader`** (`WorkManager`) + **`crypto`** | Survives swipe-away; resumable; SHA-256 verification; optional HF token |
| Export & Sharing | **`path_provider`, `archive`, `share_plus`** | Project ZIP import/export; APK/AAB sharing via `FileProvider` |
| Secure Storage | **`flutter_secure_storage`** + **`local_auth`** | Android Keystore storage + optional biometric/PIN gate before release signing |
| Live Notifications & Alerts | **`firebase_core` + `firebase_messaging`** + **`flutter_local_notifications`** | FCM remote live pushes (new models/updates) + local offline task alerts + custom `NimoToast` overlay |

### 2.2 Local AI Inference Layer
| Component | Technology | Notes |
|---|---|---|
| Inference Core | **`llama.cpp` via JNI** inside Kotlin `InferenceService` | GGUF `Q4_K_M`, `IQ4_XS`, `Q3_K_M` |
| Engine Abstraction | **`InferenceEngine` (Kotlin interface)** | Allows future MediaPipe / MLC LLM integration |
| Acceleration | CPU ARM64 NEON default; optional Vulkan | Auto-falls back to CPU NEON on Vulkan init/OOM/crash guard |
| Memory & Speed Tuning | `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0`, `n_past` prefix reuse | Cuts RAM ~40–50% and drops warm TTFT to < 2s |
| Output Protocol & Reliability | **Sentinel XML tags (`<nimo_file path="...">`)** + hybrid GBNF + **n-gram loop detector** + `max_tokens` cap | Immune to triple-backtick collisions inside code; aborts infinite loops |
| Cancellation | Native C++ `std::atomic<bool>` checked per token | Instant Stop from Chat or Notification |
| Native Alignment | NDK **16 KB page-size alignment** | Mandatory for Android 15+ and Google Play |

### 2.3 Native Android Layer (Kotlin)
| Component | Technology | Notes |
|---|---|---|
| Background Execution | `ForegroundService` (`dataSync` / `specialUse`) + `PARTIAL_WAKE_LOCK` (with safety timeout) | Keeps generation/builds alive when user switches apps or swipes away |
| Notification | `NotificationCompat`, progress bar, **Stop** `PendingIntent` | Also posts "Task complete" / error notifications |
| Thermal, RAM & Bench Guard | `PowerManager.addThermalStatusListener`, `ActivityManager.MemoryInfo`, `ComponentCallbacks2.onTrimMemory` | First-run 5s benchmark tunes threads/`n_ctx`; auto-pauses on severe thermals |
| Build Runner | `ToolRunner` abstraction | Streams `stdout`/`stderr` live to Flutter via `EventChannel` |

### 2.4 100% On-Device Build Toolchain (`ToolRunner`)
- **Path A (Web Wrapper — Zero `execve` Subprocesses):** Because a WebView wrapper only changes `applicationId`, `app_name`, `versionCode`, icon PNGs, and `assets/www/*`, Kotlin patches the pre-built 16 KB-aligned template **100% in-process** (binary `AXML` + `resources.arsc` + `apksig` for APK; protobuf `AndroidManifest.xml` + `resources.pb` + ZIP/JAR signing for AAB). No `aapt2` binary or Play Feature Delivery is needed for Path A, removing OEM `noexec` risk completely.
- **Path B (Native Android — Google Play vs. Sideload Delivery):** Android 10+ requires executables (`aapt2`, `kotlinc`, ARM64 JDK) to live in `nativeLibraryDir` (`lib*.so`). Play Store builds deliver them via **Play Feature Delivery** + **Play Asset Delivery**; direct APK builds use APK splits / signed companion plugin.

| Build Path | Target Projects | Device Tier | Execution Method & Fallback |
|---|---|---|---|
| **Path A: In-Process Web Wrapper** | HTML/CSS/JS, React, Vue, Svelte, Tailwind/Bootstrap | **All tiers (4 GB+)** | **Pre-transpile** JSX/Vue/Svelte + CSS once during export into compact `bundle.js`/`bundle.css` (~100–300 KB, removing ~10–14 MB Babel/esbuild bloat) → in-process AXML/ARSC/proto patching + `apksig`/JAR sign (< 1–3s). Fallback: Project ZIP export. |
| **Path B1: Light Native (PoC)** | Simple single-module Kotlin/Java/XML apps | **4–6 GB** (if `S4-lite` passes) | Direct `kotlinc`/`javac` + `d8` + `aapt2` without Gradle daemon (~300–500 MB peak RAM). Fallback: Project ZIP export for desktop Android Studio. |
| **Path B2: Full Gradle** | Multi-file Kotlin / Java / Jetpack Compose | **8 GB+ RAM** (6 GB warning mode) | Embedded ARM64 JDK 17 + Gradle (`--no-daemon`, `workers.max=1`, `parallel=false`) + offline Maven cache + **curated dependency allowlist in immutable prompt prefix**. Fallback: Project ZIP export. |

---

## 3. Simple, Engaging App Design & Navigation Flow

### 3.1 UI Philosophy: Calm, Chat-First Mobile UI (Progressive Disclosure)
To keep Nimo AI effortless for beginners while powerful for developers—and snappy on **4 GB RAM**—the main workspace hides IDE clutter (permanent side file trees, multi-row device toolbars, raw logs, and technical jargon like `n_ctx` or `Q4_K_M`) behind clean menus and bottom sheets.

- **Instant Value on First Launch:** Do not block new users behind a model-download or benchmark wall. Open directly into the clean Chat screen with **interactive Starter Templates** they can preview immediately while the recommended lightweight model downloads in the background (progress ring on the header Download pill), and run the 5s hardware calibration silently.
- **Seamless Chatbot Migration (Phase 1):** Preserve existing **Download** and **Appearance** header controls, **Language** (`EN`/`HI`), **Log in / Guest**, and **Get help**; migrate existing saved chats into Drift (`type = 'chat_only'`, upgradeable to coding projects) and index any valid local `.gguf` files.
- **Zero-Clutter Visual Rhythm & Consistent Iconography:** Use **`font_awesome_flutter`** across tabs, header, drawer, file badges (`.html`, `.css`, `.js`, `.kt`, `.java`), Milestone Card steps, and `NimoToast` alerts (with Flutter `--tree-shake-icons` so unused glyphs add zero bloat). Pair with lightweight Flutter implicit animations and light system haptics (`HapticFeedback.lightImpact`)—zero heavy animation engines (Lottie/Rive) on 4 GB RAM.
- **Light / Dark Mode + Multi-Color Accent Theme:** Support **System / Light / Dark** modes paired with user-selectable **multi-color accent palettes** (*Ocean Blue*, *Emerald Mint*, *Royal Indigo*, *Sunset Coral*, *Amber Gold*, plus optional Android 12+ *Dynamic Color* via `dynamic_color`). Theme preferences persist in `SharedPreferences` for zero-flash startup and automatically sync `ColorScheme.fromSeed`, `NimoToast`/pop-up tints, and the Code editor's Light/Dark syntax theme.

### 3.2 Screen Map (3 Clean Tabs)
```text
+-------------------------------------------------------------------+
| Header: [=]  Nimo AI  [Model Status Pill]       [Download] [Theme]|
| Tabs:   [   Chat   ]   [   Code • ]   [   Preview • ]             |
+-------------------------------------------------------------------+
|  Chat (Default)     | Code (Clean Viewer) | Preview (Full-Bleed)  |
|                     |                     |                       |
|  - Empty state:     |  - Single top pill: |  - 85%+ full-bleed    |
|    "What do you     |    [index.html v]   |    running app frame  |
|    want to build?"  |    + [Copy] [Undo]  |                       |
|  - 3–4 Idea Cards   |    + [...] menu     |  - Friendly error     |
|  - Live Milestone   |    (New/Rename/Del/ |    banner only on fail|
|    Card (in-flight) |     Diff View)      |    ("Fix Automatically|
|  - [Open Preview]   |  - Virtualized code |     " + Details toggle|
|  - 2–3 Follow-up    |    viewer/editor    |  - Clean 3-btn bar:   |
|    suggestion chips |                     |    [Refresh]          |
|  - Clean input bar: |                     |    [Tap to Edit]      |
|    [Mic] [Send/Stop]|                     |    [Export App] [...] |
+---------------------+---------------------+-----------------------+

Navigation Drawer (Sidebar — Power Settings Tucked Away):
- [+ New Project]
- Recent Projects (Rename / Duplicate / Delete)
- Menu: Model Manager | Build History | Native Toolchain | Log in | Appearance | Language | Help
- Footer: Guest / Local Profile
```

### 3.3 Engagement Mechanics During Local AI Wait Times
On-device models take **10–40 seconds** to generate an app. Keep the user engaged without dumping walls of raw code into Chat:
1. **Live "What Nimo is Doing" Milestone Card (in Chat):** Streams real plain-English progress derived from `<nimo_file>` events:
   - `● Understanding your idea…` *(fills the initial prefill wait)*
   - `✓ Planned 3 files`
   - `● Writing index.html (48 lines)…` *(live line counter ticking smoothly)*
   - `✓ App ready!` → shows a prominent **`[ ▶ Open Preview ]`** CTA button right inside the card.
2. **1-Tap Follow-Up Suggestion Chips:** Immediately after generation finishes, display 2–3 contextual chips (*"Add dark mode"*, *"Make buttons bigger"*, *"Save data offline"*) so users keep iterating with one tap.
3. **Live Tab Dots:** Subtle indicator dots pulse once on `Code` and `Preview` as files finish writing so users naturally explore their app.
4. **Friendly Error Recovery:** Never overwhelm users with raw stack traces. Show `"Preview hit a snag"` + a single **`[Fix Automatically]`** button (with raw console/Gradle logs hidden behind `"View details"`).

### 3.4 Beautiful Toasts, Pop-Ups & Live Firebase Notifications

#### A. Firebase Live Notifications (FCM-Only, Offline-Safe & Privacy-Preserving)
- **Dual Notification Architecture:**
  - **Remote Live Notifications (`firebase_messaging`):** Delivers live updates when online (new verified GGUF models, template drops, toolchain/security alerts) segmented by device tier topics (`tier_4gb`, `tier_8gb`), with `go_router` deep-linking when tapped.
  - **Offline Task Notifications (`NotificationCompat` / `flutter_local_notifications`):** Local generation progress, task completion, and APK/AAB build completion remain **100% local**, so Nimo AI works completely offline in airplane mode.
- **4 GB & Privacy Guardrails:** Bundle **FCM only** (`firebase_core` + `firebase_messaging`)—disable Firebase Analytics/Crashlytics data collection so prompts, chats, and generated code **never** leave the device. Initialize Firebase lazily after the first UI frame (`addPostFrameCallback`) to keep app cold-start fast.

#### B. Unified `NimoToast` & Pop-Up Design System (60fps on 4 GB RAM)
- **Floating `NimoToast` Overlay:** Non-blocking animated Material 3 pill (top banner for incoming foreground FCM pushes with 1-tap action chip; bottom pill above input bar for quick states like `"Model ready — offline"`, `"Copied index.html"`, `"Reverted file"`, or `"Phone warming up — pausing gently"`), with swipe-to-dismiss and subtle haptic feedback.
- **Styled Pop-Ups (Dialogs & Sheets — Zero Harsh OS Alerts):**
  - **Build Celebration Pop-Up:** Shown when APK/AAB export succeeds (`"Your App is Ready!"`, size badge, `[Install / Share App]` primary button).
  - **Pre-Permission Pop-Up:** Warm modal explaining why notifications help (*"Know the instant your app finishes building or new fast models arrive"*) before triggering the Android 13+ `POST_NOTIFICATIONS` OS prompt.
  - **Confirmation Pop-Ups:** Rounded Material 3 modals for destructive actions (overwrite/delete files, delete project).
  - **Live Update Hero Pop-Up:** Opens cleanly when a user taps a Firebase notification to highlight new models or features.
- **4 GB GPU Performance Rule:** Avoid expensive `BackdropFilter` Gaussian blurs over live WebViews; use crisp Material 3 `surfaceContainerHigh` surface tints and soft elevation shadows for smooth 60fps animations.

### 3.5 Secondary Screens & Bottom Sheets (Progressive Disclosure)
1. **File Picker Bottom Sheet (from Code tab):** Tapping `[index.html v]` opens a simple file list with New/Rename/Delete and a toggle for `+/- Diff` view.
2. **Preview Overflow Menu (`...`):** Holds Rotate, Phone/Tablet/Desktop width presets, Page switcher, Open in Browser, and Console details.
3. **Export App Sheet (from `[Export App]`):** Simple 3-choice sheet: **Install / Share App (APK)**, **Play Store Bundle (AAB)**, or **Source Code (ZIP)**, with release keystore options tucked under *Advanced Signing*.
4. **Appearance & Theme Pop-Up (from Header Theme icon or Drawer):** Instant picker for **Light / Dark / System** mode + **Multi-Color Theme swatches** (plus Dynamic Color toggle), updating the entire app and Code syntax theme live without restart.
5. **Model Manager:** Plain-language tiers (*Fast — Recommended for your phone*, *Balanced*, *Pro*) with RAM compatibility badges, `WorkManager` progress, Hugging Face token, and custom `.gguf` import.
6. **Toolchain Manager & Build History:** Hidden from casual web users unless they create a native Kotlin/Java project or inspect past exports.
7. **Background Reliability Guide:** Concise, visual card shown only when background generation is first started on OEMs like Xiaomi, Oppo, Vivo, Realme, or Samsung.

---

## 4. Defense-in-Depth Security Architecture

1. **Per-Project Virtual Origin Isolation (`shouldInterceptRequest`):**
   - Serve project assets inside `flutter_inappwebview` from virtual per-project origins (`https://<project_id>.nimo.local/`).
   - **Benefits:** Isolates `localStorage`, `IndexedDB`, and cookies per project; eliminates `127.0.0.1` port exposure; removes `network_security_config.xml` cleartext HTTP exceptions; eliminates query-param bearer-token leaks.
   - **Open in browser:** Spins up a temporary `shelf` server on `127.0.0.1:<port>` with an ephemeral path prefix that auto-stops when backgrounded.
2. **WebView Sandboxing, CSP & URI Blocking:**
   - Disable `allowFileAccess`, `allowFileAccessFromFileURLs`, and `allowUniversalAccessFromFileURLs`.
   - Expose **zero** native JS bridges except a read-only console-log forwarder and the opt-in **Tap-to-Edit** DOM selector listener (returns tag/class/HTML snippet only, no app state access).
   - Block `intent://`, `file://`, `content://`, `tel:`, `mailto:`, and `sms:` schemes in `shouldOverrideUrlLoading`.
   - Deny `onPermissionRequest` (camera, mic, geolocation) unless explicitly approved by the user.
   - Enforce exfiltration-blocking CSP (`default-src 'self' https://<project_id>.nimo.local; connect-src 'none'; object-src 'none'; img-src 'self' data: blob:;`). Permit `'unsafe-inline'` / `'unsafe-eval'` *only* inside Preview when runtime compilers are active; exported pre-transpiled Path A apps don't even need `'unsafe-eval'`.
3. **Universal Path Traversal & Zip Slip Guard:**
   - Canonicalize paths and enforce `canonicalPath.startsWith(projectRootCanonical)` across **all** entry points: LLM `<nimo_file>` writes, manual Code editor create/rename/delete, ZIP import/export, and virtual server routing. Reject `..`, URL-encoded `..`, symlinks, and absolute paths.
   - Require explicit confirmation before overwriting/deleting files and snapshot a diff checkpoint first.
4. **Model & Supply-Chain Integrity:**
   - Pin trusted **SHA-256** checksums in the built-in catalog (cross-checked with Hugging Face LFS `oid` metadata) and verify after `WorkManager` download completes.
   - Validate GGUF headers safely before loading; clearly label user-imported GGUFs as unverified.
5. **Keystore & Signing Security:**
   - Store release keystore passwords/aliases strictly in **Android Keystore** (`flutter_secure_storage`), optionally gated by **`local_auth` (Biometric / Device PIN)** before signing.
   - Support **AES-256-GCM + PBKDF2/Argon2id** encrypted `.nimo-keystore` backup export + Google Play App Signing guidance.
6. **100% On-Device Privacy & FCM Isolation:**
   - Zero cloud build servers, zero code uploads, zero prompt/code analytics. Network access is used *only* for explicit Hugging Face model downloads, Play toolchain packs, and optional topic-based **Firebase Cloud Messaging** notifications (FCM analytics/telemetry disabled).

---

## 5. Fallback-Proof Technical Workflows

### 5.1 Sentinel XML Streaming, Milestone Card & Inline Diff Separation
A deterministic state machine in Dart consumes sequenced `.jsonl` tokens (`{seq, token}`):
- Normal text → appended to the active **Chat** message stream.
- Sentinel tags (`<nimo_file path="index.html">...</nimo_file>` or `<nimo_edit path="...">...</nimo_edit>`):
  - **Immune to triple backticks** inside generated code (e.g., docs/template literals).
  - Chat updates the single **Live Milestone Card** (`● Writing index.html (48 lines)…` → `✓ App ready! [ ▶ Open Preview ]`) plus 2–3 follow-up chips on completion.
  - Code tokens stream into the **Code** tab's active file buffer (manual editing locked for that file during streaming). Existing files show inline **`+added` / `-removed` diff highlights** with a **per-file Undo** button.
- UI updates batch every **50 ms** (4 GB) or **30 ms** (6 GB+).

### 5.2 Symbol-Indexed Context, GBNF & Loop Prevention
- **Symbol/Outline Indexer (~150 tokens):** Instead of dumping entire files into `n_ctx = 2048` on 4 GB phones, Dart extracts a compact project outline (HTML IDs, JS function names, CSS classes, Kotlin signatures) and loads full content *only* for active/error-referenced files.
- **4 GB Tier (`n_ctx = 2048`, 0.5B–1.5B):**
  - Uses **hybrid GBNF grammar** (brief explanation + `<nimo_file path="...">` blocks) + whole-file output.
  - **N-gram loop detector** halts generation if identical 16-token sequences repeat 3+ times.
- **6 GB+ Tier (`n_ctx = 4096+`, 3B–7B):**
  - Uses `<nimo_edit>` search/replace blocks for existing files and `<nimo_file>` for new files. On search mismatch, auto-retries once with the live snippet before falling back to whole-file rewrite.
- **Immutable Prompt Prefix (`n_past`):** `[System Prompt + Offline Maven Allowlist]` sits unchanged at token index 0 so `llama.cpp` reuses its in-RAM KV cache across turns.

### 5.3 Pre-Flight Static Validator & Auto-Fix Cap
- **Pre-Flight Check (< 200 ms):** Before launching Preview or Build, Dart validates HTML tag balance, local `<script>`/`<link>` paths, JS syntax, `AndroidManifest.xml` structure, and Kotlin/Java imports against the **offline Maven allowlist**—catching missing imports in 50 ms before Gradle runs.
- **Auto-Fix Loop Guard:** Clicking **"Ask AI to fix this"** from Preview JS Console or Build Logs feeds the error + file snippet back into Chat, capped at **2 auto-fix retries with error-hash deduplication**. If the same error repeats, Nimo AI stops and offers manual edit or per-file rollback.

### 5.4 Background Execution, Safe Stop & Crash Recovery
1. User taps **Send** → Flutter starts `InferenceService` and attaches to `EventChannel`.
2. Service runs inference on native C++ thread, writing `{seq, token}` to `/files/sessions/<id>.jsonl` and updating the persistent notification.
3. On Activity kill / app reopen, Flutter queries `InferenceService`, replays `seq > lastAckedSeq` from `.jsonl`, and seamlessly resumes live streaming.
4. **Safe Stop (Chat or Notification):** Sets atomic C++ `cancel_flag = true` → halts on next token → marks output `[Stopped]` (or rolls back to pre-turn checkpoint) → stops `ForegroundService`.

### 5.5 Offline Web Preview & Fast Pre-Transpiled Export
1. **Preview:** App assets bundle `/vendor/*` (`react`, `react-dom`, `esbuild-wasm`/`@babel/standalone` with import maps, `vue`, `svelte`, `tailwindcss`, `bootstrap`). `flutter_inappwebview` loads `https://<project_id>.nimo.local/index.html` and supports **Tap-to-Edit** element selection.
2. **Path A Export (Pre-Transpiled + In-Process):** Before packaging, Nimo AI invokes its headless bundler **once** to compile JSX/Vue/Svelte + CSS into compact static `bundle.js` + `bundle.css` (~100–300 KB). Kotlin then patches binary `AXML`/`resources.arsc` (APK) or protobuf `AndroidManifest.xml`/`resources.pb` (AAB) **in-process** and signs via `apksig`—producing a tiny, instant-start offline APK/AAB in **< 3 seconds**.

---

## 6. Local Storage & Directory Layout

### 6.1 Drift (SQLite) Schema
- `projects`: `id`, `name`, `type` (`web` | `android_native`), `framework`, `package_id`, `root_path`, `created_at`, `updated_at`
- `messages`: `id`, `project_id`, `role`, `content`, `last_acked_seq`, `status` (`streaming` | `complete` | `stopped` | `error`), `created_at`
- `checkpoints`: `id`, `project_id`, `message_id`, `file_path`, `base_checkpoint_id`, `diff_path`, `created_at` *(per-file diff checkpoints, capped at 20 turns per project)*
- `models`: `id`, `hf_repo`, `filename`, `local_path`, `size_bytes`, `sha256`, `license`, `is_verified`, `is_active`
- `builds`: `id`, `project_id`, `format` (`apk` | `aab` | `zip`), `path_used` (`web_wrapper` | `light_native` | `gradle`), `status`, `output_path`, `log_path`, `created_at`

### 6.2 Filesystem Layout (App-Private Storage)
```text
/data/user/0/com.nimo.ai/files/
+-- models/          # Downloaded .gguf models + optional 1 active KV-cache snapshot (<=350 MB)
+-- sessions/        # Append-only sequenced token journals (.jsonl)
+-- toolchain/       # Non-executable toolchain assets (offline Maven cache, templates)
+-- keystores/       # Debug and release keystores (passwords in Android Keystore)
+-- projects/        # Per-project source trees + per-file diff checkpoints
+-- exports/         # Built .apk, .aab, and .zip artifacts ready to share/install
```

---

## 7. Device Tiers, 4 GB Performance & Target Metrics

### 7.1 Device Tiers & Commercial Model Policy
| Tier | RAM | Free Storage | Approved Commercial Model Profile | Local Build Support |
|---|---|---|---|---|
| **Minimum (Low-RAM)** | **4 GB** | 6 GB | **Qwen2.5-Coder 0.5B / 1.5B** (`Q4_K_M` / `IQ4_XS`, **Apache 2.0**), `n_ctx = 2048` | Path A (In-Process Web APK/AAB); Path B1 (if `S4-lite` passes) + ZIP export |
| **Recommended** | **6–8 GB** | 15 GB | Commercial-licensed **3B** coding model (`Q4_K_M`), `n_ctx = 4096` *(Exclude Qwen2.5-Coder 3B — `qwen-research` license)* | Path A + Path B1; Path B2 (Gradle) on 8 GB+ (6 GB warning) |
| **High-End** | **12 GB+** | 20 GB+ | **Qwen2.5-Coder 7B** (`Q4_K_M`, ~4.5 GB, **Apache 2.0**), `n_ctx = 4096+` | Full Path A + Path B2 (Native Gradle) |

### 7.2 Memory & `lmkd` Guardrails (4 GB RAM Safe)
- **Single-Heavy-Task Budget:** WebView is paused/disposed when off the Preview tab. Live reload during streaming is enabled on **6 GB+ only**; on 4 GB, preview reloads after generation completes, and an idle LLM unloads after 60s in Preview.
- **`llama.cpp` 4 GB Tuning:** `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0`, `n_ctx = 2048`, `n_batch = 128`, `n_threads` auto-tuned by 5s hardware benchmark (`<= 4`).
- **Native Gradle (8 GB+ / 6 GB Warning):** `-Xmx1536m --no-daemon` (or `-Xmx768m` profile on 6 GB), `org.gradle.parallel=false`, `org.gradle.workers.max=1`. Never run Gradle alongside loaded LLM.
- **Android Hooks:** `ComponentCallbacks2.onTrimMemory` flushes caches and unloads idle models on `RUNNING_LOW` / `RUNNING_CRITICAL`. `PowerManager.addThermalStatusListener` auto-pauses at `THERMAL_STATUS_SEVERE`.

### 7.3 Target Metrics (Validated in Phase 0 & QA)
| Metric | 4 GB Tier | 6–8 GB Tier | 12 GB+ Tier |
|---|---|---|---|
| Generation speed | 8–15 tok/s (1.5B) | 5–12 tok/s (3B) | 3–8 tok/s (7B) |
| Warm TTFT (`n_past` prefix hit) | < 2 s | < 2.5 s | < 4 s |
| Model load time | < 8 s | < 12 s | < 20 s |
| Path A in-process build (APK/AAB) | < 5 s | < 3 s | < 3 s |
| UI frame rate while streaming | 60 fps | 60 fps | 60 fps |
| Survives swipe-away mid-generation | 100% on matrix | 100% | 100% |

---

## 8. Play Store, Policy & Licensing Compliance

- **16 KB Page-Size Alignment:** Enforced on Nimo AI's `.so` libraries (`llama.cpp`, `sqlite3`) and any native libraries inside exported AABs.
- **No Unverified Dynamic Code Downloads:** Path A requires **zero external executables**; Play builds package Path B toolchain executables via **Play Feature Delivery** (`lib*.so`), and direct APK builds use APK splits / signed companion plugin.
- **Permissions:** Default to **`FileProvider` Share / Export** on Play builds (avoid `REQUEST_INSTALL_PACKAGES`); declare `ForegroundService` type (`dataSync` / `specialUse`) and handle Android 13+ `POST_NOTIFICATIONS`.
- **Model Licensing:** Display exact license per model; exclude non-commercial `qwen-research` models (e.g., Qwen2.5-Coder 3B) from default catalog.

---

## 9. Phase 0: Mandatory Prototype Spikes (Decision Gates)

| Spike | Validation Goal | Pass Criteria | Local Fallback if Failed |
|---|---|---|---|
| **S1: Service Inference** | Single-process Kotlin `ForegroundService` + JNI + crash-loop safe-mode survives swipe-away & OEM battery managers | 10-min generation completes on 3+ OEMs (Xiaomi/Oppo/Samsung) | OEM reliability guide + chunked `.jsonl` resume |
| **S2: In-Process Web APK & Pre-Transpile** | Pre-transpile React/Tailwind to `bundle.js`/`bundle.css` + patch AXML/`resources.arsc` + `apksig` in Kotlin | Valid installable APK in < 5s with 0 `execve` subprocesses | Fallback to `aapt2` (`nativeLibraryDir`) or Project ZIP |
| **S3: In-Process Web AAB** | Patch protobuf `AndroidManifest.xml`/`resources.pb` + JAR-sign AAB in Kotlin | Passes `bundletool validate` and installs cleanly | Ship APK locally + Project ZIP for Play AAB packaging |
| **S4-lite: Light Native** | Direct `kotlinc`/`javac` + `d8` + `aapt2` (no Gradle) on 4–6 GB phone | Builds minimal Kotlin/XML APK within 500 MB RAM | Scope 4 GB local builds strictly to Path A (Web) + ZIP |
| **S4-full: Native Gradle** | Minimal Compose/Kotlin Gradle build on 8 GB phone (`--no-daemon`) | Succeeds cleanly with offline Maven cache | Keep Path B1 (Light Native) + ZIP export for Android Studio |
| **S5: Sentinel GBNF, Prefix Cache & Loop Guard** | Sentinel XML GBNF + symbol outline + `n_past` reuse + loop detector on 1.5B & 3B/7B | >=75% valid edits across 30 prompts & < 2s warm TTFT | Template-guided whole-file generation |

---

## 10. MVP Roadmap

| Phase | Scope | Exit Criteria |
|---|---|---|
| **0: Spikes** | Execute S1–S5; lock commercial 3B model & offline Maven allowlist | Decision gates passed; fallbacks confirmed |
| **1: Migration, Benchmark & Shell** | Audit existing chatbot; migrate chats/models; 5s device benchmark; Chat (+Voice)/Code/Preview tabs, templates, Light/Dark + multi-color themes, FontAwesome icons, EN/HI | Complete themed UI, calibration & migrated data |
| **2: Inference & Downloads** | `WorkManager` downloader (SHA-256), Model Manager, single-process `InferenceService` + JNI crash guard + `.jsonl` cursor, Stop, Firebase FCM + `NimoToast` | Swipe-away survival, < 2s warm TTFT, live pushes & toasts |
| **3: Vibe-Coding Core** | Sentinel XML parser, symbol indexer, `re_editor` + `re_highlight` syntax highlighter (Light/Dark themes), path-traversal guard, inline diffs + per-file undo, loop detector | Multi-turn edits with highlighted code & per-file undo |
| **4: Secure Preview & Pre-Flight** | Virtual `shouldInterceptRequest` origin, CSP + URI blocking, pre-flight validator, Tap-to-Edit inspector, JS console + capped Fix AI, Open in Browser | Isolated offline preview + smart fix loop |
| **5: Local Build & Export** | Path A (pre-transpiled in-process APK/AAB), AES-256-GCM keystore backup + biometric gate, ZIP export, Build History | Valid signed < 5s APK/AAB with zero `execve` |
| **6: Native & Hardening** | Path B1/B2, automated unit/security tests, OEM & 4 GB/8 GB/12 GB stress QA, Play audit | All automated & device QA pass |

---

## 11. Automated Testing & QA Device Matrix

### 11.1 Automated Test Suite (CI / Local)
- **Unit tests:** `.jsonl` cursor replay & deduplication; Sentinel XML `<nimo_file>`/`<nimo_edit>` parser (incl. nested triple-backticks); symbol outline extractor; pre-flight static validator; n-gram loop detector; auto-fix error-hash cap.
- **Security tests:** Path traversal & Zip Slip rejection (`..`, URL-encoded paths, symlinks); WebView URI scheme blocking (`intent://`, `file://`); CSP header enforcement; SHA-256 checksum rejection.
- **Integration tests:** In-process Path A APK/AAB patching & pre-transpilation (`apksigner verify`, `bundletool validate`); JNI safe-mode fallback after simulated crash; AES-256-GCM keystore export/import round-trip.

### 11.2 Manual QA Device Matrix
- **Devices:** One **4 GB** low-end phone, one **6–8 GB** mid-range phone, one **12 GB** flagship (Samsung, Xiaomi/Redmi, Oppo/Vivo/Realme; Android 15 + 16 KB page-size target).
- **Scenarios:** 5s first-run benchmark; swipe-away & reopen mid-generation; 10-min screen-lock run; Stop from Chat & Notification; Voice prompt input; Tap-to-Edit DOM selection; Light/Dark & multi-color theme switching + syntax highlighter contrast check; foreground/background FCM notification → `NimoToast`/deep-link pop-up; pre-permission & celebration pop-ups; `WorkManager` download resume; `onTrimMemory` unload/reload; thermal pause/resume; per-file Undo checkpoint; capped auto-fix loop; full airplane-mode offline run; EN/HI & accessibility checks.

---

## 12. Remaining Open Questions for Client Sign-Off
1. **Release channel:** Google Play only, direct APK sideloading, or both? *(Determines Path B delivery via Play Feature Delivery vs. split/companion APK and `PackageInstaller` scope.)*
2. **4 GB Native Kotlin/Java scope:** If Spike `S4-lite` proves too slow/heavy on 4 GB phones, is limiting 4 GB local APK/AAB builds to **Web projects (Path A)** + **ZIP export** (while reserving local Native builds for 6–8 GB+) acceptable?
3. **3B Model Selection:** Which commercial-licensed 3B model (e.g., Llama 3.2 3B / SmolLM / Granite / StarCoder) is approved for the 6–8 GB tier?
4. **Target timeline & MVP cut-line:** What are the target launch date and must-have scope for v1.0?
