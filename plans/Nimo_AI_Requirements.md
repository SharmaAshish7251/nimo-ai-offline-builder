# Nimo AI: Requirements Document

**Project:** Nimo AI, an on-device (local) AI vibe-coding app
**Platform:** Android (v1; Flutter codebase kept iOS-ready where practical)
**Framework:** Flutter (with Kotlin Android native layer)
**Version:** 0.7 (Confirmed Local On-Device + Optional GitHub/Vercel Publish)
**Status:** Confirmed local on-device scope; aligned with [nimo_ai_security_fallback_proof_master_plan_v0_7.md](nimo_ai_security_fallback_proof_master_plan_v0_7.md)

---

## 1. Project Overview

Nimo AI is currently a simple **local AI chatbot**. The goal is to turn it into a **vibe-coding app**: the user describes what they want, and a locally running AI model writes the code, shows a live preview, and exports a real installable app (APK/AAB). Everything runs **on the phone**, and the AI keeps working even when the app is closed or in the background.

### 1.1 Current State (what exists today)

**Main chat screen**
- Header: sidebar toggle, app name "Nimo AI", "Online" status
- Top-right buttons: **Download** (downloads the model from Hugging Face) and **Appearance** (light/dark mode)
- Empty state: "How can I help today?" with a message input box

**Sidebar**
- New chat button and Recent chats list
- Menu: Log in, Get help, Language, Appearance
- Footer: "Guest, Not signed in"

At this stage it is **only a chatbot**, not a vibe coder.

### 1.2 Goal

Build a **vibe-coding app** that can generate, preview and package apps using a model running fully on the device.

---

## 2. Core Functional Requirements

### 2.1 Local AI Inference
- The AI model runs **locally on the device** (the model file is already available).
- Model is downloaded from **Hugging Face** using the Download button in the header.
- Supported model format to be confirmed (GGUF / MediaPipe / other).
- Works offline after the model is downloaded.

### 2.2 Background Execution
- After the user gives a command and switches to another app (or closes Nimo AI), the AI **must keep working until the task is complete**.
- Implemented with an Android **Foreground Service** and a persistent notification.
- The notification shows progress and has a **Stop** action.
- A notification is shown when the task completes.

### 2.3 Stop / Cancel Generation
- A visible **Stop button** is shown while the AI is generating.
- Used when the user gives a wrong command or makes a mistake.
- Stops generation immediately (cancel flag checked after every token).
- Behaviour of partial output after stopping (keep or discard) to be confirmed with the client.

### 2.4 Live Token Streaming
- The model's output tokens are **streamed live** to the screen as they are generated.
- UI updates should be batched (for example every 30 to 50 ms) to avoid lag.
- Streaming works in both the Chat section and the Code section.

### 2.5 Separate Sections
The app has three separate sections:

| Section | Purpose |
|---|---|
| **Chat** | Text conversation with the AI |
| **Code** | Generated code, shown live as it streams, with syntax highlighting |
| **Preview** | Live preview of the generated app |

Code and text must be **separated automatically**. Code blocks go to the Code section, and explanations stay in Chat.

### 2.6 Preview Section

The Preview section shows the generated app **running live**, so the user can see the result without leaving Nimo AI.

**What the user sees**
- A **phone-style frame** showing the running app (rendered in a WebView).
- A **top bar** with: Refresh, Full-screen, Rotate (portrait/landscape), and a device-size selector (phone / tablet).
- A **Download/Export** button with two options: **APK** and **AAB** (see 2.7).
- A **status line** such as "Building...", "Running" or "Error".

**Behaviour**
- Supports **HTML, CSS, JavaScript and React** projects.
- Preview **updates automatically** while the AI is writing code (live reload), or when the user taps Refresh.
- If the code has an error, show a clear **error message / console log** and an option to **"Ask AI to fix this"**.
- The preview works **offline** (all assets served locally).
- Preview is **sandboxed**, so generated code cannot access the user's files or other apps.
- The user can switch between **Chat, Code and Preview** at any time without losing the AI's progress, and the AI keeps generating in the background.
- The latest preview is **saved with the project**, so it can be reopened later.

**Limitation**
- Preview for native **Kotlin/Java** apps is **limited on-device**. Options: a UI-only approximation, or a cloud build with a streamed emulator (see Open Questions).

**Preview screen layout (reference)**

