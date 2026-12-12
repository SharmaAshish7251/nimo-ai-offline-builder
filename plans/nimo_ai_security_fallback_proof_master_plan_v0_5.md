# Nimo AI — Security & Fallback-Proof Master Plan (v0.5)

**Project:** Nimo AI (100% Local On-Device AI Vibe-Coding App)  
**Target Platform:** Android (v1; Flutter codebase kept modular for future iOS)  
**Primary Stack:** Flutter (Dart) + Native Android (Kotlin, Single-Process `InferenceService`) + `llama.cpp` (JNI) + On-Device Build Toolchain  
**Aligned With:** [Nimo_AI_Requirements.md](Nimo_AI_Requirements.md) (v0.5) & [Nimo_AI_App_Design_and_Tech_Stack.md](Nimo_AI_App_Design_and_Tech_Stack.md)

---

## 1. High-Level System Architecture

Nimo AI uses a **three-layer, single-process, service-owned architecture** designed so the UI stays at 60fps during token streaming, AI inference and downloads survive Activity/FlutterEngine destruction, 4 GB RAM devices run reliably, and **100% of inference, preview, and APK/AAB builds stay local on-device** (no remote build server).

```text
+-------------------------------------------------------------------------+
|                        FLUTTER PRESENTATION LAYER                       |
|  Riverpod  |  go_router  |  Chat  |  Code  |  Preview  |  Model Manager |
+------------------------------------+------------------------------------+
                                     |
          MethodChannel / EventChannel + .jsonl cursor replay (same process)
                                     |
+------------------------------------v------------------------------------+
|                       KOTLIN NATIVE ANDROID LAYER                       |
|  InferenceService (ForegroundService — decoupled from Activity)         |
|   - llama.cpp via JNI on dedicated C++ pthread, atomic cancel flag      |
|   - appends sequenced RAW tokens to /files/sessions/<id>.jsonl          |
|   - optional smart KV-cache state save/restore on unload/reload         |
|   - persistent notification with progress + Stop PendingIntent          |
|  WorkManager Downloader (GGUF & Packs) | Thermal & Low-RAM Monitor      |
|  ToolRunner (Local Build Orchestrator) | Keystore & FileProvider Export |
+------------------+--------------------------------------+---------------+
                   | (JNI)                                | (nativeLibDir / in-process)
                   v                                      v
+--------------------------------+     +----------------------------------+
|     LOCAL AI ENGINE (C++)      |     |    100% ON-DEVICE TOOLCHAIN       |
| - llama.cpp (GGUF quantized)   |     | - Path A (Web Wrapper, 4 GB+):   |
| - CPU NEON (+ optional Vulkan) |     |   aapt2 + in-process apksig /    |
| - Hybrid GBNF + loop detector  |     |   proto AAB packaging            |
| - 16 KB page-aligned .so       |     | - Path B1 (Light Native, 4–6 GB):|
+--------------------------------+     |   direct kotlinc/d8/aapt2 (PoC)  |
                                       | - Path B2 (Full Gradle, 8 GB+):  |
+--------------------------------+     |   JDK 17 + Gradle + offline cache|
|  DART APPLICATION & DATA       |     +----------------------------------+
| - Stream parser (Chat vs Code) |
| - Path-guarded file ops & diffs|
| - Drift (SQLite) + workspace   |
| - Virtual WebView Interceptor  |
+--------------------------------+
```

### Core Architectural Invariants
1. **Single-process, service-owned LLM (resolves IPC ambiguity):** `InferenceService` runs in the **same Android process** as the app, executing `llama.cpp` on a dedicated native C++ thread decoupled from `MainActivity` / `FlutterEngine`. If Android destroys the Activity or detaches Flutter, the process stays alive under `ForegroundService`. When Flutter re-attaches, `MethodChannel` and `EventChannel` reconnect directly with zero cross-process AIDL/socket complexity.
2. **Sequenced single-writer journal:** Kotlin appends `{seq, token}` JSON lines to `/files/sessions/<session_id>.jsonl`. Dart tracks `lastAckedSeq` in Drift, replaying only unseen sequence numbers on reconnect, writing validated project files to `/files/projects/<project_id>/`, and committing finished messages to Drift.
3. **Zero UI-thread blocking:** Tokens stream to Flutter in batches (**50 ms** on 4 GB, **30 ms** on 6 GB+) with scoped Riverpod `select` / `ValueNotifier` rebuilds.
4. **Mutual exclusion + smart KV-cache policy:** On constrained devices, the LLM is never held in RAM alongside a build. Before unloading (`llama_free`), the service saves KV-cache state (`llama_state_save_file`) **only when beneficial** (e.g., prompt > 512 tokens and > 1.5 GB free storage; capped at 1 snapshot <= 350 MB). On 4 GB phones with small prompts (`n_ctx = 2048`), re-prefilling (< 1.5s) is faster and avoids 250 MB+ flash wear.
5. **Resilient background downloads:** All GGUF model downloads run in Android **`WorkManager`** (via `background_downloader`) with HTTP range-resume and SHA-256 verification.
6. **100% local execution behind `ToolRunner`:** Every build step executes behind a `ToolRunner` interface supporting Path A (Web Wrapper), Path B1 (Lightweight Native PoC), and Path B2 (Full Gradle), with clean fallback to **Project ZIP export** (for desktop Android Studio / Node builds) if a project exceeds device limits.

