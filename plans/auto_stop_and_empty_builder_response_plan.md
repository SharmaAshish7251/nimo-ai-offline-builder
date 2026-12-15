# Plan: Fix Automatic False "Stopped by user", Premature Thermal Abort, Fake `README.md`, and Blank Retry Bubbles

## Verified Root Causes

1. **Silent `ThermalGuard` abort masquerading as `"Stopped by user"` (`InferenceService.kt`)**
   - `registerThermalGuard()` (`android/app/src/main/kotlin/com/example/nimo_ai/service/InferenceService.kt:403-416`) stops generation whenever `PowerManager` reports `status >= PowerManager.THERMAL_STATUS_SEVERE` (which is frequently active during CPU GGUF inference like Qwen 2.5 or while warm/charging).
   - It sets `stopFlag.set(true)` and calls `LlamaBridge.requestStop()` without recording any reason or error string, so `runGenerationJob()` (`L184-L208`) emits `done = true, stopped = true, error = null`.
   - `lib/ui/tabs/chat_tab.dart:1274-1276` maps **every** `MessageStatus.stopped` to `'Stopped by user'`, misreporting automatic thermal/loop/system stops as user cancellations.
   - Secondary lifecycle/concurrency issue in `InferenceService.kt:223-229`: `finally` clears `isRunning = false` and `activeSessionId = null` and calls `stopSelf()` unconditionally, without checking whether `activeSessionId == sessionId`.

2. **Fake `Wrote README.md` & unread `Code •`/`Preview •` dots on 0-token stops (`app_providers.dart`)**
   - `_completeStream()` (`lib/state/app_providers.dart:2182-2188`) unconditionally synthesizes `README.md` (`_buildReadme`) and adds `'README.md'` to `writtenFiles` whenever `existingReadme.length < 80` — even when `isStopped == true` and 0 model tokens / 0 code files were generated.
   - This triggers `hasUnreadCode` and `hasUnreadPreview` (`L2276-L2277`), showing `Wrote README.md` and `Stopped by user` side by side on a `115ms` 0-token abort.

3. **Blank Retry bubbles on 0-token runs (`app_providers.dart` & `chat_tab.dart`)**
   - Once `README.md` already exists (`>= 80` chars from the prior attempt), a subsequent 0-token stop or immediate EOG (`nimo_llama_jni.cpp:345` or `L373` at `i == 0`) leaves `writtenFiles` empty (`[]`) and `content` as `""`.
   - `chat_tab.dart:1046-1047` hides `LiveMilestoneCard` when `writtenFiles.isEmpty` (`showMilestone == false`), and `app_providers.dart:2226-2236` only replaces `onlyEmptyFence`, leaving `content == ""` — producing an empty bubble with only `<time> • Retry`.

---

## Implementation Plan

