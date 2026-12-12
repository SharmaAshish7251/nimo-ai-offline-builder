# Nimo AI — Security & Fallback-Proof Master Plan (v0.7)

**Project:** Nimo AI (100% Local On-Device AI Vibe-Coding App + Optional GitHub/Vercel Publish)  
**Target Platform:** Android (v1; Flutter codebase kept modular for future iOS)  
**Primary Stack:** Flutter (Dart) + Native Android (Kotlin, Single-Process `InferenceService`) + `llama.cpp` (JNI) + On-Device Build Toolchain + GitHub/Vercel REST APIs  
**Aligned With:** [Nimo_AI_Requirements.md](Nimo_AI_Requirements.md) (v0.7)

---

## 1. High-Level System Architecture

Nimo AI uses a **three-layer, single-process, service-owned architecture** designed so the UI stays at 60fps during token streaming, AI inference and downloads survive Activity/FlutterEngine destruction, **4 GB RAM** devices run smoothly, and **100% of AI generation, preview, and APK/AAB builds run locally on-device**—with optional, opt-in **1-tap GitHub Push & Vercel Live Deploy** via lightweight HTTPS APIs (zero `git` or `node` binaries on phone).

```text
+-------------------------------------------------------------------------+
|                        FLUTTER PRESENTATION LAYER                       |
|  Riverpod | go_router | Chat (+Voice) | Code (+Diff) | Preview (+Tap)   |
|  Material 3 (Light / Dark / AMOLED + Multi-Color) | FontAwesome | Toast |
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
|   - persistent notification with progress + Stop / Quick Actions        |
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
| - Symbol/Outline code indexer  |     +----------------------------------+
| - Pre-flight & Secret Scanner  |---->| OPTIONAL PUBLISH (Opt-in HTTPS)  |
| - Path-guarded file ops & diffs|     | - GitHub REST / Git Data API     |
| - Drift (SQLite) + Sweeper     |     | - Vercel Deployments v13 API     |
| - Virtual WebView Interceptor  |     |   (0 git/node binaries needed!)   |
+--------------------------------+     +----------------------------------+
```

### Core Architectural Invariants
1. **Single-process, service-owned LLM:** `InferenceService` runs in the **same Android process**, executing `llama.cpp` on a dedicated native C++ thread decoupled from `MainActivity` / `FlutterEngine`. Activity/Flutter destruction leaves the service alive; reconnect uses direct `MethodChannel` / `EventChannel` with zero cross-process AIDL overhead.
2. **Sequenced single-writer journal:** Kotlin appends `{seq, token}` JSON lines to `/files/sessions/<session_id>.jsonl`. Dart tracks `lastAckedSeq` in Drift, replaying unseen tokens on reconnect, validating file writes into `/files/projects/<project_id>/`, and cleaning up committed journals automatically.
3. **Immutable prefix caching (`n_past` reuse):** Keeping `[System Prompt + Maven Allowlist + Project Rules]` strictly immutable at the start of the prompt lets `llama.cpp` reuse the in-memory KV cache across turns—cutting warm TTFT on 4 GB phones from ~20s to **< 2s** without slow 250 MB+ flash snapshots.
4. **Native JNI crash-loop / OOM safe-mode guard:** Before invoking `llama_load_model`, Kotlin persists `loading_model_attempt` in `SharedPreferences` and clears it on success. After 2 native load crashes, Nimo AI automatically boots in safe mode (`n_ctx = 1024`, CPU NEON only, Vulkan disabled).
5. **Mutual exclusion during builds:** The LLM is unloaded (`llama_free`) before spawning any APK/AAB build so 4 GB phones never hold LLM weights + build memory concurrently.
6. **100% local AI & APK/AAB execution; strictly opt-in publish:** Code generation, preview, and APK/AAB packaging run locally offline; GitHub Push and Vercel Deploy run **only** on explicit user action behind secret-scanning and consent guards.

---

## 2. Confirmed Tech Stack