---

## 2. Confirmed Tech Stack

### 2.1 Flutter Layer (UI & App Logic)
| Responsibility | Package / Technology | Notes |
|---|---|---|
| UI Framework | **Flutter (Material 3)** | Light/Dark theming, English & Hindi localization |
| State Management | **`flutter_riverpod` + `riverpod_annotation`** | Scoped stream state (`select` / `ValueNotifier`) |
| Navigation | **`go_router`** | Workspace tabs, Model Manager, Toolchain Setup, Build History, Settings |
| Local Database | **`drift` + `sqlite3_flutter_libs`** | Projects, messages, `lastAckedSeq`, diff checkpoints, models, builds |
| Preview Server | **Virtual `shouldInterceptRequest`** + optional **`shelf`** | Per-project virtual origin inside WebView; `shelf` reserved for temporary "Open in browser" |
| WebView Runtime | **`flutter_inappwebview`** | Sandboxed preview, JS console capture, responsive presets, URI scheme blocking |
| Code Editor | **`re_editor`** (fallback: WebView CodeMirror 6) | Virtualized line rendering, syntax highlighting, live streaming, manual edit mode |
| Background Downloads | **`background_downloader`** (`WorkManager`) + **`crypto`** | Survives swipe-away; resumable; SHA-256 verification; optional HF token |
| Export & Sharing | **`path_provider`, `archive`, `share_plus`** | Project ZIP import/export; APK/AAB sharing via `FileProvider` |
| Secure Storage | **`flutter_secure_storage`** + **`local_auth`** | Android Keystore storage + optional biometric gate before release signing |

### 2.2 Local AI Inference Layer
| Component | Technology | Notes |
|---|---|---|
| Inference Core | **`llama.cpp` via JNI** inside Kotlin `InferenceService` | GGUF `Q4_K_M`, `IQ4_XS`, `Q3_K_M` |
| Engine Abstraction | **`InferenceEngine` (Kotlin interface)** | Allows future MediaPipe / MLC LLM integration |
| Acceleration | CPU ARM64 NEON default; optional Vulkan | Auto-falls back to CPU NEON on Vulkan init/OOM errors |
| Memory Tuning | `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0` | Cuts RAM ~40–50%; lets Android page weights safely |
| Reliability Guards | **Hybrid GBNF grammar** + **n-gram loop detector** + `max_tokens` cap | Prevents malformed code blocks and infinite token loops on 0.5B–1.5B models |
| Cancellation | Native C++ `std::atomic<bool>` checked per token | Instant Stop from Chat or Notification |
| Native Alignment | NDK **16 KB page-size alignment** | Mandatory for Android 15+ and Google Play |

### 2.3 Native Android Layer (Kotlin)
| Component | Technology | Notes |
|---|---|---|
| Background Execution | `ForegroundService` (`dataSync` / `specialUse`) + `PARTIAL_WAKE_LOCK` (with safety timeout) | Keeps generation/builds alive when user switches apps or swipes away |
| Notification | `NotificationCompat`, progress bar, **Stop** `PendingIntent` | Also posts "Task complete" / error notifications |
| Thermal & Memory Guard | `PowerManager.addThermalStatusListener`, `ActivityManager.MemoryInfo`, `ComponentCallbacks2.onTrimMemory` | Warns, auto-pauses, or unloads idle models |
| Build Runner | `ToolRunner` abstraction | Streams `stdout`/`stderr` live to Flutter via `EventChannel` |

