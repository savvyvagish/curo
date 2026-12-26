# Curo technical notes

An AI-powered visual guide for using a computer.

Curo watches what you are trying to do, points you toward the next relevant UI
element, and explains what to click — then waits while **you** perform the action.

**Curo guides. The user acts.** Curo never clicks, never types, never moves your
cursor, and never drives your applications. That boundary is a product principle,
not a temporary limitation.

## Overview

What exists today:

- A menu-bar-only utility (no Dock icon) that stays resident in the background.
- A global shortcut (⌥.) that toggles the Curo overlay from any application.
- A Spotlight-style input overlay that takes keyboard focus immediately.
- Return submits locally, Escape dismisses, and the previously active app is restored.
- Display discovery, screen capture via ScreenCaptureKit, and a coordinate
  mapping layer (see below).

## Screen perception

`Curo/Screen` is the perception layer. It returns models, never views, so a later
vision phase can consume it without dragging UI along.

| Type | Responsibility |
| --- | --- |
| `DisplayManager` | Discovers displays and finds the one under the pointer. Uses `NSScreen` + `CGDisplayBounds` only, so it needs **no permission**. |
| `ScreenCaptureService` | Captures a display via ScreenCaptureKit at native pixel resolution. |
| `DisplayInfo` | One display's id, bounds, scale factor and global origin. |
| `CapturedScreen` | An image plus the geometry needed to interpret it. |
| `CoordinateMapper` | Converts points between the four coordinate spaces. |

### Coordinate spaces

Four spaces, kept explicitly distinct because conflating any two produces
guidance that points at the wrong place — often only on a second display:

1. **Image pixels** — top-left origin, Y down. A 2× display yields an image twice
   the display's point size.
2. **Display-local points** — top-left origin of *that* display, Y down.
3. **Global CoreGraphics points** — top-left of the *primary* display, Y down.
   What `CGDisplayBounds` and ScreenCaptureKit report. Origins may be negative.
4. **Global AppKit points** — bottom-left of the primary display, **Y up**. What
   `NSScreen.frame`, `NSEvent.mouseLocation` and window positioning use.

Scale is always derived from the image that actually arrived, never from the
display's advertised scale factor, so a resized capture cannot silently corrupt
the mapping.

### Privacy

Captures exist in memory only, for as long as one request needs them. Nothing is
written to disk and nothing derived from pixels is logged — the `screen` category
records geometry, timings and permission state only.

Screenshots **are** sent to OpenAI: that is how Curo reads a screen, and it is
stated plainly everywhere the user can see it. This section previously read
"nothing is written to disk, uploaded, or logged", which was written before the
AI layer existed and had quietly become false.

### Data retention policy

| Data | Where it lives | How long |
|---|---|---|
| Screen images | memory | request/retry lifetime; explicit debug preview until released, closed, paused or locked; no image files |
| Encoded request body | memory | in flight |
| Diagnostic response JSON | redacted structure in memory, **`#if DEBUG` only** | until replaced or process exit; no retained screen prose |
| Task context (goal, step text) | memory, `TaskSession` | retained across pause/failure for recovery; released on cancellation, replacement or completion |
| API key | `~/.config/curo/<provider>-api-key`, mode `0600` | until removed; never readable by the UI |
| Logs | unified log | geometry, timings and operational state; no goal/target/completion text, keys or pixels |
| Analytics | — | none, and none is planned |

OpenAI requests explicitly use `store: false`. This disables retrievable response
storage, not abuse monitoring or prompt-cache retention. Data already transmitted
cannot be recalled. See the [complete privacy audit](privacy-audit.md) for
request contents, local lifetimes, test boundaries and macOS limitations.

Two rules that are easy to break by accident:

- **Never use `URLSession.shared` for a provider.** Its default on-disk cache
  wrote whole OpenAI replies — screen summaries included — into
  `~/Library/Caches/`, where they survived quit and relaunch. `AIURLSession`
  exists to prevent that, and a test asserts no client defaults to `.shared`.
