# Nimo AI — Security & Fallback-Proof Master Plan (v0.4)

**Project:** Nimo AI (100% Local On-Device AI Vibe-Coding App)  
**Target Platform:** Android (v1; Flutter codebase kept modular for future iOS)  
**Primary Stack:** Flutter (Dart) + Native Android (Kotlin) + `llama.cpp` (JNI) + On-Device / Cloud-Fallback Build Toolchain  
**Aligned With:** `Nimo_AI_Requirements.md` (v0.4)

---

## 1. High-Level System Architecture

Nimo AI uses a **three-layer, service-owned architecture** designed so the UI stays at 60fps during token streaming, AI inference and model downloads survive app swipe-away, and every risky subsystem has a built-in fallback.

```text
+-------------------------------------------------------------------------+
|                        FLUTTER PRESENTATION LAYER                       |
|  Riverpod  |  go_router  |  Chat  |  Code  |  Preview  |  Model Manager |
+------------------------------------+------------------------------------+
                                     |
                 (MethodChannel / EventChannel) + .jsonl journal replay
                                     |
+------------------------------------v------------------------------------+
|                       KOTLIN NATIVE ANDROID LAYER                       |
|  InferenceService (ForegroundService — owns LLM lifecycle)              |
|   - llama.cpp via JNI, atomic cancel flag checked per token             |
|   - appends RAW tokens to /files/sessions/<id>.jsonl                    |
|   - saves/restores KV-cache state on unload/reload                      |
|   - persistent notification with progress + Stop PendingIntent          |
|  WorkManager Downloader (GGUF & Packs) | Thermal & Low-RAM Monitor      |
|  ToolRunner (Build Orchestrator)       | Encrypted Keystore & Export    |
+------------------+--------------------------------------+---------------+
                   | (JNI)                                | (exec / in-process / cloud)
                   v                                      v
+--------------------------------+     +----------------------------------+
|     LOCAL AI ENGINE (C++)      |     |      BUILD TOOLCHAIN             |
| - llama.cpp (GGUF quantized)   |     | - Path A (Fast Web): aapt2 +     |
| - CPU NEON (+ optional Vulkan) |     |   in-process apksig / JAR sign   |
| - GBNF grammar decoding        |     | - Path B (Native, 8 GB+): JDK 17 |
| - 16 KB page-aligned .so       |     |   + Gradle + offline Maven cache |
+--------------------------------+     | - Path C (Fallback): Cloud Build |
                                       +----------------------------------+
+--------------------------------+
|  DART APPLICATION & DATA       |
| - Stream parser (Chat vs Code) |
| - Agent orchestrator & safety  |
| - Drift (SQLite) + workspace   |
| - shelf localhost server       |
+--------------------------------+
```

### Core Architectural Invariants
1. **The Kotlin service owns the LLM, not Flutter:** `llama.cpp` runs inside `InferenceService` via JNI on a dedicated native thread. If Android destroys the Activity or Flutter engine, generation continues uninterrupted.
2. **Single-writer generation journal:** Kotlin appends **raw tokens only** to `/files/sessions/<session_id>.jsonl`. Dart is the sole parser and file writer—replaying the journal on reconnect, applying edits to `/files/projects/<project_id>/`, and committing completed messages to Drift. This eliminates dual parsers and SQLite multi-process locking bugs.
3. **Never run inference on the UI thread:** Tokens reach Flutter in batches every **30–50 ms** via `EventChannel` using scoped rebuilds.
4. **Mutual exclusion with KV-cache persistence:** On constrained devices, the LLM is never held in RAM alongside a heavy build. Before unloading (`llama_free`), the service saves the KV-cache state (`llama_state_save_file`) to disk so the post-build *"Ask AI to fix this"* loop resumes without re-prefilling the entire prompt.
5. **Resilient background downloads:** All 1–4.5 GB model and toolchain downloads run in native Android **`WorkManager`** (via `background_downloader`) with HTTP range-resume and SHA-256 verification so they survive swipe-away and network drops.
6. **Zero assumptions on binary execution:** Every build tool runs behind a `ToolRunner` interface so execution can seamlessly switch between `nativeLibraryDir`, in-process ART libraries, or Cloud Build without touching UI or app logic.

