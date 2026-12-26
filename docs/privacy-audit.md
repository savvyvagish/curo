# Screen-data privacy audit

Reviewed 2026-09-22. This describes the implementation, not a guarantee about operating-system memory or OpenAI account policy.

## Transmission

`ScreenCaptureService` captures the entire display under the cursor using ScreenCaptureKit. It excludes CURO's windows, omits the cursor, and requests native-resolution BGRA pixels. It does not crop sensitive apps, redact text, or select only the named control. There is no alternate capture implementation or fallback after permission refusal.

`ScreenEncoder` creates lossless PNG bytes in an in-memory `NSMutableData`, then a base64 string. No resize is applied. `OpenAIClient.makeURLRequest` embeds that string as an `input_image` data URI with `detail: auto` in a JSON POST to `https://api.openai.com/v1/responses`. The body also contains the user's goal, image geometry, CURO's fixed instructions and output schema, model/reasoning settings, and optional recent task context. The task loop sends the latest two acted-on steps: instructions, interaction types, expected effects, and whether the user acted on the target. Actual click coordinates are not included in that context.

The hybrid guidance engine reads bounded Accessibility context and observes a local low-resolution ScreenCaptureKit stream only while a task is active. Frames are reduced to local change samples, never sent as video or persisted. Structured context goes to OpenAI first; fresh screenshots are sent only when visual reasoning is needed. See [hybrid perception](hybrid-perception.md) for observation lifetimes and limitations. The debug window can explicitly capture/analyze independently and benchmark the same capture sequentially against configured providers (including Gemini). The unused `AnalysisController` has no construction sites; its capture and clients still use the same boundary services. There is no background URLSession.

An OpenAI retry reuses the same encoded image, at most once, for selected transient network/5xx failures. Every attempt is now guarded by the shared privacy state and capture generation. CURO sends a constant, content-free prompt cache key, not a user/task identifier. Response IDs are decoded transiently but are not retained or reused through `previous_response_id`, conversations, or local storage. Task UUIDs are local; their prefixes appear in operational logs but are not API payload fields.

## OpenAI storage contract

Previously CURO omitted `store`. Requests now explicitly encode `store: false`. CURO does not need retrievable server-side responses: it carries context locally. It does not enable background mode, tools, conversation storage, or file uploads.

OpenAI documents default Responses application-state retention when `store` is omitted or true. Disabling that storage does **not** disable abuse monitoring, account-level retention rules, image safety exceptions, or model prompt caching. Prompt caching remains unchanged; it can retain encrypted key/value tensors for up to 24 hours under the documented policy. CURO has not verified this user's organization's data-control configuration. It does not force an unsupported `in_memory` cache setting for its configured model.

Sources checked:
- https://developers.openai.com/api/docs/guides/your-data
- https://developers.openai.com/api/docs/guides/migrate-to-responses

## Local lifetime

| Data | Lifetime / storage |
|---|---|
| CGImage, PNG, base64, HTTP body | In memory through capture/request and possible retry; references released when asynchronous operations unwind. Cancellation cannot securely erase framework copies. |
| TaskSession goal and steps | In memory for the task; retained across failure/pause/suspension for recovery, released on cancellation/replacement/completion. Full step history is retained locally although only recent context is transmitted. |
| Terminal task state / notice | May hold screen-derived text until cleared, cancelled, or replaced; no persistence. |
| Guidance presentation | Screen-derived text and geometry, no screenshot; formerly retained in hidden hosting views, now detached on dismissal. |
| Debug preview / parsed result / benchmark | Explicitly visible while inspecting; now cancelled and cleared on window close, pause, or screen unavailability. Cancel/release prevents late results repopulating them. |
| Provider diagnostic JSON | Previously retained full screen prose for the memoized client's lifetime in Debug. Now only allowlisted keys, known enum values, redacted strings, and numeric structure are retained. Release does not retain these diagnostics. |
| Metrics | Bounded request timing/token records and aggregate interaction counts in memory. Unknown interaction text is now redacted. |
| Files / caches | No screenshot/context temp files, database, or task persistence. AI sessions are ephemeral with cache, cookie, and credential stores disabled. Startup purges known legacy URL cache files. Settings/onboarding preferences and API credentials are separate existing persistence. |

There is no disk-based session restoration. Revalidation retains the existing goal/history and obtains a fresh screenshot. It does not reuse a saved screenshot.

