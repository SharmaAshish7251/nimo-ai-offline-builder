# Plan: Separate **Builder** & **Chats** Sidebar Workspaces (Option A)

## Goal
Replace the nested `Chat | Builder` toggle inside the message composer with two dedicated sidebar workspaces:
- **Builder:** All app-building projects (`web`, `flutter`, `androidNative`). Any prompt submitted here runs in Builder mode by default with the **Chat / Code / Preview** tabs.
- **Chats:** Pure offline general conversations (`ProjectType.chatOnly`). Runs strictly with `PromptBuilder.buildChatPrompt`—no project files, no `<nimo_file>` rules, and **Code / Preview** tabs hidden.
- **Option A ("Open in Builder"):** If a user asks to build an app while inside **Chats**, Nimo AI still answers normally and shows a 1-tap **Open in Builder** action on that reply to launch it in Builder.

---

## 1. Data & State Changes
**Files:** `lib/state/app_providers.dart`, `lib/data/db/app_database.dart`

1. **Workspace section state (`WorkspaceSection { builder, chat }`):**
   - Add `workspaceSection` to `WorkspaceState`.
   - **Landing behavior:**
     - On a **fresh launch** (no saved Builder projects or Chat threads yet), land in **Chats** (`WorkspaceSection.chat`, `AssistantMode.chat`).
     - If the user **was already working on something**, persist `nimo_last_active_project_id` in `SharedPreferences` (and update `updatedAt` on every Builder and Chat turn) so reopening the app restores the exact Builder project or Chat thread they were last working on—falling back to the most recently updated project/chat if cleared.
   - Derive `assistantMode` directly from `workspaceSection`: `builder` → `AssistantMode.builder`, `chat` → `AssistantMode.chat`.
2. **Multiple named general Chats via `ProjectType.chatOnly`:**
   - Reuse the existing `projects` + `messages` SQLite tables (`ProjectType.chatOnly`, `framework: 'chat'`), so each general chat thread supports listing, pinning, renaming, and deleting in the sidebar with zero schema breakage.
   - On `_init()`, migrate any legacy `'__nimo_chat__'` messages into a default `chatOnly` thread (`"General Chat"`) if needed.
3. **Workspace switching & handoff methods on `WorkspaceController`:**
   - `startNewBuilderProject()` / `openProject(p)`: switches `workspaceSection` to `builder` when `p.type != ProjectType.chatOnly`, or `chat` (and `activeTab = 0`) when `p.type == ProjectType.chatOnly`.
   - `startNewChat()`: clears `activeProject` and `files`, sets `workspaceSection = WorkspaceSection.chat`, `assistantMode = AssistantMode.chat`, `activeTab = 0`.
   - `sendPrompt(...)`:
     - In **Chats** (`workspaceSection == WorkspaceSection.chat`): never reads `state.files`, creates a `ProjectType.chatOnly` project titled from the user prompt if `activeProject == null`, and always calls `PromptBuilder.buildChatPrompt`.
     - In **Builder** (`workspaceSection == WorkspaceSection.builder`): always calls `PromptBuilder.buildBuilderPrompt` and creates a Builder project if needed.
   - `openInBuilderFromChat(String userPrompt, {String? framework})`: creates a fresh Builder workspace, switches `workspaceSection` to `builder`, and dispatches `userPrompt` to Builder.

---

## 2. Sidebar & Shell Layout
**Files:** `lib/ui/shell/workspace_shell.dart`, `lib/core/l10n/app_strings.dart`

1. **Sidebar (`_AppDrawer`) workspace sections:**
   - Add a clear two-option switcher at the top of the drawer:
     - **Builder** (app icon + active project count)
     - **Chats** (chat icon + active chat count)
   - Show context-aware primary CTA button: **New App Project** in Builder vs. **New Chat** in Chats.
   - Split the drawer list into two clean sections:
     - **BUILDER APPS** (`projects.where((p) => p.type != ProjectType.chatOnly)`)
     - **CHATS** (`projects.where((p) => p.type == ProjectType.chatOnly)`)
   - Keep existing Pin / Rename / Delete menu actions on both lists.