---

## 2. Confirmed Tech Stack

### 2.1 Flutter Layer (UI & App Logic)
| Responsibility | Package / Technology | Notes |
|---|---|---|
| UI Framework | **Flutter (Material 3)** | Light/Dark theming, English & Hindi localization |
| State Management | **`flutter_riverpod` + `riverpod_annotation`** | Scoped stream state (`select` / `ValueNotifier`) |
| Navigation | **`go_router`** | Workspace tabs, Model Manager, Settings |
| Local Database | **`drift` + `sqlite3_flutter_libs`** | Projects, messages, diff checkpoints, models, builds |
| Preview Server | **`shelf` + `shelf_static`** | Bound to `127.0.0.1`, ephemeral port, per-session auth token |
| WebView Runtime | **`flutter_inappwebview`** | Sandboxed preview, JS console capture, viewport toggles |
| Code Editor | **`re_editor`** (fallback: WebView CodeMirror 6) | Virtualized line rendering, syntax highlighting, streaming append |
| Background Downloads | **`background_downloader`** (`WorkManager`) + **`crypto`** | Survives app kills; resumable; SHA-256 verification; optional HF token |
| Export & Sharing | **`path_provider`, `archive`, `share_plus`** | Project ZIP export; APK/AAB sharing via `FileProvider` |
| Secure Storage | **`flutter_secure_storage`** (Android Keystore) | Release keystore passwords and optional Hugging Face tokens |

### 2.2 Local AI Inference Layer
| Component | Technology | Notes |
|---|---|---|
| Inference Core | **`llama.cpp` via JNI** inside Kotlin `InferenceService` | GGUF `Q4_K_M`, `IQ4_XS`, `Q3_K_M` |
| Engine Abstraction | **`InferenceEngine` (Kotlin interface)** | Allows swapping in MediaPipe / MLC LLM later |
| Acceleration | CPU ARM64 NEON default; optional Vulkan | Auto-falls back to CPU NEON on Vulkan init/OOM errors |
| Memory Tuning | `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0` | Cuts RAM ~40–50%; lets Android page weights safely |
| State Persistence | `llama_state_save_file` / `llama_state_load_file` | Fast resume after build/preview unloads |
| Cancellation | Native C++ `std::atomic<bool>` checked per token | Instant Stop from Chat or Notification |
| Native Alignment | NDK **16 KB page-size alignment** | Mandatory for Android 15+ and Google Play |

### 2.3 Native Android Layer (Kotlin)
| Component | Technology | Notes |
|---|---|---|
| Background Execution | `ForegroundService` (`dataSync` / `specialUse`) + `PARTIAL_WAKE_LOCK` (with timeout) | Keeps generation/builds alive when user switches apps or swipes away |
| Notification | `NotificationCompat`, progress bar, **Stop** `PendingIntent` | Also posts a "Task complete" notification |
| Thermal & Memory Guard | `PowerManager.addThermalStatusListener`, `ActivityManager.MemoryInfo`, `ComponentCallbacks2.onTrimMemory` | Warns, auto-pauses, or unloads idle models |
| Build Runner | `ToolRunner` abstraction | Streams `stdout`/`stderr` live to Flutter via `EventChannel` |

### 2.4 Build Toolchain & Fallback Matrix (`ToolRunner`)
Android 10+ (API 29+) blocks executing binaries (`execve`) from writable app storage (`/files/`). All executable native binaries (`aapt2`, ARM64 JVM binaries) **must** be packaged as `lib*.so` inside **Play Feature Delivery (Dynamic Feature Modules)** with `android:extractNativeLibs="true"` so Android installs them into executable `nativeLibraryDir`. Non-executable assets (offline Maven JARs/AARs, templates) use **Play Asset Delivery**.

