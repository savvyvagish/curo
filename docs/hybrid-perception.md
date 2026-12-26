# Hybrid guidance architecture

Curo guides only. It never invokes an Accessibility action, sets a UI attribute,
posts a mouse event, types, or runs browser automation. The overlay is unchanged.

The subsequent [latency implementation and measurements](performance-report.md)
adds conditional local plan continuation, event-driven waits, concurrent stream
startup and compact semantic payloads. It supersedes the original timing details
below: the 200 ms repeating tick is gone, and verified planned transitions can
use two fresh matching observations instead of the generic 800 ms quiet wait.

## Assessment of the previous implementation

`TaskCoordinator` captured through `ScreenCaptureService` and sent every step to
`AIClient.analyzeScreen`. `OpenAIClient` used the Responses API and strict JSON
output with normalized rectangles. `GuidancePresentation` converted them into
overlay positions. `ClickObserver` observed user input; there was no executor.
After mouse-down (mouse-up for drag), a fixed 200 ms sleep preceded the next
capture. `TaskSession` retained the original goal and previous expected effect.
The model's `previousOutcome` was recorded but did not gate progression.

There were no AX reads, AX notifications, streaming capture, or computer-state
model. Thus a response could belong to the correct task yet describe an obsolete
UI, and a quiet pre-navigation screenshot could be mistaken for an action result.

## Current implementation

1. `AccessibilityProvider` reads the active external application's focused window,
   bounded hierarchy, labels, roles, geometry, enabled/focused/selected flags,
   available action names, and AX URL when exposed. Action names are data only.
   A retained external app handles Curo's own command panel becoming frontmost.
2. `ComputerState` holds the task-local reading and completeness/busy flags. The
   engine also holds pending interaction, expected element, and guidance revision.
3. `PerceptionEngine` listens to AX and application activation events. Unsupported
   notifications are tolerated. During a pending wait, bounded 1 Hz AX refresh is
   the fallback; there is no model polling. A 200 ms timer evaluates predicates,
   not an unconditional delay before capture. After evidence of a change, 800 ms
   of quiet and no known busy indicator are required. An unchanged screen times
   out after 12 seconds instead of being sent as a successful transition.
4. `LiveScreenObserver` supplies supplementary local change detection during an
   active task, using a 320-pixel-wide, 5 fps ScreenCaptureKit stream. Curo's own
   application windows are excluded. Only a 64×40 luminance grid is retained.
   No stream frame reaches OpenAI or disk. Blank/suspended/error output is not a
   trustworthy visual observation. An optional stream never prompts for access.
5. `OpenAIClient.planUI` uses the existing Responses transport, model, credentials,
   cancellation gates, and `store:false`. It sends a bounded UI description with
   no image. `SemanticPlan` names exact snapshot-local element IDs and human
   interactions, expected effects, and optionally an expected role/name.
6. `SemanticActionResolver` rejects unknown IDs, disabled controls, and invalid or
   off-display geometry. It resolves coordinates locally only to DRAW guidance.
   Semantic drag guidance requires both anchors. It does not execute anything.
7. If the tree is inadequate or the planner explicitly requests vision, the
   existing screenshot/Responses path takes one fresh native-resolution image.
   The original vision schema and Gemini adapter remain compatible.
8. State and revision are rechecked after asynchronous work. Stale results are
   discarded, with at most two fresh replans before safe recovery. No stale
   response is displayed. Model planning receives the original goal every time.
9. `ActionVerifier` rejects unverified outcomes; an observed unexpected result
   can yield a replanned step. Exact expected-element evidence is checked locally
   when supplied. An absent element in a truncated tree is unknown, not proof of
   disappearance. Completion still needs positive evidence from the planner.
10. Cancel, pause, lock, completion, error and revalidation retire observation.
    Late callbacks carry retired lifetimes; screenshots are never restored from
    previous sessions. Recovery retains only the existing goal/history.

Typing guidance ignores focus clicks when AX observation is available and waits
for value-change events, without reading or recording the entered text. Other
mouse interactions advance on release, so dragging never captures mid-gesture.

## Permissions and privacy

Accessibility is optional under Settings → Permissions. Open the macOS
Accessibility pane using the provided button and enable the exact Curo build.
Missing trust falls back to vision. AX failures do not get reclassified as Screen
Recording denials. Screen Recording is needed for the visual fallback and local
stream; missing permission uses the existing recovery action.