### 2.4 100% On-Device Build Toolchain (`ToolRunner`)
Android 10+ blocks `execve` from writable app storage (`/files/`). All executable binaries (`aapt2`, `kotlinc`, ARM64 JDK) **must** be installed into executable `nativeLibraryDir` as `lib*.so` (`android:extractNativeLibs="true"`):
- **Google Play builds:** Delivered via **Play Feature Delivery** (`lib*.so`) + **Play Asset Delivery** (offline Maven cache & templates). Never downloads executables from third-party servers.
- **Direct / Sideload APK builds (optional flavor):** Bundles Path A binaries in `arm64-v8a` APK splits and delivers Native Toolchain via a signed companion plugin APK / split package.

| Build Path | Target Projects | Device Tier | Execution Method & Fallback |
|---|---|---|---|
| **Path A: Web Wrapper** | HTML/CSS/JS, React, Vue, Svelte, Tailwind/Bootstrap | **All tiers (4 GB+)** | Pre-built 16 KB-aligned WebView template + dynamic manifest/packageId/icon patching + offline `/vendor/*` asset bundling + `aapt2` (`nativeLibraryDir`) + `apksig` (APK) / `aapt2 --proto-format` + `bundletool` (AAB). Fallback: Project ZIP export. |
| **Path B1: Light Native (PoC)** | Simple single-module Kotlin/Java/XML apps | **4–6 GB** (if S4-lite passes) | Direct `kotlinc`/`javac` + `d8` + `aapt2` without Gradle daemon (~300–500 MB peak RAM). Fallback: Project ZIP export for desktop Android Studio. |
| **Path B2: Full Gradle** | Multi-file Kotlin / Java / Jetpack Compose | **8 GB+ RAM** (6 GB warning mode) | Embedded ARM64 JDK 17 + Gradle (`--no-daemon`, `workers.max=1`, `parallel=false`) + offline Maven cache + **curated dependency allowlist in AI prompt**. Fallback: Project ZIP export. |

---

## 3. App Design, Migration & Navigation Flow

### 3.1 Existing Chatbot Migration (Phase 1)
Before adding vibe-coding UI, audit the existing Nimo AI chatbot codebase:
- Preserve existing **Download** and **Appearance** controls, **Language** (`EN`/`HI`), **Log in / Guest** state, and **Get help** screen.
- Migrate existing saved chats into Drift `projects` + `messages` tables (`type = 'chat_only'`, upgradeable to a coding project) and index any existing valid `.gguf` files into the `models` table.

### 3.2 Screen Map
```text
+-------------------------------------------------------------------+
| App Shell (Scaffold + Drawer)                                     |
|                                                                   |
|  Header: [=]  Nimo AI | Model: <name> / Not loaded  [Down] [Theme]|
|  Tabs:   [   Chat   ]   [   Code   ]   [   Preview   ]            |
+-------------------------------------------------------------------+
|  Chat               | Code                | Preview               |
|  - Starter templates| - File tree drawer  | - Device toolbar      |
|  - Message list     |   (+New/Rename/Del) |   (Refresh, Rotate,   |
|  - Streaming bubble | - Breadcrumb path   |    Phone/Tablet/Desk, |
|  - Inline File Cards| - Virtualized editor|    Open in Browser)   |
|  - Input bar +      |   (locked on stream)| - Page selector       |
|    [Send] / [Stop]  | - Copy / Save /     | - Sandboxed WebView   |
|                     |   Undo checkpoint   | - Console + "Fix AI"  |
|                     |                     | - [Export APK/AAB/ZIP]|
+---------------------+---------------------+-----------------------+

Navigation Drawer (Sidebar):
- [+ New Project / Chat] (from Blank or Starter Templates)
- Recent Projects List (Rename / Duplicate / Delete / Export History)
- Menu: Model Manager | Toolchain Setup | Build History | Log in | Appearance | Language | Get Help
- Footer: Guest / Local Profile
```