```
+--------------------------------------+
| Nimo AI           [Download] [Theme] |
| [ Chat ]  [ Code ]  [ Preview* ]     |
+--------------------------------------+
| Refresh | Full-screen | Rotate | Size |
|                                      |
|        +--------------------+        |
|        |                    |        |
|        |   Running app      |        |
|        |   (live preview)   |        |
|        |                    |        |
|        +--------------------+        |
|                                      |
| Status: Running     [Console]        |
| [ Export APK ]      [ Export AAB ]   |
+--------------------------------------+
```

- Contains the **Download/Export** option (see 2.7).

#### 2.6.1 Website Preview

Generated website code must also be previewable inside the app.

**Supported on-device**

| Website type | Approach |
|---|---|
| HTML + CSS + JS (multi-page) | Serve files from a local server and open in WebView |
| React (JSX) | In-browser compilation (Babel standalone or esbuild-wasm), with React bundled in the app |
| Vue / Svelte | In-browser compilation, same approach |
| Tailwind / Bootstrap | Libraries bundled in app assets (no CDN dependency, so it works offline) |

**Not supported on-device (out of scope for v1)**
- Frameworks requiring a Node.js server or heavy desktop bundler (e.g., Next.js, Angular, Nuxt)
- Server-side backends (PHP, Node, Python, external databases)
- The app shows a clear message explaining that only client-side web apps and supported native Android projects can be built locally on-device.

**Requirements**
- Serve the project from a **local HTTP server** (`shelf` in Flutter) on localhost, so multi-page sites, relative links, CSS, JS and images work correctly.
- **Responsive modes:** Mobile / Tablet / Desktop width presets, zoom, and rotate.
- **Page selector** dropdown to switch between pages (`index.html`, `about.html`, etc.).
- **JS console and error panel** with an "Ask AI to fix this" button.
- **Open in browser** button.
- **Export & Publish:** Export locally as **ZIP**, **APK**, or **AAB** (WebView wrapper with optional custom launcher icon & theme carry-over), plus optional opt-in **Push to GitHub** and **Deploy to Vercel** (REST APIs).
- All libraries (React, Tailwind, Bootstrap, `/vendor/lucide-icons.js`, etc.) are **bundled in app assets** so preview works fully offline.

### 2.7 Export & Publish: APK, AAB, GitHub & Vercel
- The user can export the generated app locally as an **APK**, **AAB**, or **ZIP**.
- **Build method (Confirmed):** **100% local on-device** — compiled on the same Android device without any remote build server.
  - Web projects (HTML/CSS/JS/React/Vue/Svelte) are packaged as a local **WebView-wrapper APK/AAB** (with pre-transpiled bundles and optional custom icon + accent color carry-over).
  - Native Android projects (Kotlin/Java/XML/Compose) are compiled via an embedded local **JDK + Gradle + Android SDK/build-tools** toolchain.
- App signing (auto-generated local debug/release keystore vs. user-imported keystore) to be finalized in detailed design.
- **Optional Online Publish (Opt-In Only):**
  - **Direct Push to GitHub:** OAuth Device Flow / PAT stored in Android Keystore; pushes files via GitHub Git Data REST API (zero native `git` binary) after pre-upload Secret Scanner + user file confirmation.
  - **Direct Deploy to Vercel:** Token/OAuth stored in Android Keystore; uploads & deploys web projects via Vercel REST API (`https://api.vercel.com/v13/deployments`) for an instant live `*.vercel.app` preview URL after Secret Scanner + consent check.

### 2.8 Supported Languages and Frameworks
- **Must-have:** Kotlin, Java, HTML, CSS, JavaScript, React
- The AI should be able to create multi-file projects (to be confirmed).

---

## 3. UI Changes Required

### 3.1 Header
Existing top-right buttons:
1. Download (model download from Hugging Face)
2. Appearance (light/dark)

**Two new buttons to add:**
3. **Code**: opens the Code section
4. **Preview**: opens the Preview section

### 3.2 Layout Recommendation
Four buttons in the header will be tight on a phone screen. Recommended:
- Keep **Download** and **Appearance** in the top-right.
- Add **Chat | Code | Preview** as **tabs** below the header.

The final choice (header buttons vs tabs) is to be confirmed with the client.