- **Verify on the filesystem, not only in the source.** The cache leak above was
  invisible to every code-level check, because Curo never wrote the file —
  Foundation did. Run the app, then look at `~/Library/Caches/<bundle id>` and
  `lsof` before shipping.

### Pausing

The shared `PauseController` gates capture before permission prompting and gates
both providers before transmission, including retries and debug requests. Pause
or screen unavailability cancels active request work and invalidates queued
screenshots, even after resume. Already-started OS capture/network work may take
time to unwind; its late results cannot resume the task.

### Permission

ScreenCaptureKit requires **Screen Recording** permission. Curo never asks at
launch: display geometry is available without it, and the prompt is triggered
only by an actual capture attempt. macOS shows that prompt once per app, so after
a denial Curo directs the user to System Settings rather than silently failing.

## Tests

```bash
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer \
  xcodebuild test -project Curo.xcodeproj -scheme Curo \
  -configuration Debug -derivedDataPath ./build -destination 'platform=macOS'
```

`CuroTests` covers the coordinate and geometry logic against hand-built display
configurations — Retina and non-Retina, fractional scales, negative origins, and
displays stacked vertically or horizontally — so arrangements the development Mac
does not physically have are still covered.

## Debug tools

Debug builds add **Screen Diagnostics…** to the menu bar: display geometry,
cursor position, live capture, and a coordinate round-trip table. All of
`Curo/Debug` is wrapped in `#if DEBUG` and absent from release builds.

## Requirements

- macOS 27.0 or later
- Xcode 27.0 or later

## Building

`xcode-select` on this machine points at the Command Line Tools, so builds pass
`DEVELOPER_DIR` explicitly rather than requiring `sudo xcode-select`:

```bash
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer \
  xcodebuild -project Curo.xcodeproj -scheme Curo \
  -configuration Debug -derivedDataPath ./build build

open ./build/Build/Products/Debug/Curo.app
```

### Code signing

Run this once per machine before the first build:

```bash
./Scripts/setup-signing.sh
```

It creates a self-signed **"Curo Local Release"** certificate in a dedicated
keychain. No Apple Developer account is needed.

This is not cosmetic. Curo previously signed ad-hoc (`CODE_SIGN_IDENTITY = "-"`),
and macOS identifies an app to TCC — the privacy system behind Screen Recording
— by its code signature. An ad-hoc build gets a **new cdhash on every rebuild**,
so every compile produced what macOS considered a different app, and the Screen
Recording grant had to be re-approved after each one.

With a fixed certificate the designated requirement becomes

```
identifier "com.curo.app" and certificate root = H"<local certificate hash>"
```

which contains no hash of the binary, so recompiling cannot invalidate it. Grant
Screen Recording once and it persists.

To undo:

```bash
security delete-keychain ~/Library/Keychains/curo-release-signing.keychain-db
# then set CODE_SIGN_IDENTITY back to "-" in project.pbxproj
```

Curo has no Dock icon, so quit it from the menu bar or with `pkill -x Curo`.

## Hybrid guidance

The guidance engine now uses Accessibility first, local change detection while a
task is active, and OpenAI vision when needed. Curo still only guides; it never
clicks or types. See [hybrid perception and testing](hybrid-perception.md)
for architecture, permissions, limitations, and a local dynamic browser fixture.
Known, verified next steps can now advance locally from a short conditional plan.
See [latency measurements and profiling](performance-report.md) for the
before/after benchmark, safety checks, and remaining model-latency limits.

## App icon and logo

The official Logo Composer document at `curo logos/curo doc logo.icon` is the
app-icon source. Xcode compiles it into Curo's Finder, Launchpad, and Dock icon,
including its native material and appearance behavior. The original document is
referenced read-only and remains editable in Icon Composer.