### 3.3 Key Secondary Screens & Sheets
1. **Model Manager:** Lists GGUF coding models with RAM badges, exact license tags, `WorkManager` download progress (Pause/Resume/Cancel), Hugging Face token input, and custom local `.gguf` import (marked "User-imported — unverified").
2. **Toolchain Manager:** Download/install check for Path B2 Native Build Pack with free-storage check. Marked "8 GB+ Recommended" on 4–6 GB devices.
3. **Build & Export Bottom Sheet:** Choose **APK**, **AAB**, or **ZIP**, select Debug vs. Local Release Keystore (with biometric/PIN option and encrypted keystore backup), watch live logs, and export via `FileProvider` Share (or `PackageInstaller` "Install & Run" on non-Play builds).
4. **Build History Screen:** View past exports, sizes, logs, and re-share generated `.apk`/`.aab`/`.zip` files.
5. **Background Reliability Guide:** First-run OEM guide (Xiaomi, Oppo, Vivo, Realme, Samsung) for battery optimization and Autostart settings.

---

## 4. Defense-in-Depth Security Architecture

1. **Per-Project Virtual Origin Isolation (replaces shared `127.0.0.1` + query token):**
   - Inside `flutter_inappwebview`, serve project assets via `shouldInterceptRequest` from a per-project virtual origin: `https://<project_id>.nimo.local/`.
   - **Benefits:** Isolates `localStorage`, `IndexedDB`, and cookies per project; removes `127.0.0.1` TCP port exposure; eliminates `network_security_config.xml` cleartext HTTP exceptions; removes bearer-token leaks in URL query strings.
   - When the user explicitly taps **Open in browser**, start a temporary `shelf` server on `127.0.0.1:<port>` with an ephemeral path prefix that auto-stops when backgrounded.
2. **WebView Sandboxing, CSP & URI Blocking:**
   - Disable `allowFileAccess`, `allowFileAccessFromFileURLs`, and `allowUniversalAccessFromFileURLs`.
   - Expose **zero** native JS bridges except a read-only console-log forwarder.
   - Block `intent://`, `file://`, `content://`, `tel:`, `mailto:`, and `sms:` schemes in `shouldOverrideUrlLoading`.
   - Deny `onPermissionRequest` (camera, mic, geolocation) by default unless explicitly approved by the user.
   - Apply a strict exfiltration-blocking CSP (`default-src 'self' https://<project_id>.nimo.local; connect-src 'none'; object-src 'none'; img-src 'self' data: blob:;`). Permit `'unsafe-inline'` / `'unsafe-eval'` *only* inside that isolated offline origin when Babel/Tailwind JIT compilers are active.
3. **Universal Path Traversal & Zip Slip Guard:**
   - Canonicalize target paths and verify `canonicalPath.startsWith(projectRootCanonical)` across **all** file paths: LLM file generation, manual Code editor create/rename/delete, ZIP import/export extraction, and WebView virtual request routing. Reject `..`, URL-encoded `..`, symlinks, and absolute paths.
   - Require explicit user confirmation before overwriting/deleting existing files and create a checkpoint first.
4. **Model & Supply-Chain Integrity:**
   - Pin trusted **SHA-256** checksums in the built-in model catalog (cross-checked against Hugging Face LFS `oid` metadata) and verify after `WorkManager` download completes.
   - Validate GGUF headers safely before loading in `llama.cpp`; clearly label user-imported GGUFs as unverified.
5. **Keystore & Signing Security:**
   - Store release keystore passwords/aliases strictly in **Android Keystore** (`flutter_secure_storage`), guarded optionally by **`local_auth` (Biometric / Device PIN)** prior to signing.
   - Provide **AES-256-GCM + PBKDF2/Argon2id** encrypted `.nimo-keystore` backup export and clear Play App Signing guidance.
6. **100% On-Device Privacy:**
   - Zero cloud build servers, zero code uploads, zero telemetry. Network access is used *only* when the user explicitly downloads a Hugging Face model or Play toolchain pack.

---

## 5. Fallback-Proof Technical Workflows

### 5.1 Live Token Streaming & Chat/Code Separation
A deterministic state machine in Dart consumes sequenced `.jsonl` tokens (`{seq, token}`):
- Normal text → appended to the active **Chat** message stream.
- Fenced code blocks with file headers (`// file: ...`):
  - Chat shows a compact inline **File Card** (`Writing MainActivity.kt…`, tap to open Code).
  - Code tokens stream into the **Code** tab's active file buffer (manual editing is locked for that file while actively streaming).
- UI updates batch every **50 ms** (4 GB) or **30 ms** (6 GB+).