UI labels, window titles, selected/focused flags, and sanitized URLs sent for
reasoning are sensitive context. Secure-field subtrees and editable field values
are omitted from AX snapshots; this is NOT screenshot redaction. URLs omit user,
password, query and fragment. Page content may still contain secrets. All context
is in memory; no raw semantic response is retained by diagnostics. Privacy text
now discloses local task-scoped observation. Existing provider retention limits
in `privacy-audit.md` still apply. No live API call is needed by the tests.

## Verification and limitations

Automated tests cover delayed transitions, animation bursts, missing/disabled
elements, failed/unverified outcomes, application/window identity, sequential
actions, typing, cancel during settling, pause/lock, late responses, real engine
replanning, and the exact text-only Responses request. Existing no-input-synthesis
tests still sweep every application source file. OS boundaries use test doubles;
they do not pretend to grant TCC permissions or emulate a real browser AX tree.

Application AX quality varies. There is no browser extension or direct DOM
bridge; browser structured information comes from AX, including AXURL where
available. Traversal is bounded (160 nodes, depth 12, 40 children per parent, a
200 ms traversal budget plus in-progress AX calls). Partial trees may require
vision. A hung AX call can briefly block the main actor up to its messaging
timeout; moving traversal to a dedicated actor is a future optimization.

Quiet time is evidence of stability, not proof that an arbitrary website finished
all future asynchronous work. Late loading with no busy indication can still
require another observation. Continuous animations can cause a safe timeout.
Small visual changes may evade the low-resolution detector. Text entry pauses
are not an explicit “finished typing” signal; without AX, a later mouse action or
manual retry is needed. Download completion cannot be independently confirmed
from arbitrary filesystem locations; Curo should guide inspection of Downloads.
No live browser/model end-to-end success is claimed by the deterministic tests.

## Manual dynamic workflow checks

The Debug test target and Release application build pass with Swift's project
concurrency/type checks enabled. The suite contains 407 tests (445 parameterized
runs), including lifecycle, privacy, recovery, request contracts, and hybrid
perception. These are automated boundary checks, not live browser acceptance.

Build and run the current Curo target in Xcode. Grant Screen Recording and,
optionally, Accessibility to this build. Open `perception-workflow.html` in your
browser and ask Curo to reach the download stage. Perform all actions yourself.

1. Click **Load dashboard**: the page remains busy for 2.5 seconds, then animates.
   Curo should wait, then guide from the dashboard rather than repeat the load.
2. Click **Show animated panel**: no next guidance during the motion.
3. Click **Open window**: observe/replan for the new active window.
4. Switch to another app while reasoning: old guidance must not appear there.
5. Ask to enter a name; click the field, then type. Focus alone must not advance.
6. Wait for **Continue** to enable: no guidance to a disabled control.
7. Click **Fail deliberately**: do not claim success or proceed to download.
8. Click **Never finish**: Curo should time out safely with retry available.
9. Continue through Dashboard → Details → Download. Check the browser's Downloads
   UI yourself; Curo must not assert a file exists merely from the click.
10. Pause or cancel during loading and during reasoning: no later request or
    guidance. Resume/retry should acquire a fresh state.
11. Disable Accessibility and repeat: vision fallback should work with Screen
    Recording enabled. Disable Screen Recording too: recover gracefully.

Inspect metadata-only `com.curo.app` logs for “Hybrid plan accepted: semantic”.
No labels, text values, screenshots, or response bodies should appear in logs.

## Implementation files

- New perception modules: `Curo/Perception/ComputerState.swift`,
  `AccessibilityProvider.swift`, `LiveScreenObserver.swift`, `PerceptionEngine.swift`.
- New semantic plan and verifier: `Curo/AI/SemanticPlan.swift`.
- Existing integration: `Curo/AI/OpenAIClient.swift`,
  `Curo/Guidance/TaskCoordinator.swift`, `TaskSession.swift`, `GuidancePresentation.swift`.
- Optional permission and privacy disclosure: `Curo/Settings/SettingsModel.swift`,
  `SettingsView.swift`, `Curo/Privacy/PrivacyCopy.swift`.
- Tests: `CuroTests/HybridPerceptionTests.swift`, `RequestDisciplineTests.swift`,
  `PrivacySecurityTests.swift`.
- Documentation: `README.md`, `docs/privacy-audit.md`, this guide, and
  `docs/perception-workflow.html` (synthetic data only).

Earlier lifecycle, branding, serialization, recovery, and privacy changes already
in the working tree are preserved; this list describes the hybrid-guidance work.

References: [Apple AX observer](https://developer.apple.com/documentation/applicationservices/1462089-axobserveraddnotification),
[ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos),
[OpenAI structured outputs](https://developers.openai.com/api/docs/guides/structured-outputs).