2. **Conditional Top Tabs (`WorkspaceShell`):**
   - When `ws.workspaceSection == WorkspaceSection.builder`: show the 3-tab bar (`Chat | Code | Preview`) and `IndexedStack(index: ws.activeTab, children: [ChatTab(), CodeTab(), PreviewTab()])`.
   - When `ws.workspaceSection == WorkspaceSection.chat`: hide the `Code` and `Preview` tabs completely and render `ChatTab()` directly with a clean `"Chats • Offline AI"` subheader.

---

## 3. Composer & Option A Handoff
**Files:** `lib/ui/tabs/chat_tab.dart`

1. **Remove `_ModePillToggle` from the input bar:**
   - Remove the `Chat | Builder` pill inside the bottom composer so mode selection lives cleanly in the sidebar.
   - Adapt input hint cleanly (`"Describe your app…"` in Builder, `"Ask anything…"` in Chats).
2. **Adapt empty state per workspace:**
   - **Builder:** Shows Instant Playable Starters and Quick Build Prompts (always running through `_dispatchPrompt` with permissions + framework picker).
   - **Chats:** Shows pure conversational quick prompts (no app-building starters).
3. **Option A — 1-tap "Open in Builder" on Chat replies:**
   - In **Chats**, if the user's prompt contains build/app intent (e.g. `build`, `create`, `make`, `website`, `web app`, `flutter`, `react`, `next`, `html`) or the assistant reply contains code fences (` ``` `), render an **Open in Builder** button below the reply.
   - Tapping **Open in Builder** runs the standard Builder pre-flight (permissions + framework picker if needed) and builds the app in a new Builder project.

---

## 4. Maximum Background Longevity & Live Task Notification
**Files:** `android/app/src/main/kotlin/com/example/nimo_ai/service/InferenceService.kt`, `android/app/src/main/kotlin/com/example/nimo_ai/MainActivity.kt`, `lib/core/services/native_bridge.dart`, `lib/ui/tabs/chat_tab.dart`

1. **Background longevity (`InferenceService.kt`):**
   - Increase `PARTIAL_WAKE_LOCK` timeout from 20 minutes to **60 minutes** (`60 * 60 * 1000L`) per job so long on-device builds don't lose CPU wake lock prematurely.
   - Override `onTimeout(startId: Int, fgsType: Int)` (Android 15+ compliance) to cleanly stop generation (`stopFlag.set(true)`, `LlamaBridge.requestStop()`, log + notify user, `stopSelf()`).
   - Request `POST_NOTIFICATIONS` alongside battery optimization exemption (`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`) so Android keeps the foreground service visible and unrestricted.
2. **Live Task & Timestamp Notification:**
   - Pass `taskTitle` and `taskMode` (`builder` / `chat`) into `NativeBridge.startGeneration(...)` → `MainActivity.kt` → `InferenceService`.
   - Format start & completion timestamps (`Started at hh:mm a` + live Android notification chronometer `setShowWhen(true)` / `setUsesChronometer(true)`) alongside what task is running (`Building <project>`, `Writing <tokens> tokens`, or `Answering <topic>`), and post completion/stopped notifications with the finished timestamp and duration.

---

## 5. Verification
- Update `test/widget_test.dart` and `test/ai_pipeline_test.dart` to verify:
  1. Builder vs. Chats sidebar navigation hides `Code`/`Preview` tabs in Chats and shows them in Builder.
  2. In-composer `Chat | Builder` toggle is removed.
  3. Chats mode sends pure chat prompts with zero code context and surfaces **Open in Builder** on build-like prompts/replies.
- Run `flutter analyze --no-pub` and `flutter test` (`NO_PROXY='127.0.0.1,localhost'`).