### 5.2 Tiered Agent, GBNF & Loop Prevention
- **4 GB Tier (`n_ctx = 2048`, 0.5B–1.5B):**
  - Uses **hybrid GBNF grammar** (allows free brief explanation followed by structured `// file: <path>` fenced blocks) + whole-file output.
  - **N-gram loop detector** aborts generation if identical 16-token sequences repeat 3+ times, preventing frozen/runaway loops.
- **6 GB+ Tier (`n_ctx = 4096+`, 3B–7B):**
  - Uses **search/replace edit blocks** for existing files and whole-file output for new files. If search text does not match uniquely, auto-retries once with the live file snippet, then falls back to whole-file rewrite.
- **Native Android Prompt Guard:** Injects the exact **offline Maven dependency allowlist** (e.g., `androidx.core`, `material3`, `compose-ui`) into the system prompt so the AI does not import uncached external libraries.

### 5.3 Background Execution, Safe Stop & Crash Recovery
1. User taps **Send** → Flutter starts `InferenceService` and attaches to `EventChannel`.
2. Service runs inference on native C++ thread, writing `{seq, token}` to `/files/sessions/<id>.jsonl` and updating the persistent notification.
3. On Activity kill / app reopen, Flutter queries `InferenceService` status, replays any `seq > lastAckedSeq` from `.jsonl`, and seamlessly resumes live streaming.
4. **Safe Stop (Chat or Notification):** Sets atomic C++ `cancel_flag = true` → halts on next token → marks partial message `[Stopped]` (or rolls back to pre-turn checkpoint if configured) → stops `ForegroundService`.

### 5.4 Offline Web Preview & On-Device Build Loop
1. **Offline Vendor Bundle:** App assets bundle `react`, `react-dom`, `esbuild-wasm` / `@babel/standalone` (with virtual import-map support for multi-file `.jsx`), `vue`, `svelte`, `tailwindcss`, and `bootstrap`.
2. **Preview:** `flutter_inappwebview` loads `https://<project_id>.nimo.local/index.html`. JS console/runtime errors trigger **"Ask AI to fix this"** in Chat.
3. **Export Packaging:**
   - **Path A (Web Wrapper):** Copies project files **plus** required offline `/vendor/*` libs (or pre-transpiled JS/CSS) into template `assets/www/`, patches `applicationId`, `app_name`, `versionCode`, and launcher icon, compiles via `aapt2`, and signs APK (`apksig`) or builds/signs AAB (`aapt2 --proto-format` + `bundletool`). Includes lightweight splash screen for instant perceived startup.
   - **Path B1/B2 (Native Android):** Checks free RAM & storage → saves/frees LLM → invokes `ToolRunner` → outputs signed `.apk`/`.aab` to `/files/exports/<id>/`. On failure, **"Ask AI to fix this"** reloads the model and feeds the compiler error back into Chat.

---

## 6. Local Storage & Directory Layout

### 6.1 Drift (SQLite) Schema
- `projects`: `id`, `name`, `type` (`web` | `android_native`), `framework`, `package_id`, `root_path`, `created_at`, `updated_at`
- `messages`: `id`, `project_id`, `role`, `content`, `last_acked_seq`, `status` (`streaming` | `complete` | `stopped` | `error`), `created_at`
- `checkpoints`: `id`, `project_id`, `message_id`, `base_checkpoint_id`, `diff_path`, `created_at` *(diff-based, capped at 20 per project)*
- `models`: `id`, `hf_repo`, `filename`, `local_path`, `size_bytes`, `sha256`, `license`, `is_verified`, `is_active`
- `builds`: `id`, `project_id`, `format` (`apk` | `aab` | `zip`), `path_used` (`web_wrapper` | `light_native` | `gradle`), `status`, `output_path`, `log_path`, `created_at`

### 6.2 Filesystem Layout (App-Private Storage)
```text
/data/user/0/com.nimo.ai/files/
+-- models/          # Downloaded .gguf models + max 1 active KV-cache snapshot (<=350 MB)
+-- sessions/        # Append-only sequenced token journals (.jsonl)
+-- toolchain/       # Non-executable toolchain assets (offline Maven cache, templates)
+-- keystores/       # Debug and release keystores (passwords in Android Keystore)
+-- projects/        # Per-project source trees + diff checkpoints
+-- exports/         # Built .apk, .aab, and .zip artifacts ready to share/install
```

---

## 7. Device Tiers, 4 GB Performance & Target Metrics