| Build Path | Target Projects | Execution Method | Primary Fallback |
|---|---|---|---|
| **Path A: Fast Web Wrapper** | HTML/CSS/JS/React/Vue/Svelte (All tiers) | Pre-built 16 KB-aligned WebView template + `aapt2` (`nativeLibraryDir`) + in-process `apksig` (APK) / JAR signing (AAB). No Gradle. | Cloud Build (if S2/S3 fail on a specific OEM/API) |
| **Path B: Native On-Device** | Kotlin / Java / Compose (**8 GB+ RAM only**) | Play Feature Delivery (ARM64 JDK 17 + `aapt2`) + Play Asset Delivery (Gradle + offline Maven cache + SDK). | Cloud Build (automatic on <8 GB RAM or low free RAM) |
| **Path C: Cloud Build** | 4–6 GB native apps, Node frameworks (Next.js/Angular), or local failure | Opt-in GitHub Actions or configurable remote build server. | Project ZIP export for manual desktop build |

---

## 3. App Design & Navigation Flow

### 3.1 Screen Map
```text
+-------------------------------------------------------------------+
| App Shell (Scaffold + Drawer)                                     |
|                                                                   |
|  Header: [=]  Nimo AI | Model: <name> / No model  [Download] [Theme]
|  Tabs:   [   Chat   ]   [   Code   ]   [   Preview   ]            |
+-------------------------------------------------------------------+
|  Chat               | Code                | Preview               |
|  - Message list     | - File tree drawer  | - Device toolbar      |
|  - Streaming bubble | - Breadcrumb path   |   (Refresh, Rotate,   |
|  - Status chip      | - Streaming editor  |    Phone/Tablet/Desk) |
|    (Thinking/Coding)| - Copy / Save /     | - Page selector       |
|  - Input bar +      |   Undo checkpoint   | - Sandboxed WebView   |
|    [Send] / [Stop]  |                     | - Console + "Fix AI"  |
|                     |                     | - [Export]            |
+---------------------+---------------------+-----------------------+

Navigation Drawer (Sidebar):
- [+ New Project / Chat]
- Recent Projects List (grouped by Web / Android)
- Menu: Model Manager | Toolchain Setup | Appearance | Language | Help
- Footer: Guest / Local Profile
```

*Header Status:* Displays exact model state (`Model: Qwen 1.5B loaded`, `Model: not loaded`, or `No model downloaded`) rather than "Online/Offline" since the app is offline-first.

### 3.2 Secondary Screens & Sheets
1. **Model Manager:** Lists GGUF coding models with RAM badges, exact commercial license notes, `WorkManager` download progress (Pause/Resume/Cancel), optional Hugging Face token input, and active model switcher.
2. **Toolchain Manager:** One-time download & verification for the Native Build Pack (with size and storage check). Hidden on devices below the 8 GB tier unless Cloud Build is chosen.
3. **Build & Export Bottom Sheet:** Triggered from Preview; lets user choose **APK**, **AAB**, or **ZIP**, pick Debug vs. Local Release Keystore, select build target (On-Device vs. Cloud), watch live logs, and share/install the output.
4. **Background Reliability Guide:** Shown on first run; explains battery optimization and Autostart settings for Xiaomi, Oppo, Vivo, Realme, and Samsung with deep links where possible.
5. **Permission Prompts:** Notifications (Android 13+), battery optimization exemption, and install packages (only when Install & Run is explicitly used on non-Play builds).

### 3.3 Preview for Native Android Projects
Native Kotlin/Java apps cannot be live-previewed inside Nimo AI. After a successful build, the Preview tab displays:
- Build status and live/saved log
- **Share / Export APK** (default on Play Store) or **Install & Run** (`PackageInstaller` where permitted)
- A brief note explaining why live preview is unavailable for native projects