## Concrete fixes

- Explicit `store: false` in the Responses wire model, tested on actual serialized requests.
- The composition root shares `PauseController` with capture, task loop, and both memoized providers. It now checks screen availability as well as user pause.
- Pause/lock invalidates a generation token, cancels registered request work, prevents retries and queued sends, and rejects late results even after resume. Real captures carry the token locally; it is never sent.
- Capture checks access before permission prompting and after each asynchronous capture boundary. Permission checks remain mandatory; no alternate capture fallback was added.
- Independent lock, system sleep, display sleep, and inactive-session reasons prevent a wake event from prematurely reopening access. Initial session state is sampled at monitor startup.
- Debug analysis/capture tasks are owned synchronously, so closing their view cancels even queued work. Debug previews, parsed results, goals and benchmark results are cleared at privacy boundaries. Benchmark exports redact goal/instruction/label text.
- Hidden guidance views release their presentations.
- Arbitrary model interaction values and goal/target/completion text are no longer submitted to logs, even with a private annotation. Capture errors log a fixed message. Operational sizes, timing, status, geometry, and aggregate counts remain.
- Privacy copy now distinguishes CURO's local storage from OpenAI's policies and acknowledges that already-sent data cannot be recalled.

## Verification boundary and limitations

Tests use synthetic images, URLProtocol transport interception, controlled async continuations, and an injected permission-result closure. They exercise actual encoding/provider retries and task-to-UI flow without capturing personal screens or transmitting to a live provider. Source checks cover image persistence, sensitive logging, cache configuration, and the no-control principle. These checks do not prove absence of OS-level swap, crash dumps, screenshots taken by other apps, or framework buffers.

Actual TCC dialogs, grant/revocation behavior, ScreenCaptureKit cancellation timing, lock notification delivery, and visible NSWindow teardown require manual macOS verification. Permission injection tests the gate, not a simulated TCC database. A granted preflight does not promise capture will succeed.

Screen lock observation and the initial lock dictionary key are undocumented macOS behavior and therefore best-effort. Public workspace sleep/wake/session notifications remain supported. Tests prove policy for delivered events, not that macOS delivers every event. Requests already accepted by the network/provider cannot be recalled; cancelling the local URLSession task is best-effort. A capture already executing inside macOS may finish, but its invalidated result is rejected. No secure-memory-erasure guarantee is made.

User pause is in memory and resets on relaunch. CURO has no persisted tasks to resume on relaunch. The existing recovery UX deliberately preserves task text while paused or blocked. Debug tools intentionally expose a preview and parsed guidance when explicitly opened; closing, pause and lock now clear them. User-copied debug text and provider-side retained data are outside CURO's local lifetime control.

## Files changed for this audit

- Request/privacy enforcement: `Curo/Privacy/PauseController.swift`, `Curo/Privacy/SystemStateMonitor.swift`, `Curo/Screen/ScreenCaptureService.swift`, `Curo/Screen/CapturedScreen.swift`, `Curo/AI/AIProviderStore.swift`, `Curo/AI/OpenAIClient.swift`, `Curo/AI/GeminiClient.swift`, `Curo/AI/OpenAIWireModels.swift`, `Curo/Guidance/TaskCoordinator.swift`, `Curo/App/AppDelegate.swift`.
- Data lifetime and diagnostics: `Curo/AI/AIDiagnostics.swift`, `Curo/App/AppState.swift`, `Curo/Guidance/GuidanceSession.swift`, `Curo/Guidance/GuidanceOverlayController.swift`, `Curo/Debug/ScreenDiagnosticsModel.swift`, `Curo/Debug/ScreenDiagnosticsView.swift`, `Curo/Debug/ProviderDiagnosticsView.swift`, `Curo/Debug/DiagnosticsWindowController.swift`, `Curo/Debug/BenchmarkRunner.swift`, `Curo/Debug/InteractionMetrics.swift`.
- Accurate privacy descriptions: `Curo/Privacy/PrivacyCopy.swift`, `README.md`, this audit.
- Tests: new `CuroTests/PrivacyBoundaryTests.swift`; updated `CuroTests/PrivacySecurityTests.swift`, `CuroTests/RequestDisciplineTests.swift`, and `CuroTests/TaskLifecycleTests.swift`.

Earlier lifecycle, enum, and failure-recovery changes in the working tree are preserved and are not attributed to this audit.