### 7.1 Device Tiers & Commercial Model Policy
| Tier | RAM | Free Storage | Approved Commercial Model Profile | Local Build Support |
|---|---|---|---|---|
| **Minimum (Low-RAM)** | **4 GB** | 6 GB | **Qwen2.5-Coder 0.5B / 1.5B** (`Q4_K_M` / `IQ4_XS`, **Apache 2.0**), `n_ctx = 2048` | Path A (Web Wrapper APK/AAB); Path B1 (if `S4-lite` passes) + ZIP export |
| **Recommended** | **6–8 GB** | 15 GB | Commercial-licensed **3B** coding model (`Q4_K_M`), `n_ctx = 4096` *(Exclude Qwen2.5-Coder 3B — `qwen-research` license)* | Path A + Path B1; Path B2 (Gradle) on 8 GB+ (6 GB warning) |
| **High-End** | **12 GB+** | 20 GB+ | **Qwen2.5-Coder 7B** (`Q4_K_M`, ~4.5 GB, **Apache 2.0**), `n_ctx = 4096+` | Full Path A + Path B2 (Native Gradle) |

### 7.2 Memory & `lmkd` Guardrails (4 GB RAM Safe)
- **Single-Heavy-Task Budget:** WebView is paused/disposed when off the Preview tab. Live reload during streaming is enabled on **6 GB+ only**; on 4 GB, preview reloads after generation completes, and an idle LLM unloads after 60s in Preview.
- **`llama.cpp` 4 GB Tuning:** `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0`, `n_ctx = 2048`, `n_batch = 128`, `n_threads = min(4, bigCores)`.
- **Native Gradle (8 GB+ / 6 GB Warning):** `-Xmx1536m --no-daemon` (or `-Xmx768m` test profile on 6 GB), `org.gradle.parallel=false`, `org.gradle.workers.max=1`. Never run Gradle alongside loaded LLM.
- **Android Hooks:** `ComponentCallbacks2.onTrimMemory` flushes caches and unloads idle models on `RUNNING_LOW` / `RUNNING_CRITICAL`. `PowerManager.addThermalStatusListener` auto-pauses at `THERMAL_STATUS_SEVERE`.

### 7.3 Target Metrics (Validated in Phase 0 & QA)
| Metric | 4 GB Tier | 6–8 GB Tier | 12 GB+ Tier |
|---|---|---|---|
| Generation speed | 8–15 tok/s (1.5B) | 5–12 tok/s (3B) | 3–8 tok/s (7B) |
| Time to first token (loaded) | < 3 s | < 4 s | < 6 s |
| Model load time | < 8 s | < 12 s | < 20 s |
| Web wrapper build (APK) | < 15 s | < 10 s | < 10 s |
| UI frame rate while streaming | 60 fps | 60 fps | 60 fps |
| Survives swipe-away mid-generation | 100% on matrix | 100% | 100% |

---

## 8. Play Store, Policy & Licensing Compliance

- **16 KB Page-Size Alignment:** Enforced on Nimo AI's `.so` libraries (`llama.cpp`, `sqlite3`) and any native libraries inside exported AABs.
- **No Unverified Dynamic Code Downloads:** Play builds package toolchain executables via **Play Feature Delivery** (`lib*.so`); direct APK builds use APK splits / signed companion plugin.
- **Permissions:** Default to **`FileProvider` Share / Export** on Play builds (avoid `REQUEST_INSTALL_PACKAGES`); declare `ForegroundService` type (`dataSync` / `specialUse`) and handle Android 13+ `POST_NOTIFICATIONS`.
- **Model Licensing:** Display exact license per model; exclude non-commercial `qwen-research` models (e.g., Qwen2.5-Coder 3B) from default catalog.

---

## 9. Phase 0: Mandatory Prototype Spikes (Decision Gates)