---

## 4. Defense-in-Depth Security Architecture

1. **Localhost Preview Isolation (`shelf`)**
   - Bind strictly to `127.0.0.1` on an ephemeral free port (`0`).
   - Require a cryptographically random **per-session bearer token** (query param or header) on every request so other apps on the device cannot read user project files.
   - Configure Android `network_security_config.xml` to permit cleartext HTTP **only** for `127.0.0.1` (all external traffic remains HTTPS-only).
2. **WebView Sandboxing**
   - Disable `allowFileAccess`, `allowFileAccessFromFileURLs`, and `allowUniversalAccessFromFileURLs`.
   - Expose **zero** native JavaScript bridges to user-generated code except a read-only console-log forwarder.
   - Inject a strict Content Security Policy (CSP) restricting script/style loads to `127.0.0.1:<port>` so generated code cannot exfiltrate data.
3. **AI File-System Containment (Path Traversal Guard)**
   - Before Dart writes any file emitted by the LLM, canonicalize the target path and assert it starts with `/files/projects/<project_id>/`. Reject `..`, symlinks, or absolute paths.
   - Require explicit **user confirmation** before deleting or overwriting existing files, and always create a checkpoint first.
4. **Keystore & Signing Security**
   - Store release keystore passwords and aliases exclusively in **Android Keystore** (`flutter_secure_storage`), never in Drift/SQLite.
   - Provide an **encrypted keystore backup/export** flow and clearly warn users that losing a release keystore prevents updating their app (while noting that opting into **Google Play App Signing** lets them use a resettable upload key).
5. **Privacy & Cloud Build Consent**
   - Chats, source code, and models remain 100% on-device by default with zero telemetry.
   - Cloud Build (Path C) is strictly opt-in and displays a clear consent dialog listing exact files uploaded before any network transfer.

---

## 5. Fallback-Proof Technical Workflows

### 5.1 Live Token Streaming & Chat/Code Separation
A deterministic state machine runs in Dart over the `.jsonl` journal and live `EventChannel`:
- Normal text → appended to the active **Chat** message stream.
- Fenced code blocks (with optional file path headers like `// file: app/src/main/MainActivity.kt`):
  - Chat displays a compact inline **File Card** (`Writing MainActivity.kt…`, tap to jump to Code).
  - Code tokens stream directly into the **Code** tab's active file buffer.
- UI updates are throttled (**50 ms** on 4 GB, **30 ms** on 6 GB+) using `ValueNotifier` / Riverpod `select`.

### 5.2 Tiered Agent & Context Management
- **4 GB Tier (`n_ctx = 2048`, 0.5B–1.5B):** Default to **whole-file output** with `// file:` headers + **GBNF grammar-constrained decoding** to prevent broken markdown fences and failed diff matches. Scoped to single-page sites and small edits.
- **6 GB+ Tier (`n_ctx = 4096+`, 3B–7B):** Use **search/replace edit blocks** for existing files and whole-file output for new files. The orchestrator validates that each search block matches **exactly once**; on mismatch, it automatically retries once with the current file snippet before falling back to a whole-file rewrite.

**Context Budget (`n_ctx = 4096` example):**
| Slice | Approx. Share |
|---|---|
| System prompt & rules | 10% |
| Compact project file-tree map | 10% |
| Active & error-referenced file contents | 40% |
| Recent chat turns (older turns summarized) | 20% |
| Reserved generation output | 20% |

