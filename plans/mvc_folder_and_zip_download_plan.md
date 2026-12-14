# Plan: Upfront `NimoAI_<Name>` Folder, MVC Structure & Compress/Download ZIP

## Goals
1. Before creating generated files, initialize a cleanly named folder (`NimoAI_<AppName>`, e.g., `NimoAI_Tracker`) with its MVC subdirectories in both local app storage and `Documents/NimoAI/`.
2. Enforce clean **MVC folder architecture** across Static HTML/CSS/JS, React/Next.js, and Flutter projects, updating the stream parser, static preflight validator, and preview loader to handle nested module paths (`css/`, `js/models/`, `js/views/`, `js/controllers/`, `components/`).
3. Upgrade ZIP compression to wrap everything inside `<FolderName>/...` (e.g., `NimoAI_Tracker/...`), save directly to public Android `Downloads/` (`MediaStore.Downloads` on API 29+), and surface 1-tap **Download ZIP** in **Code Tab**, **App ready! Milestone Card**, and **Export & Publish**.
4. Add file-content search in **Code Tab** and JS runtime console error capture → **Fix with AI** in **Preview Tab**.

---

## Architecture & Implementation Details

### 1. Upfront `NimoAI_<Name>` Folder & Collision-Safe Naming
- **`lib/data/repositories/project_workspace.dart`**:
  - Add `documentsFolderNameFor(Project project, {List<Project> allProjects = const []})`:
    - Formats `NimoAI_<PascalCaseAppName>` (e.g., `"Habit Tracker App"` -> `NimoAI_HabitTracker` / `"tracker"` -> `NimoAI_Tracker`), stripping redundant trailing filler words only if unambiguous (`App`), falling back to `NimoAI_App`.
    - Keeps clean names without UUID noise unless another distinct `project.id` maps to the same name (`NimoAI_Tracker_2`, `_3`, or short id).
  - Add `prepareProjectScaffoldDirectory(Project project, {List<Project> allProjects = const []})`:
    - Creates local `project.rootPath` + framework MVC subdirectories upfront (`css`, `js/models`, `js/views`, `js/controllers`, `components` for web; `lib/models`, `lib/views`, `lib/controllers`, `lib/widgets` for Flutter) BEFORE streaming tokens.
    - Invokes `NativeBridge.instance.ensureDocumentsProjectDirs(...)` to create `Documents/NimoAI/NimoAI_<Name>` (and MVC subfolders) immediately on disk.
- **`android/.../MainActivity.kt` & `lib/core/services/native_bridge.dart`**:
  - Add `ensureDocumentsProjectDirs` method channel so empty MVC directories exist in `Documents/NimoAI/NimoAI_<Name>` right when a build starts.

### 2. MVC Architecture Across PromptBuilder, Stream Parser & Static Validator
- **`lib/core/ai/prompt_builder.dart`**:
  - Static HTML/CSS/JS prompt rule:
    - `index.html` (links `css/style.css` and `<script type="module" src="js/app.js">`, or defer classic scripts in order)
    - `css/style.css` (and `css/components.css` if needed)
    - `js/models/` (`*Model.js` — data & `localStorage` state)
    - `js/views/` (`*View.js` — DOM/UI rendering)
    - `js/controllers/` (`*Controller.js` — events & state orchestration)
    - `js/app.js` (bootstrap entry wiring Model, View, Controller)
    - `components/` (optional reusable partials/widgets)
    - `README.md`
  - React / Next.js: `src/models/`, `src/views/`, `src/controllers/`, `src/components/`, `src/styles/`.
  - Flutter: `lib/models/`, `lib/views/`, `lib/controllers/`, `lib/widgets/`, `lib/main.dart`, `lib/app.dart`, `pubspec.yaml`, `test/widget_test.dart`.
- **`lib/core/ai/sentinel_stream_parser.dart`**:
  - Update `_defaultPathForLanguage` fallback paths: `css` -> `css/style.css` (static web), `js`/`javascript` -> `js/app.js` (or `js/models/` / `js/views/` / `js/controllers/` when code defines model/view/controller), `dart` -> `lib/views/home_view.dart` / `lib/models/` / `lib/controllers/`.
- **`lib/core/validation/preflight_validator.dart`**:
  - Fix `_validateHtml`: match both single (`'...'`) and double (`"..."`) quotes for `src`/`href`, strip leading `./` and `/`, and ignore query/hash fragments (`?v=1`, `#top`).
  - Add JS relative `import ... from './...'` / `../...` path resolution check for ES module scripts inside `js/` so missing MVC imports fail fast in preflight before Preview loads.

### 3. ZIP Compression (`NimoAI_<Name>.zip`) + Public Downloads Save
- **`lib/data/repositories/project_workspace.dart`**:
  - Update `exportProjectZip`:
    - Wrap all archived files (including `vendor/lucide-icons.js` if referenced) inside `<NimoAI_Name>/...` root directory so unzipping creates the clean `NimoAI_Tracker/` folder.
    - Name archive `NimoAI_<Name>.zip` (stored in app `exports/` AND optionally copied to Android public `Download/`).
    - Also allow exporting from `files` map directly in case any empty/cached state is synced.
- **`android/.../MainActivity.kt` & `lib/core/services/native_bridge.dart`**:
  - Add `saveFileToDownloads` method channel using `MediaStore.Downloads` (`MediaStore.Downloads.EXTERNAL_CONTENT_URI`) on Android 10+ (and legacy `Environment.DIRECTORY_DOWNLOADS` on Android < 10) so clicking Download puts `NimoAI_<Name>.zip` straight into **Files → Downloads** without friction.
- **`WorkspaceController.downloadProjectZip()`** (`lib/state/app_providers.dart`):
  - Single reusable action returning `({String zipPath, bool savedToDownloads, String publicLocation})` + recording `BuildTargetFormat.zip` in `buildsProvider`.

### 4. Quick Download Buttons, Search Across Files & Preview Error Auto-Fix
- **`lib/ui/tabs/code_tab.dart`**:
  - Add **Download ZIP** icon button in toolbar and **Search across files** dialog/filter sheet inside the Code tab.
- **`lib/ui/widgets/milestone_card.dart` & `lib/ui/tabs/chat_tab.dart`**:
  - Add a compact **ZIP** download button on `LiveMilestoneCard` when build completes (`isComplete`).
- **`lib/ui/sheets/export_publish_sheet.dart`**:
  - Update ZIP card subtitle and handler to save straight to **Downloads** + offer **Share ZIP**.
- **`lib/ui/tabs/preview_tab.dart`**:
  - Capture `ConsoleMessageLevel.ERROR` in `onConsoleMessage` and display a floating **`JS Error • Fix with AI`** banner calling `WorkspaceController.autoFixError(...)`.

---

## Verification Plan
1. Unit tests (`test/ai_pipeline_test.dart`):
   - `documentsFolderNameFor` producing `NimoAI_Tracker`, `NimoAI_HabitTracker`, etc., plus collision suffix handling.
   - `PromptBuilder` & `SentinelStreamParser` MVC paths (`css/style.css`, `js/app.js`, `js/models/...`, `lib/views/...`).
   - `PreflightValidator` single/double quote HTML refs, `/css/style.css` leading slash, and broken relative JS ES-module `import './missing.js'`.
   - `ProjectWorkspace.exportProjectZip` root `NimoAI_<Name>/` archive structure check using `ZipDecoder`.
2. Widget tests (`test/widget_test.dart`) & build check:
   - Full `flutter test` with proxy vars cleared.
   - `.\gradlew.bat :app:compileReleaseKotlin --no-daemon` with Android Studio JBR.