### 2.1 Flutter Layer (UI & App Logic)
| Responsibility | Package / Technology | Notes |
|---|---|---|
| UI Framework & Theming | **Flutter (Material 3)** + **`dynamic_color`** | System / Light / Dark / **AMOLED Pure Black**, multi-color accents, English & Hindi |
| Icons & Code Font | **`font_awesome_flutter`** (`--tree-shake-icons`) + **`JetBrains Mono`** | Consistent FaIcons across UI; crisp bundled monospace font + pinch-to-zoom code |
| State Management | **`flutter_riverpod` + `riverpod_annotation`** | Scoped stream state (`select` / `ValueNotifier`) |
| Navigation | **`go_router`** | Workspace tabs, Model Manager, Updates Inbox, Integrations, Build History, Settings |
| Local Database | **`drift` + `sqlite3_flutter_libs`** | Projects, messages, `lastAckedSeq`, per-file diffs, models, builds/deploys, FCM inbox |
| Preview Server | **Virtual `shouldInterceptRequest`** + optional **`shelf`** | Per-project virtual origin inside WebView; `shelf` reserved for temporary "Open in browser" |
| WebView Runtime | **`flutter_inappwebview`** | Sandboxed preview, JS console, Tap-to-Edit DOM inspector, URI scheme blocking |
| Code Editor & Highlighter | **`re_editor` + `re_highlight`** (fallback: WebView CodeMirror 6) | Virtualized lines, syntax highlighting (HTML/CSS/JS/JSX/Kotlin/Java/XML/Gradle), Light/Dark code themes, inline `+`/`-` diffs |
| Voice Input | **Android `SpeechRecognizer`** (`speech_to_text`) | Mic input + quick prompt chips in Chat |
| Background Downloads | **`background_downloader`** (`WorkManager`) + **`crypto`** | Survives swipe-away; resumable model downloads; SHA-256 verification |
| GitHub & Vercel APIs | **`dio`** (lightweight REST client) | Pure HTTPS GitHub Device Flow + Git Data API + Vercel Deployments API (< 5 MB RAM; 0 native CLIs) |
| Export & Sharing | **`path_provider`, `archive`, `share_plus`** | Project ZIP import/export; APK/AAB sharing via `FileProvider` |
| Secure Storage | **`flutter_secure_storage`** + **`local_auth`** | Android Keystore (release keystore passwords, HF/GitHub/Vercel tokens) + optional biometric/PIN gate |
| Live Notifications & Alerts | **`firebase_core` + `firebase_messaging`** + **`flutter_local_notifications`** | FCM remote pushes (stored in Updates Inbox) + local offline task alerts with quick actions + `NimoToast` |

### 2.2 Local AI Inference Layer
| Component | Technology | Notes |
|---|---|---|
| Inference Core | **`llama.cpp` via JNI** inside Kotlin `InferenceService` | GGUF `Q4_K_M`, `IQ4_XS`, `Q3_K_M` |
| Engine Abstraction | **`InferenceEngine` (Kotlin interface)** | Allows future MediaPipe / MLC LLM integration |
| Acceleration | CPU ARM64 NEON default; optional Vulkan | Auto-falls back to CPU NEON on Vulkan init/OOM/crash guard |
| Memory & Speed Tuning | `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0`, `n_past` prefix reuse | Cuts RAM ~40–50% and drops warm TTFT to < 2s |
| Output Protocol & Reliability | **Sentinel XML tags (`<nimo_file path="...">`)** + hybrid GBNF + **n-gram loop detector** + `max_tokens` cap | Immune to triple-backtick collisions; aborts infinite token loops |
| Cancellation | Native C++ `std::atomic<bool>` checked per token | Instant Stop from Chat or Notification |
| Native Alignment | NDK **16 KB page-size alignment** | Mandatory for Android 15+ and Google Play |

### 2.3 Native Android Layer (Kotlin)
| Component | Technology | Notes |
|---|---|---|
| Background Execution | `ForegroundService` (`dataSync` / `specialUse`) + `PARTIAL_WAKE_LOCK` (with safety timeout) | Keeps generation/builds alive when user switches apps or swipes away |
| Notification | `NotificationCompat`, progress bar, **Stop** `PendingIntent` | Posts completion notifications with **`[Open Preview]`** and **`[Install / Share]`** actions |
| Thermal, RAM & Bench Guard | `PowerManager.addThermalStatusListener`, `ActivityManager.MemoryInfo`, `ComponentCallbacks2.onTrimMemory` | Silent 5s first-run benchmark tunes threads/`n_ctx`; auto-pauses on severe thermals |
| Build Runner | `ToolRunner` abstraction | Streams `stdout`/`stderr` live to Flutter via `EventChannel` |

### 2.4 100% On-Device Build Toolchain (`ToolRunner`) + Optional Publish
- **Path A (Web Wrapper — Zero `execve` Subprocesses):** Kotlin patches the pre-built 16 KB-aligned WebView template **100% in-process** (binary `AXML` + `resources.arsc` + `apksig` for APK; protobuf `AndroidManifest.xml` + `resources.pb` + ZIP/JAR signing for AAB), supporting custom launcher icon + accent background generated in the Export sheet.
- **Path B (Native Android — Play vs. Sideload):** Executables (`aapt2`, `kotlinc`, ARM64 JDK) live in `nativeLibraryDir` (`lib*.so`). Play builds use **Play Feature Delivery** + **Play Asset Delivery**; direct APK builds use APK splits / signed companion plugin.