### 5.3 Background Execution, Safe Stop & Crash Recovery
1. User taps **Send** → Flutter starts `InferenceService` (foreground user action) and subscribes to the `EventChannel`.
2. Service loads model (or restores KV-cache), streams raw tokens to `/files/sessions/<id>.jsonl`, and updates the persistent notification.
3. If the user swipes the app away or locks the screen, inference continues. On reopen, Flutter replays the `.jsonl` journal and seamlessly attaches to the live stream.
4. **Safe Stop (Chat or Notification):** Sets the C++ atomic cancel flag → halts on the next token → marks output `[Stopped]` (or auto-rolls back to the last checkpoint if enabled in Settings) → stops service.
5. On completion, the service posts a "Task complete" notification and stops itself.

### 5.4 Offline Web Preview & Build / "Ask AI to Fix This" Loop
1. Project files are written to `/files/projects/<id>/www/`.
2. `shelf` serves the directory + bundled offline vendor assets (`/vendor/react.js`, `/vendor/babel.min.js`, `/vendor/tailwind.min.js`) on `127.0.0.1:<port>` with the session token.
3. On runtime/JS error, the console badge turns red and offers **"Ask AI to fix this"**, injecting the error stack + file context into Chat.
4. **Build Loop:** Pre-build check verifies free RAM & storage → `InferenceService` saves KV-cache and unloads LLM on constrained devices → `ToolRunner` builds & streams logs → on success, signed APK/AAB is saved to `/files/exports/<id>/` (WebView wrappers include a lightweight splash screen to mask offline JSX/CSS startup); on failure, **"Ask AI to fix this"** reloads the LLM + KV-cache and feeds the build error back into Chat.

---

## 6. Local Storage & Directory Layout

### 6.1 Drift (SQLite) Schema
- `projects`: `id`, `name`, `type` (`web` | `android_native`), `framework` (`html` | `react` | `kotlin` | `java`), `root_path`, `created_at`, `updated_at`
- `messages`: `id`, `project_id`, `role` (`user` | `assistant` | `system`), `content`, `status` (`streaming` | `complete` | `stopped` | `error`), `created_at`
- `checkpoints`: `id`, `project_id`, `message_id`, `base_checkpoint_id`, `diff_path`, `created_at` *(diff-based, capped at 20 per project)*
- `models`: `id`, `hf_repo`, `filename`, `local_path`, `size_bytes`, `sha256`, `license`, `is_active`
- `builds`: `id`, `project_id`, `format` (`apk` | `aab` | `zip`), `target` (`local` | `cloud`), `status`, `output_path`, `log_path`, `created_at`

### 6.2 Filesystem Layout (App-Private Storage)
```text
/data/user/0/com.nimo.ai/files/
+-- models/          # Downloaded .gguf models + KV-cache state snapshots
+-- sessions/        # Append-only raw token generation journals (.jsonl)
+-- toolchain/       # Non-executable toolchain assets (offline Maven cache, templates)
+-- keystores/       # Debug and user release keystores
+-- projects/        # Per-project source trees + diff checkpoints
+-- exports/         # Built .apk, .aab, and .zip artifacts ready to share/install
```

---

## 7. Device Tiers, Performance & Target Metrics

### 7.1 Device Tiers & Commercial Model Policy
| Tier | RAM | Free Storage | Approved Commercial Model Profile | Build Support |
|---|---|---|---|---|
| **Minimum** | **4 GB** | 6 GB | **Qwen2.5-Coder 0.5B / 1.5B** (`Q4_K_M`, **Apache 2.0**), `n_ctx = 2048` | Path A (Web Wrapper APK/AAB); Path C (Cloud) for Native |
| **Recommended** | **6–8 GB** | 15 GB | Commercial-licensed **3B** coding model (`Q4_K_M`), `n_ctx = 4096` *(Do NOT ship Qwen2.5-Coder 3B commercially — it uses `qwen-research`)* | Path A; Path B (Native) on 8 GB only; Path C fallback |
| **High-End** | **12 GB+** | 20 GB+ | **Qwen2.5-Coder 7B** (`Q4_K_M`, ~4.5 GB, **Apache 2.0**), `n_ctx = 4096+` | Full Path A + Path B (Native Gradle) + Path C |