### 3.3 Other UI Elements
- **Appearance & Multi-Color Theme:** Light / Dark / System / **AMOLED Pure Black** mode + selectable multi-color accent palettes (and optional Android 12+ Material You Dynamic Color), synced live across app UI and Code editor themes
- **Iconography & Code Typography:** Consistent **FontAwesome** icons (`font_awesome_flutter`, tree-shaken in release builds) across tabs, drawer, file badges, Milestone Cards, and toasts, plus bundled **`JetBrains Mono`** font with pinch-to-zoom code sizing
- **Instant Starter Experience:** 3 pre-bundled playable starter apps available immediately in Preview/Export while the local model downloads in the background
- Stop button next to (or replacing) the Send button during generation
- Live Milestone Card in Chat with plain-English progress + 1-tap "Open Preview" and follow-up chips
- Code view with virtualized syntax highlighting (`re_editor` + `re_highlight`, Light/Dark editor themes), file switcher pill, and copy/undo buttons
- Model download progress bar (with pause/resume)
- Beautiful floating toasts (`NimoToast`) for live status/FCM updates and styled Material 3 pop-ups (build/deploy celebration, pre-permission prompt, publish consent, confirmations) without harsh OS alerts, plus an in-app **What's New (FCM Inbox)** drawer screen with opt-out toggle

---

## 4. Technical Approach

### 4.1 Technology Choice

| Option | Performance | Notes |
|---|---|---|
| **Native Kotlin + Jetpack Compose** | Best | Recommended if Android only. Direct llama.cpp/MediaPipe, built-in foreground service, lowest memory use. |
| **Flutter** | Very good | Good choice if iOS is also needed (`dart:ffi` for llama.cpp). |
| **React Native** | Good | Fastest if the team knows JS/React (`llama.rn`). Needs native modules for the background service. |

**Decision (Confirmed):** The client has chosen **Flutter** with a **Kotlin native Android layer** (`InferenceService` + local build toolchain).
- **Flutter stack:** Riverpod (state), `go_router` (navigation), `dynamic_color` (Material 3 Light/Dark + multi-color themes), `font_awesome_flutter` (icons), `re_editor` + `re_highlight` (syntax highlighting), Drift / SQLite (local database), `flutter_inappwebview` (`shouldInterceptRequest` + temporary `shelf` preview), `background_downloader` (`WorkManager` downloads), and `firebase_messaging` (FCM live pushes).
- **Native Kotlin layer:** Handles single-process `InferenceService` (`llama.cpp` via JNI), persistent notification with Stop action, wake/thermal/RAM lifecycle, and invoking the on-device APK/AAB build pipeline.

> AI speed (tokens per second) is governed by the C++ inference engine (`llama.cpp`), while Flutter handles UI smoothness and Kotlin handles OS-level services and builds.

### 4.2 Main Components

| Component | Confirmed Approach |
|---|---|
| UI & Icons | Flutter Material 3 (`dynamic_color` Light/Dark + multi-color themes) + `font_awesome_flutter` |
| Inference engine | `llama.cpp` via JNI inside Kotlin `InferenceService` (MediaPipe/MLC as fallback) |
| Background work | Kotlin Android `ForegroundService` + persistent notification + `.jsonl` token journal |
| Streaming | `EventChannel` + `.jsonl` cursor replay, batched UI updates (30–50 ms) |
| Code editor & highlighter | `re_editor` + `re_highlight` (HTML/CSS/JS/JSX/Kotlin/Java/XML/Gradle, Light/Dark themes) |
| Preview | `flutter_inappwebview` (per-project virtual origin via `shouldInterceptRequest` + temporary `shelf`) |
| Model download | `background_downloader` (`WorkManager`) with range-request resume and SHA-256 verification |
| Local storage | Drift (SQLite) for chats/projects + app-private filesystem workspace |
| Live notifications | Firebase Cloud Messaging (`firebase_messaging` + local Updates Inbox) for remote updates + local `NotificationCompat` (`[Open Preview]` / `[Install / Share]` quick actions) for offline tasks |
| Publish & Backup (Optional) | `dio` REST client for **GitHub Push** (OAuth Device Flow + Git Data API) and **Vercel Deploy** (`v13/deployments`), gated by Secret Scanner & Android Keystore tokens |
| Build and export | **100% on-device** in-process WebView APK/AAB patcher (`AXML`/`resources.arsc`/`apksig`) + local JDK/Gradle/Android SDK (`aapt2`, `d8`, `bundletool`) for native apps |

---

## 5. Non-Functional Requirements

- **Performance:** smooth UI while the model is generating; no UI freezing
- **Memory:** Support **4 GB RAM** devices safely via low-memory profiles (small quantized models, `mmap`, KV-cache quantization, automatic model unloading during builds, and `onTrimMemory` cache eviction)
- **Battery and heat:** warn or auto-pause when the phone is overheating or the battery is low
- **Privacy:** chats and code stay on the device unless the user chooses otherwise
- **Reliability:** the foreground service must survive the app being swiped away where Android allows it
- **Storage:** handle "storage full" during model download
- **Minimum device:** **Android 8+ and 4 GB RAM** (0.5B–1.5B Q4 quantized models + Web/WebView APK/AAB builds; 6–8 GB+ RAM recommended for 3B models and heavy native Gradle builds)