| Target / Path | Scope | Device Tier | Execution Method & Fallback |
|---|---|---|---|
| **Path A: In-Process Web Wrapper** | HTML/CSS/JS, React, Vue, Svelte, Tailwind/Bootstrap | **All tiers (4 GB+)** | **Pre-transpile** JSX/Vue/Svelte + CSS once during export into compact `bundle.js`/`bundle.css` (~100–300 KB) + copy `/vendor/lucide-icons.js` if used → in-process AXML/ARSC/proto patching + `apksig`/JAR sign (< 3–5s). Fallback: Project ZIP. |
| **Path B1: Light Native (PoC)** | Simple single-module Kotlin/Java/XML apps | **4–6 GB** (if `S4-lite` passes) | Direct `kotlinc`/`javac` + `d8` + `aapt2` without Gradle daemon (~300–500 MB peak RAM). Fallback: Project ZIP for desktop Android Studio. |
| **Path B2: Full Gradle** | Multi-file Kotlin / Java / Jetpack Compose | **8 GB+ RAM** (6 GB warning) | Embedded ARM64 JDK 17 + Gradle (`--no-daemon`, `workers.max=1`, `parallel=false`) + offline Maven cache + **curated allowlist in prompt prefix**. Fallback: Project ZIP. |
| **GitHub Push (Optional)** | Source backup / desktop handoff (All project types) | **All tiers (4 GB+)** | **GitHub OAuth Device Flow** + Git Data API (`blobs` → `tree` → `commit` → `refs`) via `dio`. 0 native `git` binaries. |
| **Vercel Deploy (Optional)** | Instant live web URL (`*.vercel.app`) for web/Next/React apps | **All tiers (4 GB+)** | **Vercel REST API** (`POST /v2/files` SHA-1 upload + `POST /v13/deployments` + status poll) via `dio`. 0 Node.js/CLI binaries. |

---

## 3. Simple, Engaging App Design & Navigation Flow

### 3.1 UI Philosophy: Calm, Chat-First Mobile UI (Progressive Disclosure)
To keep Nimo AI effortless for beginners while powerful for developers—and snappy on **4 GB RAM**—the main workspace hides IDE clutter (permanent side file trees, multi-row device toolbars, raw logs, and technical jargon) behind clean menus and bottom sheets.