### 7.2 Memory & `lmkd` Guardrails
- **Single-Heavy-Task Budget:** WebView is paused/disposed when not on the Preview tab. Live reload during streaming is enabled on **6 GB+ only**; on 4 GB, preview reloads after generation finishes, and an idle LLM unloads after 60s in Preview (saving KV-cache first).
- **`llama.cpp` 4 GB Tuning:** `use_mmap = true`, `use_mlock = false`, KV cache `q8_0`/`q4_0`, `n_ctx = 2048`, `n_batch = 128`, `n_threads = min(4, performanceCores)`.
- **Native Gradle (8 GB+ only):** Start at `-Xmx1536m --no-daemon`, `org.gradle.parallel=false`, `org.gradle.workers.max=1`. Never promise native Gradle on 4 GB devices.
- **Android Hooks:** `ComponentCallbacks2.onTrimMemory` flushes caches and unloads idle models on `RUNNING_LOW` / `RUNNING_CRITICAL`. `PowerManager.addThermalStatusListener` auto-pauses inference/builds at `THERMAL_STATUS_SEVERE`.

### 7.3 Target Metrics (To Validate in Phase 0 & QA)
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

- **16 KB Page-Size Alignment:** Required for both Nimo AI's native `.so` libraries (`llama.cpp`, `sqlite3`) **and** any native libraries bundled inside generated WebView-wrapper or native AABs.
- **Dynamic Code Execution Policy:** Never download executable binaries from a third-party server on Google Play builds. Deliver executable toolchain binaries via **Play Feature Delivery** (`lib*.so`), or distribute the native-toolchain variant outside Google Play.
- **Restricted Permissions:**
  - Default to **Share / Export via `FileProvider`** instead of requesting `REQUEST_INSTALL_PACKAGES` on Play Store builds (use `PackageInstaller` only where permitted).
  - Declare the `ForegroundService` type (`dataSync` with Android 15 6-hour/24h time-limit tracking, or `specialUse` with Play Console justification) and handle Android 13+ `POST_NOTIFICATIONS` gracefully.
- **Model Licensing:** Display each model's exact license in the Model Manager and verify commercial rights before adding any model to the default catalog.

---

## 9. Phase 0: Mandatory Prototype Spikes (Decision Gates)

| Spike | Validation Goal | Pass Criteria | Fallback if Failed |
|---|---|---|---|
| **S1: Service Inference** | Kotlin `ForegroundService` + JNI survives swipe-away, screen lock, and OEM battery managers | 10-min generation completes on 3+ OEMs (Xiaomi/Oppo/Samsung) | Document OEM setup + chunked resume via `.jsonl` |
| **S2: `aapt2` Execution** | Run `aapt2` from `nativeLibraryDir` (Play Feature Delivery `lib*.so`) on Android 10–15 | Compiles test web-wrapper resources on-device | Move Path A packaging to Cloud Build |
| **S3: On-Device AAB** | Produce & JAR-sign a valid 16 KB-aligned AAB without Gradle | Passes `bundletool validate` and installs on device | Ship APK locally; route AAB to Cloud Build |
| **S4: Native Gradle** | Build minimal Kotlin/Compose app on an 8 GB phone (`-Xmx1536m --no-daemon`) | Succeeds with acceptable time & peak RAM | Make Path B (Native) Cloud-only |
| **S5: Model & Edit Fit** | Benchmark GBNF whole-file (1.5B) and search/replace (3B/7B) | ≥70% valid, applicable edits across 30 prompts | Restrict small models to template-guided edits |

---

## 10. MVP Roadmap