The official PNG exports in `curo logos/curo logo exports` are also read-only
sources. Default and Dark supply the appearance-aware `CuroMark` used by
onboarding, Settings → About, and the menu bar. The full-resolution mark avoids
upscaling the previous 22px asset. The menu bar renders the full-colour tile,
not its solid alpha silhouette.
Default is the light appearance: there is no separate Light export. Clear and
tinted PNGs remain untouched but unused because the current UI has no such mode.

## Watching logs

Curo logs through `os.Logger` under the `com.curo.app` subsystem:

```bash
log stream --predicate 'subsystem BEGINSWITH "com.curo"' --level info
```

Categories: `app`, `hotkey`, `overlay`, `statusitem`, `state`.

## Known limitation: shortcut conflicts

Curo binds ⌥. through `RegisterEventHotKey`, which succeeds even when something
else already holds that combination. macOS exposes no way to ask who owns a
shortcut, so a clash cannot be detected — both handlers simply respond.

No macOS default binds ⌥., so it is free of the system conflict that ⌥⌘Space
carries ("Show Finder search window"). It does shadow the "≥" character that
⌥. otherwise types on a US layout, for as long as Curo is running.

Verified behaviour: registering the same combination from a second process while
Curo is running returns `OSStatus 0`. `eventHotKeyExistsErr` (-9878) comes back
only when the *same* process registers a combination twice.

Until Phase 1 makes the shortcut configurable, the workarounds are to disable the
conflicting system or application shortcut, or to change Curo's preferred
shortcut in `HotkeyManager.Shortcut`. The menu bar item always shows the binding
Curo actually holds.

## Architecture

```
Curo/
├── App/         Application lifecycle and global state
├── Models/      Data structures shared between layers
├── Windows/     AppKit window behaviour and overlay management
├── Services/    System integrations (hotkeys today; capture and AI later)
├── UI/          SwiftUI views, presentation logic, design tokens
└── Utilities/   Small reusable helpers
```

The layers stay decoupled: `AppState` contains no AppKit, views never manage
windows, and `HotkeyManager` knows nothing about overlays. `AppDelegate` is the
single composition root that wires them together.

`Curo.xcodeproj` uses a filesystem-synchronized group, so new Swift files added
anywhere under `Curo/` join the target automatically — the project file does not
need editing.