| Spike | Validation Goal | Pass Criteria | Local Fallback if Failed |
|---|---|---|---|
| **S1: Service Inference** | Single-process Kotlin `ForegroundService` + JNI survives swipe-away & OEM battery managers | 10-min generation completes on 3+ OEMs (Xiaomi/Oppo/Samsung) | OEM reliability guide + chunked `.jsonl` resume |
| **S2: `aapt2` & Path A APK** | Run `aapt2` from `nativeLibraryDir`, patch manifest/packageId, bundle `/vendor/*`, sign APK | Valid installable WebView APK on Android 10–15 | Project ZIP export |
| **S3: On-Device AAB** | Run `aapt2 --proto-format` + `bundletool` on ART & JAR-sign 16 KB-aligned AAB | Passes `bundletool validate` & installs locally | Ship APK locally + Project ZIP for Play AAB packaging |
| **S4-lite: Light Native** | Direct `kotlinc`/`javac` + `d8` + `aapt2` (no Gradle) on 4–6 GB phone | Builds minimal Kotlin/XML APK within 500 MB RAM | Scope 4 GB local builds strictly to Path A (Web) + ZIP |
| **S4-full: Native Gradle** | Minimal Compose/Kotlin Gradle build on 8 GB phone (`--no-daemon`) | Succeeds cleanly with offline Maven cache | Keep Path B1 (Light Native) + ZIP export for Android Studio |
| **S5: Model & Edit Fit** | Hybrid GBNF + loop detector (1.5B) & search/replace (3B/7B) | >=70% valid, applicable edits across 30 prompts | Template-guided whole-file generation |

---

## 10. MVP Roadmap

| Phase | Scope | Exit Criteria |
|---|---|---|
| **0: Spikes** | Execute S1–S5; lock commercial 3B model & offline Maven allowlist | Decision gates passed; fallbacks confirmed |
| **1: Migration & App Shell** | Audit existing chatbot; migrate chats/models; Chat/Code/Preview tabs, templates, EN/HI, model header | Complete UI + migrated data |
| **2: Inference & Downloads** | `WorkManager` downloader (SHA-256), Model Manager, single-process `InferenceService` + `.jsonl` cursor, Stop | Swipe-away survival, instant Stop |
| **3: Vibe-Coding Core** | Stream parser, path-traversal guard, hybrid GBNF + loop guard, file CRUD, diff checkpoints | Multi-turn edits with undo/redo |
| **4: Secure Preview** | Virtual `shouldInterceptRequest` origin, CSP + URI blocking, offline `/vendor/*`, JS console + "Fix AI", Open in Browser | Isolated offline preview + fix loop |
| **5: Local Build & Export** | Path A (APK/AAB with dynamic manifest & `/vendor/*`), AES-256-GCM keystore backup, ZIP export, Build History | Valid signed 16 KB-aligned APK/AAB |
| **6: Native & Hardening** | Path B1/B2, automated unit/security tests, OEM & 4 GB/8 GB/12 GB stress QA, Play audit | All automated & device QA pass |

---

## 11. Automated Testing & QA Device Matrix

### 11.1 Automated Test Suite (CI / Local)
- **Unit tests:** `.jsonl` cursor replay & deduplication; Chat/Code block parser; GBNF/search-replace edit matcher; n-gram loop detector.
- **Security tests:** Path traversal & Zip Slip rejection (`..`, URL-encoded paths, symlinks); WebView URI scheme blocking (`intent://`, `file://`); CSP header enforcement; SHA-256 checksum rejection.
- **Integration tests:** WebView wrapper APK/AAB structural validation (`apksigner verify`, `bundletool validate`); AES-256-GCM keystore export/import round-trip.

### 11.2 Manual QA Device Matrix
- **Devices:** One **4 GB** low-end phone, one **6–8 GB** mid-range phone, one **12 GB** flagship (Samsung, Xiaomi/Redmi, Oppo/Vivo/Realme; Android 15 + 16 KB page-size target).
- **Scenarios:** Swipe-away & reopen mid-generation; 10-min screen-lock run; Stop from Chat & Notification; `WorkManager` download resume; `onTrimMemory` unload/reload; thermal pause/resume; Stop + Undo checkpoint; build failure -> AI fix loop; full airplane-mode offline run; EN/HI & accessibility checks.

---

## 12. Remaining Open Questions for Client Sign-Off
1. **Release channel:** Google Play only, direct APK sideloading, or both? *(Determines Play Feature Delivery vs. split/companion packaging and `PackageInstaller` scope.)*
2. **4 GB Native Kotlin/Java scope:** If Spike `S4-lite` proves too slow/heavy on 4 GB phones, is limiting 4 GB local APK/AAB builds to **Web projects (Path A)** + **ZIP export** (while reserving local Native builds for 6–8 GB+) acceptable?
3. **3B Model Selection:** Which commercial-licensed 3B model (e.g., Llama 3.2 3B / SmolLM / Granite / StarCoder) is approved for the 6–8 GB tier?
4. **Target timeline & MVP cut-line:** What is the target launch date and must-have scope for v1.0?