### Step 1: Raise Thermal Threshold & Propagate Explicit Stop Reasons (Kotlin)
File: `android/app/src/main/kotlin/com/example/nimo_ai/service/InferenceService.kt`
1. Add `@Volatile private var stopReasonError: String? = null` alongside `stopFlag` (cleared on `ACTION_START_GEN` and at the top of `runGenerationJob()`).
2. In `registerThermalGuard()`:
   - Raise the hard-stop threshold from `PowerManager.THERMAL_STATUS_SEVERE` to `PowerManager.THERMAL_STATUS_CRITICAL` (log a `NativeLogBridge.w` warning at `THERMAL_STATUS_SEVERE`, but allow generation to continue with Android's built-in CPU scaling instead of killing `115ms` into a request).
   - When `status >= PowerManager.THERMAL_STATUS_CRITICAL && isRunning`, set:
     `stopReasonError = "Paused automatically: device temperature reached critical level. Let the device cool briefly and tap Retry."`
     before setting `stopFlag.set(true)` and `LlamaBridge.requestStop(activeSessionId)`.
3. In `onTimeout(startId, fgsType)`:
   - Set `stopReasonError = "Background execution time limit reached. Open Nimo AI and tap Retry to continue."` and ensure the active `sessionId` receives a journaled & emitted `done = true, stopped = true, error = stopReasonError` event before `stopSelf()`.
4. In `runGenerationJob()`:
   - Combine native errors (`!ok && !stopped`) with `stopReasonError`:
     - Manual user cancellation (`ACTION_STOP_GEN` / `stopGeneration()`): `stopped = true, error = null`.
     - System abort (thermal critical / FGS timeout): `stopped = true, error = stopReasonError`.
   - Guard the `finally` cleanup block with `if (activeSessionId == sessionId)` before resetting `isRunning = false`, `activeSessionId = null`, releasing the wake lock, and calling `stopSelf()`.

### Step 2: Distinguish User Stops from Loop-Detector & System Stops (Dart)
File: `lib/state/app_providers.dart`
1. Add a boolean `_stoppedByLoopDetector = false` on `WorkspaceController` (reset in `sendPrompt()` and `_recoverSessionFromJournal()`).
2. Inside `_onTokenEvent()` (`L1964-L1966`), set `_stoppedByLoopDetector = true` right before calling `stopGeneration()` on loop detection.
3. Inside `_completeStream()` (`L2048-L2304`):
   - Resolve `effectiveError`: use `error`, or if `_stoppedByLoopDetector` set `'Generation paused automatically: repetitive output loop detected.'`.
   - Set `final status`:
     - `effectiveError != null` -> `MessageStatus.error`
     - `else if (isStopped)` -> `MessageStatus.stopped`
     - `else if (_tokenCounter == 0 && writtenFiles.isEmpty && (assistantMessage?.content.trim().isEmpty ?? true))` -> `MessageStatus.error` (never mark an empty 0-token response as `complete` silently).

### Step 3: Guard Synthetic `README.md` & Workspace Writes Against Empty/Stopped Runs
File: `lib/state/app_providers.dart`
1. In the Builder branch of `_completeStream()` (`L2136-L2297`):
   - Track `final hasGeneratedAppOutput = writtenFiles.isNotEmpty;` (after `recoverCodeFences` check).
   - Only run synthetic `pubspec.yaml` / `analysis_options.yaml` / `README.md` creation (`L2166-L2188`), file writes to disk (`L2196-L2204`), `Documents/NimoAI` sync (`L2206-L2210`), and preflight validation (`L2213-L2218`) when `hasGeneratedAppOutput == true` (or `!isStopped && effectiveError == null && workingFiles.isNotEmpty`).
   - Specifically, when `isStopped || effectiveError != null` and **0 code files** were generated (`writtenFiles.isEmpty`), do **not** generate `README.md`, do **not** add `'README.md'` to `writtenFiles`, and do **not** flip `hasUnreadCode`, `hasUnreadPreview`, or `previewVersion + 1`.

### Step 4: Eliminate Blank Bubbles & False `"Stopped by user"` UI Labels
Files: `lib/state/app_providers.dart`, `lib/ui/tabs/chat_tab.dart`
1. In `app_providers.dart` (`_completeStream`, both Chat and Builder branches):
   - When `m.content.trim().isEmpty` and `writtenFiles.isEmpty`:
     - If `effectiveError != null`: set `content` to `effectiveError`.
     - Else if `isStopped`: keep milestone-only display if Builder has written files, or set `'Generation stopped before any files were created. Tap Retry to run again.'` if `writtenFiles.isEmpty`.
     - Else (`_tokenCounter == 0`): set `'No response was generated by the model (0 tokens). Tap Retry or try another model.'`.
2. In `lib/ui/tabs/chat_tab.dart`:
   - Keep `LiveMilestoneCard` visible whenever `showMilestone || message.status == MessageStatus.stopped` (`L1046-L1047`) if desired for partial builds, and ensure `_buildMilestoneSteps()` only adds `'Stopped by user'` when `message.status == MessageStatus.stopped` (which after Step 2 only occurs on genuine user cancellation, never thermal/loop/empty failures).

### Step 5: Diagnostics & Verification
1. Check `nimo_llama_jni.cpp` (`L318-L322`, `L371-L398`) and `LlamaBridge.kt` to ensure a `0`-token EOG return or prefill truncation logs a clear warning in `NativeLogBridge` (`"nativeGenerate finished with 0 emitted tokens"`), without changing C++ behavior unnecessarily.
2. Add/update unit tests in `test/ai_pipeline_test.dart` (or a dedicated test helper for `_completeStream` / Builder empty-stop handling) verifying:
   - Stopped Builder run with 0 generated files does **not** fabricate `README.md` or turn on unread Code/Preview dots.
   - Stopped/empty 0-token run with `error` or empty output always produces a visible non-blank notice and appropriate `MessageStatus`.
3. Run:
   - `flutter analyze`
   - `flutter test`
   - Android Gradle Kotlin compile check (`./android/gradlew :app:compileDebugKotlin` or `:app:compileReleaseKotlin`).