| Phase | Scope | Exit Criteria |
|---|---|---|
| **0: Spikes** | Execute S1–S5; lock in commercial 3B model | Decision gates passed; fallbacks confirmed |
| **1: App Shell** | Chat/Code/Preview tabs, drawer, theming, EN/HI localization, Model status header | Complete UI with mock streams |
| **2: Inference & Downloads** | `WorkManager` downloader, Model Manager, `InferenceService` + JNI, `.jsonl` journal, Stop | Reliable generation, swipe-away survival, instant Stop |
| **3: Vibe-Coding Core** | Dart stream parser, path-traversal guard, tiered edit engine, diff checkpoints, KV-cache save/restore | Multi-turn edits with undo/redo |
| **4: Secure Preview** | Tokenized `shelf` server, sandboxed WebView, JS console + "Ask AI to fix this" | Offline web preview + error fix loop |
| **5: Build & Export** | Path A (Web Wrapper APK/AAB), encrypted keystore backup, ZIP export, Cloud Build opt-in | Valid signed 16 KB-aligned APK/AAB |
| **6: Native & Hardening** | Path B (8 GB+ if S4 passed) or Path C, OEM test matrix, thermal/RAM stress tests, Play policy audit | All QA scenarios pass on 4 GB / 8 GB / 12 GB devices |

---

## 11. Risk Register

| # | Risk | Impact | Mitigation |
|---|---|---|---|
| 1 | Background generation killed by OEM battery managers | High | Service-owned inference, `.jsonl` journal replay, reliability guide, S1 OEM testing |
| 2 | Tool binaries blocked by Android 10+ `noexec` | High | Play Feature Delivery `lib*.so` (`nativeLibraryDir`) in S2; `ToolRunner` cloud fallback |
| 3 | On-device AAB generation proves impractical | High | S3 early; ship APK locally, route AAB to Cloud Build |
| 4 | Native Gradle too heavy for most phones | High | Limit to 8 GB+; Cloud Build as primary native path |
| 5 | Small models produce malformed code/diffs | High | GBNF whole-file on 1.5B; validated search/replace on 3B–7B; honest tier expectations |
| 6 | Play Store rejects downloaded toolchain or permissions | Medium–High | Play Feature Delivery + `FileProvider` export; alternate distribution if needed |
| 7 | Model license blocks commercial use | Medium–High | Strict license audit per model (exclude Qwen2.5-Coder 3B) |
| 8 | Storage bloat from models, toolchain, checkpoints | Medium | Diff checkpoints (capped at 20), pre-download storage checks |
| 9 | Thermal throttling during long tasks | Medium | Thermal listener auto-pause, CPU thread cap |
| 10 | Lost release keystore | Medium | Encrypted backup/export + Google Play App Signing guidance |

---

## 12. Test Matrix, QA & Open Questions

### 12.1 Minimum QA Device Matrix
- **Devices:** One 4 GB low-end phone, one 6–8 GB mid-range phone, one 12 GB flagship; include Samsung, Xiaomi/Redmi, and Oppo/Vivo or Realme; include Android 15 and a 16 KB page-size target.
- **Core Scenarios:** Swipe-away mid-generation & reopen; 10-min screen-lock generation; Stop from Chat & Notification; `WorkManager` download resume after network drop; `onTrimMemory` unload & KV-cache restore; thermal pause/resume; Stop + Undo checkpoint; build failure → AI fix loop; APK signature & 16 KB alignment verification; full airplane-mode offline run.
- **Accessibility & Localization:** Screen reader labels (Send/Stop/Tabs), minimum touch targets, scalable text, English & Hindi strings.

### 12.2 Open Questions for Client Sign-Off
1. **Release channel:** Google Play, direct APK, or both? (Determines toolchain delivery and `PackageInstaller` scope.)
2. **Cloud Build:** Is opt-in Cloud Build acceptable, and who funds/hosts the build runner?
3. **Minimum RAM:** Is 4 GB a hard launch requirement, or can v1 target 6 GB+?
4. **3B Model Selection:** Which commercial-licensed 3B model is approved for the 6–8 GB tier?
5. **MVP Scope & Timeline:** What are the exact MVP cut-line, budget, and target launch date?