---

## 6. Open Questions for the Client

### Users and Platform
- Who is the target user: beginners, developers, or both?
- Minimum Android version and minimum phone RAM?

### AI Model
- Which model, what size (1B, 3B, 7B), and what format (e.g., GGUF)?
- Fixed model, or can users import/switch any Hugging Face model?
- Must the app work 100% offline after model & build-tool setup?

### Background Execution
- How long should the AI keep working in the background?
- Is a notification with progress and a Stop button acceptable?
- What should happen on low battery or overheating?

### Vibe Coding
- Multi-file projects or single files?
- Should users be able to edit the generated code?
- Should the AI read and modify an existing project?
- Is project history and undo/redo needed?

### Preview
- Is preview needed for native Kotlin/Java apps? (On-device options are limited to UI approximation or installing the locally built APK.)

### APK / AAB Export
- Who handles release signing keys (auto-generated on-device keystore vs. user-imported keystore)?
- Are debug-signed APKs sufficient for quick testing, or are release-signed AABs required immediately?

### UI and Account
- Header buttons or tabs?
- Separate screens or split view? Tablet and landscape support?
- UI languages required?
- Is login required, or is Guest mode enough? Cloud sync?
- Are branding assets (logo, colors) final?

### Safety and Control
- After Stop, keep or delete the partial output?
- Should the AI ask permission before deleting or overwriting files?
- Any content restrictions?

### Business
- Budget, deadline, team size?
- Free, paid or subscription? Ads?
- What exactly is in the MVP?

---

## 7. Suggested Development Phases

| Phase | Scope |
|---|---|
| **Phase 1: Inspect & Foundation** | Audit existing chatbot, Hugging Face downloader, and Flutter/Kotlin project structure |
| **Phase 2: On-Device Build PoC** | Prove local APK/AAB compilation on a physical Android device (JDK + Gradle + SDK/build tools + WebView wrapper) |
| **Phase 3: UI & Workspace** | Add Code and Preview sections (tabs), file explorer, syntax-highlighted editor; keep Chat, Download, Appearance |
| **Phase 4: Streaming & Stop** | `llama.cpp` FFI streaming, automatic Chat/Code separation, Stop button & safe cancellation |
| **Phase 5: Background Service** | Kotlin `ForegroundService`, persistent notification with progress and Stop, state recovery |
| **Phase 6: Preview & Export** | `shelf` + `flutter_inappwebview` live preview (responsive modes, console, page selector) + local APK/AAB export & signing |
| **Phase 7: Polish & Hardening** | Low-RAM & thermal/battery guardrails (unloading LLM during Gradle builds), device testing, bug fixes |

---

## 8. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| Building APK/AAB on a phone is very heavy | High | Prove toolchain in Phase 2; unload LLM from RAM during Gradle builds; offer lightweight WebView-wrapper builds for web projects |
| Native Kotlin/Java live preview is hard on-device | Medium | Live-preview web projects in WebView; for native apps, build & install/launch the local APK |
| Low-RAM phones (4 GB) cannot run larger models or concurrent builds | High | Default 4 GB devices to 0.5B–1.5B `Q4_K_M`/`IQ4_XS` models with `mmap` + quantized KV cache; unload LLM before builds; use `--no-daemon -Xmx512m` for Gradle |
| Android may kill background processes | High | Kotlin `ForegroundService`, battery-optimization exemption prompt, persisted checkpoints |
| Phone overheating during long tasks | Medium | Thermal monitoring and auto-pause |
| UI lag during fast token streaming | Medium | Batch UI updates (30–50 ms) in Dart Isolate |

---

## 9. Out of Scope (for v1, unless confirmed otherwise)

- iOS app release (Flutter codebase kept clean, but iOS build/signing not in v1)
- Remote / cloud build server
- Cloud sync of chats and projects
- Play Store publishing assistance
- Server-side backends and Node-only web frameworks (Next.js, Angular, Nuxt)

---

## 10. Summary of Must-Haves

- Local AI model, downloaded from Hugging Face
- Keeps working in the background
- Stop button for wrong commands
- Live token streaming
- Separate Chat, Code and Preview sections
- Preview for HTML/CSS/JS/React
- Export as APK and AAB locally on-device (plus optional opt-in Push to GitHub & Deploy to Vercel)
- Kotlin, Java, HTML, CSS, JS and React code generation
- Download and Appearance buttons stay in the header, plus new Code and Preview access
