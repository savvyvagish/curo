# Guidance latency: measurements and implementation

Measured September 23, 2026, on this MacBook Air, Debug test host, Xcode beta/macOS 27.
Curo remains guidance-only. It never executes clicks, typing, AX actions, or shortcuts.

**Live follow-up:** the [Spotify test](spotify-live-test.md) failed: first guidance
took 22.43 seconds, unsolicited reanalysis followed, and the task blocked after
167.28 seconds with only one guidance step. This real result supersedes any
expectation that the synthetic fast-path numbers predict Spotify performance.

## Before and after

The same four-stage synthetic portal was run through the production PerceptionEngine
before changing production code, then after optimization. AX/stream inputs and the
instant planner are test doubles. The waits, state verification, plan selection,
cancellation boundaries and semantic target resolution are production code. Human
time, browser load time, actual AX IPC and network latency are **excluded**.

| Measured quantity | Before | After (isolated sample) |
|---|---:|---:|
| Four guidance turns, total local time | 5,039 ms | 959 ms |
| First guidance | 829 ms | 802 ms |
| Follow-up mean | 1,403 ms | 52.4 ms |
| Follow-up p50 | 1,403 ms | 52.3 ms |
| Follow-up p95, nearest rank | 1,404 ms | 53.0 ms |
| Planner invocations | 4 | 1 |
| Screenshots | 0 | 0 |
| AX snapshot reads | 9 | 11 |
| Retries in this fixture | 0 | 0 |

Only three follow-ups are represented: these percentiles are descriptive, not a
production latency distribution. Extra AX reads deliberately confirm fresh geometry.
The fixture supplies three valid continuations; **real model call counts depend on
how many usable continuations it returns and whether reality matches them**.
This is not a live-browser end-to-end benchmark or a measured completed user task.

Separate actual Responses requests used only this synthetic UI and the configured
key, with the existing model (`gpt-5.6-luna`), low reasoning and `store:false`:

| Request sample | End-to-end | Server processing header | Input/output tokens |
|---|---:|---:|---:|
| Original single-step contract | 2,714 ms | 1,837 ms | 599 / 91 |
| Plan-ahead contract | 3,088 ms | 2,411 ms | 824 / 108 |
| Plan-ahead repeat | 12,263 ms | 11,474 ms | 824 / 243 |

The repeated request returned one usable continuation, not three. No individual
request speedup is claimed. These calls show variability, and a longer plan can
increase first-response latency. The final prompt additionally encourages all
known next steps; those live numbers predate that final wording adjustment.
Server processing is not a measurement of reasoning alone: inference, token
generation, queuing and transport cannot be fully separated by these observations.
No actual screenshot or personal UI was sent for these measurements.

An actual in-memory PNG/JSON microbenchmark (20 repetitions, synthetic tiled
2560×1600 image) measured PNG+base64 encoding at 17.54 ms mean, 17.51 ms p50,
18.42 ms p95; semantic request JSON serialization at 0.057 ms mean. Plan fixture
construction + serialization + decoding together averaged 0.033 ms; that last
number is **not** an isolated network-response decoding measurement.

Native ScreenCaptureKit capture/startup, real browser AX acquisition/processing,
overlay rendering, and human interaction duration were not measured by the fixture.
They are instrumented for on-device follow-up rather than assigned guessed values.
There is no app action-execution timing because Curo does not execute user actions.

## Bottlenecks found

- Every turn previously required a planner call, even for a known next step.
- A generic 800 ms quiet requirement plus timer scheduling/duplicate wait entry
  cost about 1.4 seconds per follow-up in the baseline with an instantaneous model.
- Stream startup was awaited even when AX was enough to answer.
- Visual callbacks invalidated the AX snapshot at frame cadence during motion.
- AX acquisition performed separate synchronous calls for common attributes.
- The semantic prompt sent pixel geometry and action lists that local resolution
  already owned. Recent history was already bounded and was left bounded.

## What changed

1. The strict semantic response can provide up to three conditional human steps.
   A task-local cache retains them for at most 120 seconds. No extra speculative
   network call is sent: preparing future steps shares the initial request.
2. Local advancement requires a newly satisfied expected predicate, the same
   application/process, exact planned window/URL scope, a complete non-busy AX
   snapshot, one unique enabled target, high plan confidence, valid geometry and
   a verified transition. Old IDs/coordinates are never replayed. Cached steps
   cannot declare completion. Unexpected evidence returns to AI reasoning.
3. AX events wake the wait immediately. A known transition uses two consistent
   fresh readings at least 50 ms apart; generic/typing paths retain the 800 ms
   quiet safeguard. Unsupported notifications retain a bounded 1 Hz fallback
   and a 12-second timeout. Re-entering analysis does not repeat a completed wait.