The target builds in Swift 6 language mode with
`SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Everything is main-actor isolated
unless it says otherwise, which is why UI types carry no `@MainActor`
annotations; the few genuinely non-isolated places — `Log`, and the Carbon hot
key callback — are marked `nonisolated` explicitly.

## AI providers

Curo supports two vision providers behind one `AIClient` abstraction. Only the
provider you intend to use needs a key.

| | Gemini | OpenAI |
| --- | --- | --- |
| API | Interactions `POST /v1beta/interactions` | Responses `POST /v1/responses` |
| Default model | `gemini-3.7-flash` | `gpt-5.6-luna` |
| Auth header | `x-goog-api-key` | `Authorization: Bearer` |
| Structured output | `response_format.schema` | `text.format`, `strict: true` |
| Request limit | 20 MB | 512 MB |
| Env key | `GEMINI_API_KEY` | `OPENAI_API_KEY` |
| Env model | `CURO_GEMINI_MODEL` | `CURO_OPENAI_MODEL` |
| Key file | `~/.config/curo/gemini-api-key` | `~/.config/curo/openai-api-key` |

Both are their providers' current recommended APIs: Gemini's `generateContent`
and OpenAI's Chat Completions are each documented as legacy or superseded.
Requests are plain JSON over `URLSession`, so there is no SDK dependency.

```bash
mkdir -p ~/.config/curo
printf '%s' "your-key" > ~/.config/curo/gemini-api-key   # and/or openai-api-key
chmod 600 ~/.config/curo/*-api-key
```

Keys come from [aistudio.google.com/apikey](https://aistudio.google.com/apikey)
and [platform.openai.com](https://platform.openai.com/api-keys). The environment
variables work from Xcode and a terminal.

The **file** is what matters for the real app: a menu bar app launched by Finder
is started by **launchd, not your shell**, so it inherits none of your exported
variables — the environment variable alone would work under Xcode and
mysteriously fail for the real app.

Keys are never hardcoded, logged, shown in a view, or included in an error
message. Only presence and source are ever reported.

`CURO_CONFIDENCE_THRESHOLD` (default `0.6`) sets the point below which an answer
is shown as uncertain rather than as direction.

### Model choices

**`gpt-5.6-luna`** is the OpenAI default because it is the cost-optimised tier
that still supports image input and structured outputs — the tier-comparable
counterpart to Gemini's Flash model, which makes the benchmark a fair comparison
rather than a price-bracket mismatch. `CURO_OPENAI_MODEL` switches to
`gpt-5.6-terra` or `gpt-5.6-sol` when more capability is worth the cost.

**Image detail** is `auto`, which resolves to `original` on GPT-5.6 and preserves
the screenshot's dimensions. OpenAI documents this as the setting that excels at
small-object detection — exactly what locating a toolbar button needs. `low`
would downscale to 512×512 and cost less, but a cheaper request that points at
the wrong control is worth nothing.

### Benchmark

Debug builds include a benchmark in **Screen Diagnostics…**: one capture is
shared by both providers, so no difference in the answers can be blamed on the
screen. Ten tasks span Gmail, browsers, System Settings, Finder and VS Code, and
two are traps — a control that is not on screen, and a request for something that
does not exist. Expected answers are recorded before any provider runs.

No winner is computed. Whether a box actually surrounds the intended control is a
judgement only a person can make, so grading happens through the verdict pickers.

Cost safety: one run is one capture and at most two requests. No loops, no
retries, no background calls; unconfigured providers are skipped rather than
attempted.

### Production note

A distributed macOS app **cannot** keep an API key secret from a determined
user. The developer-supplied keys here are acceptable for local development
only. Everything above `AIClient` depends on that protocol rather than on any
vendor, so a server-side proxy holding the credential can be introduced by
conforming one new type — no change to the UI or the screen layer.

### Coordinate chain

Curo has **one internal contract**: `normalizedBounds`, a `CGRect` with all
components 0–1, x-first, origin top-left, Y downward. Each provider normalises
into it **inside its own adapter**, so no vendor convention reaches shared code.

The two native formats genuinely differ. Gemini emits `[ymin, xmin, ymax, xmax]`
as integers 0–1000 — Y first, and not 0–1 — which Curo requests because it is
what that model is trained to produce. OpenAI has no trained box convention, so
its schema asks for Curo's contract directly as x/y/width/height fractions;
there, the schema *is* the specification.

```
Gemini box_2d                    OpenAI x/y/width/height
0…1000, Y first                  0…1 fractions
      ↓ GeminiTargetDecoder            ↓ OpenAITargetDecoder
      └──────────────┬──────────────────┘
                     ↓
normalizedBounds   CGRect 0…1, x-first, top-left origin
      ↓ × image pixel size
model image pixels
      ↓ ImageTransform  (identity while captures are unresized)
screenshot pixels
      ↓ CoordinateMapper  (Phase 1)
global display coordinates
```

Phase 2 stops after normalisation: coordinates are carried and displayed, never
rendered or acted on.

### Privacy

Curo reads a bounded Accessibility tree and observes low-resolution screen changes
locally while a task is active. Video frames are never sent or saved. Semantic
requests send structured UI context; when vision is needed, the selected display,
excluding Curo's windows, is encoded as PNG and sent to the selected provider.
There is no automatic redaction of other apps' visible content.
Debug capture/benchmark requests are explicit.
Images are not saved locally; deliberate debug previews are cleared on close,
pause or screen unavailability. The `ai` log contains operational metadata only.
See [the privacy audit](privacy-audit.md) for provider retention and limits.

## Credentials

Keys are entered in the app and stored in `~/.config/curo/<provider>-api-key`,
mode `0600`, outside the repo.
API keys must never be hardcoded in source or checked into Git.