- **30-Second "Aha!" First Launch:** Do not block new users behind a model-download or benchmark wall. Open directly into the clean Chat screen with **3 pre-bundled playable Starter Apps** (*Portfolio*, *Expense Tracker*, *Pomodoro Timer*) that work immediately in **Preview** and can even **Export an APK in < 5s** while the default GGUF model downloads in the background (`WorkManager` progress ring in header). Hardware calibration runs silently.
- **Seamless Chatbot Migration (Phase 1):** Preserve existing **Download** and **Appearance** header controls, **Language** (`EN`/`HI`), **Log in / Guest**, and **Get help**; migrate existing saved chats into Drift (`type = 'chat_only'`, upgradeable to coding projects) and index any valid local `.gguf` files.
- **Theming & Iconography:**
  - **Modes:** **System / Light / Dark / AMOLED Pure Black (`#000000`)**.
  - **Multi-Color Accent Themes:** *Ocean Blue*, *Emerald Mint*, *Royal Indigo*, *Sunset Coral*, *Amber Gold*, plus Android 12+ *Material You Dynamic Color* (`dynamic_color`), auto-syncing `ColorScheme.fromSeed`, `NimoToast`, pop-ups, and Light/Dark `re_editor` syntax themes (with bundled `JetBrains Mono` + pinch-to-zoom code size).
  - **Icons:** **`font_awesome_flutter`** (`FaIcon`) across tabs, header, drawer, file badges, Milestone Cards, and `NimoToast`.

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
|  - 3 Playable       |    + [...] menu     |  - Friendly error     |
|    Starter Apps     |    (New/Rename/Del/ |    banner only on fail|
|  - Live Milestone   |     Diff View)      |    ("Fix Automatically|
|    Card (in-flight) |  - Virtualized      |     " + Details toggle|
|  - [Open Preview]   |    syntax-highlight |  - Clean 3-btn bar:   |
|  - 2–3 Follow-up    |    editor (JetBrains|    [Refresh]          |
|    suggestion chips |    Mono + Zoom)     |    [Tap to Edit]      |
|  - Clean input bar: |                     |    [Export App] [...] |
|    [Mic] [Send/Stop]|                     |                       |
+---------------------+---------------------+-----------------------+

Navigation Drawer (Sidebar — Power Settings Tucked Away):
- [+ New Project]
- Recent Projects (Rename / Duplicate / Delete)
- Menu: Model Manager | What's New (FCM Inbox) | Integrations (GitHub / Vercel)
        Build & Deploy History | Native Toolchain | Storage Cleaner | Appearance
        Language | Log in | Get Help
- Footer: Guest / Local Profile
```

### 3.3 Engagement Mechanics During Local AI Wait Times
On-device models take **10–40 seconds** to generate an app. Keep the user engaged without dumping raw code walls into Chat:
1. **Live "What Nimo is Doing" Milestone Card (in Chat):** Streams plain-English progress from `<nimo_file>` events:
   - `● Understanding your idea…` *(fills prefill wait)*
   - `✓ Planned 3 files`
   - `● Writing index.html (48 lines)…` *(live line counter)*
   - `✓ App ready!` → prominent **`[ ▶ Open Preview ]`** CTA button + subtle `HapticFeedback.lightImpact()`.
2. **1-Tap Follow-Up Suggestion Chips:** Right after completion, show 2–3 contextual chips (*"Add dark mode"*, *"Make buttons bigger"*, *"Save data offline"*).
3. **Live Tab Dots:** Subtle dots pulse once on `Code` and `Preview` as files finish writing.
4. **Friendly Error Recovery:** Show `"Preview hit a snag"` + **`[Fix Automatically]`** (raw logs hidden under `"View details"`).

### 3.4 Beautiful Toasts, Pop-Ups & Live Firebase Notifications

#### A. Firebase Live Notifications (FCM-Only, Offline-Safe & Privacy-Preserving)
- **Dual Notification Architecture:**
  - **Remote Live Notifications (`firebase_messaging`):** Delivers live updates when online (new verified GGUF models, starter drops, toolchain/security alerts) segmented by device tier topics (`tier_4gb`, `tier_8gb`), with `go_router` deep-linking when tapped and saved locally (last 10) into **What's New (FCM Inbox)** in Drift. Includes a **Mute Remote Updates** opt-out toggle in Settings.
  - **Offline Task Notifications (`NotificationCompat` / `flutter_local_notifications`):** Local generation/build progress and completion remain **100% local**, including **`[Open Preview]`** and **`[Install / Share]`** action buttons directly on completion notifications.
- **4 GB & Privacy Guardrails:** Bundle **FCM only** (`firebase_core` + `firebase_messaging`)—disable Firebase Analytics/Crashlytics collection so prompts, chats, and code never leave the phone. Initialize Firebase lazily after the first frame (`addPostFrameCallback`).

#### B. Unified `NimoToast` & Pop-Up Design System (60fps on 4 GB RAM)
- **Floating `NimoToast` Overlay:** Non-blocking animated Material 3 pill (top banner for incoming foreground FCM pushes with 1-tap action chip; bottom pill above input bar for quick states like `"Model ready — offline"`, `"Copied index.html"`, `"Pushed to GitHub"`, `"Live on Vercel!"`, or `"Phone warming up — pausing gently"`), with swipe-to-dismiss and light haptics.
- **Styled Pop-Ups (Dialogs & Sheets — Zero Harsh OS Alerts):**
  - **Build / Deploy Celebration Pop-Up:** Shown when APK/AAB builds or Vercel deploys succeed (`"Your App is Ready!"` with APK size or clickable live `https://...vercel.app` URL + `[Copy Link]` / `[Install / Share]`).
  - **Appearance & Theme Pop-Up:** Live toggle for Light / Dark / AMOLED Pure Black + Multi-Color swatches + Dynamic Color.
  - **Pre-Permission Pop-Up:** Warm explanation modal before Android 13+ `POST_NOTIFICATIONS`.
  - **Publish Consent & Confirmation Pop-Ups:** Rounded Material 3 modals for destructive file/project deletes and explicit file-list consent before pushing to GitHub or deploying to Vercel.
  - **Live Update Hero Pop-Up:** Opens cleanly when tapping an FCM push notification.
- **4 GB GPU Performance Rule:** Avoid continuous `BackdropFilter` Gaussian blurs over live WebViews; use crisp Material 3 `surfaceContainerHigh` tints and soft elevation shadows for smooth 60fps animations.

### 3.5 Secondary Screens & Bottom Sheets (Progressive Disclosure)
1. **File Picker Bottom Sheet (from Code tab):** Tapping `[index.html v]` opens a clean file list with New/Rename/Delete and `+/- Diff` toggle.
2. **Preview Overflow Menu (`...`):** Holds Rotate, Phone/Tablet/Desktop width presets, Page switcher, **Reset App Data** (clears project `localStorage`/`IndexedDB`), Open in Browser, and Console details.
3. **Export & Publish Sheet (from `[Export App]`):**
   - **On-Device / Offline:** **Install / Share App (APK)**, **Play Store Bundle (AAB)**, **Source Code (ZIP)**, with **1-tap Custom Launcher Icon + App Name** and **"Match My Theme"** toggle, plus *Advanced Signing*.
   - **Online Publish (Optional):** **Push to GitHub** (select new/existing repo, branch, commit message) and **Deploy Live to Vercel** (instant live `*.vercel.app` link).
4. **Integrations Screen (Drawer):** Manage **GitHub** (OAuth Device Flow / PAT) & **Vercel** (Token / OAuth) connections with 1-tap **Disconnect**.
5. **Model Manager, Toolchain Manager, Build & Deploy History, Storage Cleaner, & OEM Background Guide:** Clean dedicated drawers/sheets hidden from the main workspace until needed.

---

## 4. Defense-in-Depth Security Architecture

1. **Per-Project Virtual Origin Isolation (`shouldInterceptRequest`):**
   - Serve project assets inside `flutter_inappwebview` from virtual per-project origins (`https://<project_id>.nimo.local/`).
   - Isolates `localStorage`, `IndexedDB`, and cookies per project (easily wiped via **Reset App Data**); removes `127.0.0.1` TCP port exposure, cleartext `network_security_config.xml` exceptions, and URL query-param token leaks.
   - **Open in browser:** Spins up a temporary `shelf` server on `127.0.0.1:<port>` that auto-stops when backgrounded.
2. **WebView Sandboxing, CSP & URI Blocking:**
   - Disable `allowFileAccess`, `allowFileAccessFromFileURLs`, and `allowUniversalAccessFromFileURLs`.
   - Expose **zero** native JS bridges except a read-only console-log forwarder and opt-in **Tap-to-Edit** DOM selector listener.
   - Block `intent://`, `file://`, `content://`, `tel:`, `mailto:`, and `sms:` schemes in `shouldOverrideUrlLoading`; deny `onPermissionRequest` by default.
   - Enforce exfiltration-blocking CSP (`default-src 'self' https://<project_id>.nimo.local; connect-src 'none'; object-src 'none'; img-src 'self' data: blob:;`). Exported pre-transpiled Path A apps need zero `'unsafe-eval'`.
3. **Universal Path Traversal & Zip Slip Guard:**
   - Canonicalize paths and verify `canonicalPath.startsWith(projectRootCanonical)` across LLM writes, Code CRUD, ZIP import/export, virtual WebView routing, and GitHub/Vercel file collection.
4. **GitHub & Vercel Upload Security (Zero Accidental Leaks):**
   - **Pre-Upload Secret Scanner:** Before any GitHub push or Vercel deploy, scan project files for accidental tokens/secrets (`ghp_`, `github_pat_`, `AIza`, `sk-`, private keys) and block/warn before sending.
   - **Explicit Consent Sheet:** Lists exact files, target repo/visibility (Public/Private), or Vercel project name prior to upload.
   - **Token Security:** Store GitHub/Vercel OAuth & API tokens strictly in **Android Keystore** (`flutter_secure_storage`), excluded from Android backup, with optional `local_auth` biometric gate and minimal scopes (`repo` / deployment only).
5. **Model, Keystore & Auto-Backup Security:**
   - Pin trusted **SHA-256** checksums in built-in model catalog + verify HF LFS `oid` metadata; badge custom local `.gguf` files as unverified.
   - Store release keystore passwords in **Android Keystore**; support **AES-256-GCM + PBKDF2/Argon2id** encrypted `.nimo-keystore` backup.
   - **`data_extraction_rules.xml`:** Exclude `/models/`, `/toolchain/`, `/keystores/`, and tokens from Android Auto Backup.

---

## 5. Fallback-Proof Technical Workflows

### 5.1 Sentinel XML Streaming, Milestone Card & Inline Diff Separation
A deterministic state machine in Dart consumes sequenced `.jsonl` tokens (`{seq, token}`):
- Normal text → appended to the active **Chat** message stream.
- Sentinel tags (`<nimo_file path="index.html">...</nimo_file>` or `<nimo_edit path="...">...</nimo_edit>`):
  - **Immune to triple backticks** inside generated code.
  - Chat updates the single **Live Milestone Card** (`● Writing index.html (48 lines)…` → `✓ App ready! [ ▶ Open Preview ]`) + 2–3 follow-up chips.
  - Code tokens stream into the **Code** tab's active file buffer (`re_editor` + `re_highlight`); existing files show inline **`+added` / `-removed` diff highlights** with **per-file Undo**.
- UI updates batch every **50 ms** (4 GB) or **30 ms** (6 GB+).

### 5.2 Symbol-Indexed Context, Smart Prompt Rules, GBNF & Loop Guard
- **Symbol/Outline Indexer (~150 tokens):** Extracts project outlines (HTML IDs, JS functions, CSS classes, Kotlin signatures) so `n_ctx = 2048` on 4 GB phones only loads active/error-referenced files in full.
- **Offline UI Enrichment Rules:** Appends lightweight mobile layout rules (responsive viewport, touch targets, optional `--nimo-accent` theme carry-over, inline SVGs / bundled `/vendor/lucide-icons.js` instead of broken CDN image/icon URLs) inside the dynamic prompt tail.
- **4 GB Tier (`n_ctx = 2048`, 0.5B–1.5B):** Hybrid GBNF grammar + whole-file output + **n-gram loop detector** (aborts if 16-token sequences repeat 3+ times).
- **6 GB+ Tier (`n_ctx = 4096+`, 3B–7B):** `<nimo_edit>` search/replace blocks with 1 auto-retry on mismatch before whole-file fallback.
- **Immutable Prompt Prefix (`n_past`):** `[System Prompt + Offline Maven Allowlist]` stays immutable at token 0 for instant KV-cache prefix reuse.

### 5.3 Pre-Flight Static Validator & Auto-Fix Cap
- **Pre-Flight Check (< 200 ms):** Validates HTML closing tags, local `<script>`/`<link>` paths, JS syntax, `AndroidManifest.xml`, and Kotlin/Java imports against the **offline Maven allowlist** before Preview or Gradle starts.
- **Auto-Fix Loop Guard:** **"Fix Automatically"** retries at most **2 times with error-hash deduplication**, preventing infinite loops on small models.

### 5.4 Background Execution, Safe Stop & Crash Recovery
1. User taps **Send** → Flutter starts `InferenceService` and attaches via `EventChannel`.
2. Service runs inference on native C++ thread, writing `{seq, token}` to `/files/sessions/<id>.jsonl` and updating persistent notification.
3. On Activity kill / reopen, Flutter queries `InferenceService`, replays `seq > lastAckedSeq`, and resumes smoothly.
4. **Safe Stop:** Sets atomic C++ `cancel_flag = true` → halts on next token → marks output `[Stopped]` (or rolls back) → stops `ForegroundService`.

### 5.5 Offline Web Preview, Pre-Transpiled Export & GitHub/Vercel Publish
1. **Preview:** App assets bundle `/vendor/*` (`react`, `react-dom`, `esbuild-wasm`/`@babel/standalone` with import maps, `vue`, `svelte`, `tailwindcss`, `bootstrap`, and **`lucide-icons.js` (~40 KB)**). `flutter_inappwebview` loads `https://<project_id>.nimo.local/index.html`.
2. **Path A Export:** Compiles JSX/Vue/Svelte + CSS once into compact `bundle.js`/`bundle.css` (~100–300 KB), patches binary `AXML`/`resources.arsc` (APK) or protobuf `AndroidManifest.xml`/`resources.pb` (AAB) **in-process** with custom app name/icon, and signs via `apksig` in **< 3–5s**.
3. **GitHub Push Workflow:** Canonicalize files → run Secret Scanner → user confirms repo/branch/message → `dio` uploads blobs (`POST /git/blobs`), builds tree (`POST /git/trees`), creates commit, updates branch ref → `NimoToast` confirms with clickable repo link.
4. **Vercel Deploy Workflow:** Canonicalize files → run Secret Scanner → user confirms project name → `dio` computes SHA-1 per file, uploads missing blobs (`POST /v2/files`), triggers deployment (`POST /v13/deployments`), polls status → **Celebration Pop-Up** displays live `https://...vercel.app` URL.

---

## 6. Local Storage, Directory Layout & Hygiene

### 6.1 Drift (SQLite) Schema
- `projects`: `id`, `name`, `type` (`web` | `android_native`), `framework`, `package_id`, `github_repo`, `vercel_project_id`, `root_path`, `created_at`, `updated_at`
- `messages`: `id`, `project_id`, `role`, `content`, `last_acked_seq`, `status`, `created_at`
- `checkpoints`: `id`, `project_id`, `message_id`, `file_path`, `base_checkpoint_id`, `diff_path`, `created_at` *(capped at 20 turns per project)*
- `models`: `id`, `hf_repo`, `filename`, `local_path`, `size_bytes`, `sha256`, `license`, `is_verified`, `is_active`
- `builds`: `id`, `project_id`, `format` (`apk` | `aab` | `zip` | `github` | `vercel`), `path_used`, `status`, `output_path_or_url`, `log_path`, `created_at`
- `notifications_inbox`: `id`, `title`, `body`, `deep_link`, `received_at`, `is_read` *(last 10 FCM pushes)*

### 6.2 Filesystem Layout & Auto-Cleanup Sweeper
```text
/data/user/0/com.nimo.ai/files/
+-- models/          # Downloaded .gguf models + max 1 active KV-cache snapshot (<=350 MB)
+-- sessions/        # Append-only .jsonl journals (auto-swept after Drift commit)
+-- toolchain/       # Non-executable toolchain assets (offline Maven cache, templates)
+-- keystores/       # Debug and release keystores (passwords in Android Keystore)
+-- projects/        # Per-project source trees + per-file diff checkpoints
+-- exports/         # Built .apk, .aab, and .zip artifacts (temp staging auto-swept)
```
- **Storage Cleaner:** Settings shows reclaimable MBs and lets users clear temp build caches, old logs, and stale KV snapshots in 1 tap.
- **Auto-Backup Rules (`data_extraction_rules.xml`):** Exclude `models/`, `toolchain/`, `keystores/`, and `sessions/` from Android Auto Backup.

---

## 7. Device Tiers, 4 GB Performance & Target Metrics

### 7.1 Device Tiers & Commercial Model Policy
| Tier | RAM | Free Storage | Approved Commercial Model Profile | Local Build & Publish Support |
|---|---|---|---|---|
| **Minimum (Low-RAM)** | **4 GB** | 6 GB | **Qwen2.5-Coder 0.5B / 1.5B** (`Q4_K_M` / `IQ4_XS`, **Apache 2.0**), `n_ctx = 2048` | Path A (In-Process Web APK/AAB); Path B1 (if `S4-lite` passes) + ZIP + GitHub/Vercel |
| **Recommended** | **6–8 GB** | 15 GB | Commercial-licensed **3B** coding model (`Q4_K_M`), `n_ctx = 4096` *(Exclude Qwen2.5-Coder 3B — `qwen-research`)* | Path A + Path B1; Path B2 (Gradle) on 8 GB+ (6 GB warning) + GitHub/Vercel |
| **High-End** | **12 GB+** | 20 GB+ | **Qwen2.5-Coder 7B** (`Q4_K_M`, ~4.5 GB, **Apache 2.0**), `n_ctx = 4096+` | Full Path A + Path B2 (Native Gradle) + GitHub/Vercel |

### 7.2 Memory & `lmkd` Guardrails (4 GB RAM Safe)
- **Single-Heavy-Task Budget:** WebView is paused/disposed when off Preview. Live reload during streaming is enabled on **6 GB+ only**; on 4 GB, preview reloads after generation completes, and idle LLM unloads after 60s in Preview.
- **`llama.cpp` 4 GB Tuning:** `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0`, `n_ctx = 2048`, `n_batch = 128`, `n_threads` auto-tuned by silent 5s benchmark (`<= 4`).
- **Native Gradle (8 GB+ / 6 GB Warning):** `-Xmx1536m --no-daemon` (or `-Xmx768m` on 6 GB), `org.gradle.parallel=false`, `org.gradle.workers.max=1`. Never run Gradle alongside loaded LLM.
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
- **Permissions:** Default to **`FileProvider` Share / Export** on Play builds (avoid `REQUEST_INSTALL_PACKAGES`); declare `ForegroundService` type (`dataSync` / `specialUse`) and handle Android 13+ `POST_NOTIFICATIONS` via warm pre-permission pop-up.
- **Model Licensing:** Display exact license per model; exclude non-commercial `qwen-research` models from default catalog.

---

## 9. Phase 0: Mandatory Prototype Spikes (Decision Gates)

| Spike | Validation Goal | Pass Criteria | Fallback if Failed |
|---|---|---|---|
| **S1: Service Inference** | Single-process `ForegroundService` + JNI + crash-loop safe-mode survives swipe-away & OEM battery managers | 10-min generation completes on 3+ OEMs (Xiaomi/Oppo/Samsung) | OEM reliability guide + chunked `.jsonl` resume |
| **S2: In-Process Web APK & Pre-Transpile** | Pre-transpile React/Tailwind + `/vendor/lucide-icons.js` + patch AXML/`resources.arsc` + custom icon + `apksig` | Valid installable APK in < 5s with 0 `execve` subprocesses | Fallback to `aapt2` (`nativeLibraryDir`) or Project ZIP |
| **S3: In-Process Web AAB** | Patch protobuf `AndroidManifest.xml`/`resources.pb` + JAR-sign AAB in Kotlin | Passes `bundletool validate` and installs cleanly | Ship APK locally + Project ZIP for Play AAB packaging |
| **S4-lite: Light Native** | Direct `kotlinc`/`javac` + `d8` + `aapt2` (no Gradle) on 4–6 GB phone | Builds minimal Kotlin/XML APK within 500 MB RAM | Scope 4 GB local builds strictly to Path A (Web) + ZIP |
| **S4-full: Native Gradle** | Minimal Compose/Kotlin Gradle build on 8 GB phone (`--no-daemon`) | Succeeds cleanly with offline Maven cache | Keep Path B1 + ZIP export for Android Studio |
| **S5: Sentinel GBNF, Prefix Cache & Loop Guard** | Sentinel XML GBNF + symbol outline + `n_past` reuse + loop detector on 1.5B & 3B/7B | >=75% valid edits across 30 prompts & < 2s warm TTFT | Template-guided whole-file generation |

---

## 10. MVP Roadmap

| Phase | Scope | Exit Criteria |
|---|---|---|
| **0: Spikes** | Execute S1–S5; lock commercial 3B model & offline Maven allowlist | Decision gates passed; fallbacks confirmed |
| **1: Migration, Starter Apps & Shell** | Audit/migrate chatbot; 3 playable Starter Apps; silent 5s benchmark; Chat (+Voice)/Code/Preview tabs; Light/Dark/AMOLED + multi-color themes; FontAwesome icons; EN/HI | Complete themed UI & instant 30s onboarding |
| **2: Inference, Downloads & Alerts** | `WorkManager` downloader (SHA-256), Model Manager, single-process `InferenceService` + JNI guard + `.jsonl` cursor, Stop, Firebase FCM + Updates Inbox + `NimoToast` + Pop-ups | Swipe-away survival, < 2s warm TTFT, live pushes & toasts |
| **3: Vibe-Coding Core** | Sentinel XML parser, symbol indexer, `re_editor` + `re_highlight` + `JetBrains Mono` zoom, path guard, inline diffs + per-file undo, loop detector | Multi-turn edits with highlighted code & per-file undo |
| **4: Secure Preview & Pre-Flight** | Virtual `shouldInterceptRequest` origin, Reset App Data, `/vendor/lucide-icons.js`, CSP + URI blocking, pre-flight validator, Tap-to-Edit, JS console + capped Fix AI, Open in Browser | Isolated offline preview + smart fix loop |
| **5: Local Build, Export & Publish** | Path A (pre-transpiled APK/AAB + custom icon + theme carry-over), AES-256-GCM keystore backup + biometric gate, ZIP export, **GitHub Push** + **Vercel Deploy** (with Secret Scanner), Build/Deploy History | Valid < 5s APK/AAB + 1-tap GitHub & Vercel publish |
| **6: Native & Hardening** | Path B1/B2, Storage Cleaner + `data_extraction_rules.xml`, automated unit/security tests, OEM & 4 GB/8 GB/12 GB stress QA, Play audit | All automated & device QA pass |

---

## 11. Automated Testing & QA Device Matrix

### 11.1 Automated Test Suite (CI / Local)
- **Unit tests:** `.jsonl` cursor replay & deduplication; Sentinel XML parser (incl. nested triple-backticks); symbol outline extractor; pre-flight static validator; n-gram loop detector; auto-fix error-hash cap; **pre-upload Secret Scanner**.
- **Security tests:** Path traversal & Zip Slip rejection (`..`, URL-encoded paths, symlinks); WebView URI scheme blocking (`intent://`, `file://`); CSP header enforcement; SHA-256 checksum rejection; `data_extraction_rules.xml` exclusion check.
- **Integration tests:** In-process Path A APK/AAB patching & pre-transpilation (`apksigner verify`, `bundletool validate`); JNI safe-mode fallback after simulated crash; AES-256-GCM keystore export/import round-trip; mocked GitHub Git Data API & Vercel Deployments API flows.

### 11.2 Manual QA Device Matrix
- **Devices:** One **4 GB** low-end phone, one **6–8 GB** mid-range phone, one **12 GB** flagship (Samsung, Xiaomi/Redmi, Oppo/Vivo/Realme; Android 15 + 16 KB page-size target).
- **Scenarios:** 30s Starter App preview/APK export during background model download; silent 5s benchmark; swipe-away & reopen mid-generation; 10-min screen-lock run; Stop from Chat & Notification; Voice prompt; Tap-to-Edit DOM selection; Light/Dark/AMOLED & multi-color theme switching + syntax contrast + code zoom; foreground/background FCM notification → `NimoToast`/Updates Inbox/deep-link pop-up; GitHub Device Flow push + Vercel live deploy celebration pop-up; Secret Scanner block test; `WorkManager` resume; `onTrimMemory`; thermal pause; per-file Undo; Storage Cleaner; full airplane-mode offline run; EN/HI & accessibility checks.

---

## 12. Remaining Open Questions for Client Sign-Off
1. **Release channel:** Google Play only, direct APK sideloading, or both? *(Determines Path B delivery via Play Feature Delivery vs. split/companion APK and `PackageInstaller` scope.)*
2. **4 GB Native Kotlin/Java scope:** If Spike `S4-lite` proves too slow/heavy on 4 GB phones, is limiting 4 GB local APK/AAB builds to **Web projects (Path A)** + **ZIP / GitHub / Vercel** (while reserving local Native builds for 6–8 GB+) acceptable?
3. **3B Model Selection:** Which commercial-licensed 3B model (e.g., Llama 3.2 3B / SmolLM / Granite / StarCoder) is approved for the 6–8 GB tier?
4. **Target timeline & MVP cut-line:** What are the target launch date and must-have scope for v1.0?