4. ScreenCaptureKit starts concurrently with semantic stabilization. Pixel motion
   is coalesced; it does not force a full AX traversal for every video frame.
5. Common AX attributes are fetched in a batch per node. Secure fields are rejected
   before batching; editable values are never requested. The current snapshot is
   reused within a validated revision. Tree walks remain bounded and are refreshed
   for meaningful events or fallback checks. This is not a persistent AX-handle cache.
6. Text-only UI payloads omit pixel bounds and action lists. Plan/schema overhead
   can make small requests larger (the measured one-element request grew from
   3,404 to 4,729 bytes). Full-resolution PNG fallback is preserved because reducing
   tiny-control legibility was not justified by the measurements.
7. A separate observation lifetime rejects old async results even if a replacement
   task observes identical UI. Pause, lock, cancellation, revalidation, app/display
   changes and terminal states retire plans and observation.

Known targets, bounds resolution, change detection, expected-state verification,
and conditional next-guidance selection now run locally. Unknown UI, unsupported
or ambiguous targets, failed transitions, exhausted plans, vision, and completion
still require the model. Existing goal/history remains in memory; no server-side
conversation storage, new provider, persistent screenshots, or dependencies were added.

## Telemetry and reproduction

`LatencyMetrics` keeps bounded numeric samples in memory (256 recent samples per
stage for percentiles, lifetime counts/means). Stages overlap: do not add them.
AX IPC telemetry covers individual attribute and batch calls; total AX read time
also includes children/actions, traversal and processing. Network includes actual
attempts; retries and local fast-path counts are separately visible.

Run the synthetic benchmark:

```sh
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild \
  -project Curo.xcodeproj -scheme Curo -configuration Debug \
  -derivedDataPath ./build CODE_SIGN_IDENTITY=- \
  -only-testing:CuroTests/LatencyWorkflowTests test
```

It writes only synthetic numeric reports/request data under `/private/tmp/curo-latency-*`
and `/private/tmp/curo-payload-profile.json`. It does not contact OpenAI. Actual API
samples above were a separate explicit engineering probe, not part of unit tests.
Saved measurements are in `performance-measurements.json`.

To profile a real task, quit Curo first and launch the installed signed executable:

```sh
CURO_PROFILE_LATENCY=1 /Applications/Curo.app/Contents/MacOS/Curo
```

In another terminal:

```sh
log stream --level info --predicate 'subsystem == "com.curo.app" AND eventMessage BEGINSWITH "Latency "'
```

No labels, goals, screenshots, response bodies or credentials enter this telemetry.
`taskLifetime` records completed task wall time, including human input and pauses.
Use [the dynamic browser fixture](perception-workflow.html) for delayed navigation,
animation, disabled controls, new windows, text entry, failures and sequential steps.
Test pause/cancel during reasoning and loading; no cached guidance should return.
Enable both AX and Screen Recording for the exact signed installation. A Debug
ad-hoc test host is a separate permission identity; never reset TCC for benchmarking.

## Files and validation

- New: `Curo/Perception/GuidancePlanCache.swift`, `LatencyMetrics.swift`.
- Updated: `PerceptionEngine.swift`, `AccessibilityProvider.swift`, `ComputerState.swift`,
  `Curo/AI/SemanticPlan.swift`, `OpenAIClient.swift`, `Curo/Guidance/TaskCoordinator.swift`.
- Tests: new `GuidancePlanCacheTests.swift`, `LatencyWorkflowTests.swift`; extended
  `HybridPerceptionTests.swift` for late responses across observation lifetimes.
- Documentation: this report, numeric measurements, hybrid guide and README.

Full tests cover old lifecycle/privacy/no-control contracts plus conditional
resolution, ambiguity, disabled/busy/partial states, scope changes, expiry,
confidence, pre-existing evidence, fresh-coordinate resolution, and stale responses.
Debug test compilation and Release builds include Swift type/concurrency checks.
Final full-suite result: 415 tests passed, 460 runs including parameterized cases;
zero failures or skips. Release build and signature verification passed. The
optimized release was installed and launched from `/Applications/Curo.app` with
the existing stable certificate; preferences and permissions were not reset.

Remaining limits: AX may be incomplete or slow; synchronous OS IPC still runs on
the main actor. No browser network-idle/DOM bridge is available. Two matching reads
cannot predict future delayed loading. Animations can postpone guidance. First-turn
and fallback model latency remains seconds and variable. The local fast path is
conditional, not a guarantee of sub-100 ms performance for every application.

Official reference: [OpenAI latency optimization](https://developers.openai.com/api/docs/guides/latency-optimization)
supports reducing round trips and parallelizing independent work; it does not
guarantee a model response latency.
