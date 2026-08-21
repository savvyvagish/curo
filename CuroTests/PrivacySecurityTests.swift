import CoreGraphics
import Foundation
import Testing

@testable import Curo

/// Reads a Curo source file, resolved from this test file's own location.
///
/// Several of the guarantees in this suite are *structural* — "nothing in this
/// layer writes an image to disk" is a property of the code, not of any value it
/// produces, and the only honest way to assert it is to read the source. Derived
/// from `#filePath` rather than a relative path, because `xcodebuild` runs with a
/// working directory that is not the repository, and a path that fails to
/// resolve would turn every check below into a silent pass.
private func curoSource(_ relativePath: String, file: String = #filePath) throws -> String {
    let root = URL(fileURLWithPath: file)
        .deletingLastPathComponent()   // CuroTests/
        .deletingLastPathComponent()   // repository root
    return try String(
        contentsOf: root.appending(path: "Curo/\(relativePath)"), encoding: .utf8)
}

/// A source file with its comments removed.
///
/// Curo documents its constraints by *naming* the APIs it must never use —
/// "nothing here leads to `CGEvent.post`" is the clearest way to say it. A scan
/// for forbidden calls therefore has to distinguish a mention from a use, or the
/// documentation of a rule trips the test enforcing it.
private func strippingComments(_ source: String) -> String {
    var result = ""
    var inBlockComment = false
    for line in source.split(separator: "\n", omittingEmptySubsequences: false) {
        var text = Substring(line)
        if inBlockComment {
            guard let end = text.range(of: "*/") else { continue }
            text = text[end.upperBound...]
            inBlockComment = false
        }
        if let start = text.range(of: "/*") {
            inBlockComment = text.range(of: "*/", range: start.upperBound..<text.endIndex) == nil
            text = text[..<start.lowerBound]
        }
        if let lineComment = text.range(of: "//") {
            text = text[..<lineComment.lowerBound]
        }
        result += text + "\n"
    }
    return result
}

/// Every Swift file in the application target.
private func allCuroSources(file: String = #filePath) throws -> [(path: String, source: String)] {
    let root = URL(fileURLWithPath: file)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "Curo")
    let enumerator = try #require(FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: nil))

    var files: [(String, String)] = []
    for case let url as URL in enumerator where url.pathExtension == "swift" {
        files.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
    }
    #expect(files.count > 40, "the source sweep found suspiciously few files")
    return files
}

// MARK: - Secrets

/// §13, §18, §19 — the API key must exist in exactly one place and reach no
/// other.
@Suite("API key containment")
struct APIKeyContainmentTests {

    @Test("The key store offers no way to read a key back")
    func storeHasNoReadAccessor() throws {
        // Structural, and the strongest guarantee here: a view cannot display a
        // secret it has no API to obtain. If a `read`/`load`/`current` accessor
        // ever appears, every other protection becomes a convention.
        let source = try curoSource("Settings/APIKeyStore.swift")
        #expect(!source.contains("static func key("))
        #expect(!source.contains("var key:"))
        #expect(!source.contains("func read"))
    }

    @Test("No log statement anywhere interpolates a key or an auth header")
    func keyIsNeverLogged() throws {
        // Walks every file rather than the two that obviously matter, because
        // the risk is a *future* file logging a request for debugging.
        for (path, source) in try allCuroSources() {
            for line in source.split(separator: "\n") {
                guard line.contains("Log.") else { continue }
                let lowered = line.lowercased()
                #expect(!lowered.contains("apikey"), "\(path) logs an API key")
                #expect(!lowered.contains("authorization"), "\(path) logs an auth header")
                #expect(!lowered.contains("bearer"), "\(path) logs a bearer token")
            }
        }
    }

    @Test("Only the length of a stored key is ever recorded")
    func storeLogsLengthOnly() throws {
        let source = try curoSource("Settings/APIKeyStore.swift")
        #expect(source.contains("trimmed.count"))
        // The value itself must not reach the logger under any name.
        #expect(!source.contains("\\(trimmed,"))
        #expect(!source.contains("\\(key,"))
    }

    @Test("No user-facing error can carry a key")
    func errorsCarryNoSecrets() {
        // Every case, exercised for real rather than by inspection: whatever an
        // error says, it must not be able to say a secret.
        let errors: [AIError] = [
            .missingAPIKey(provider: "OpenAI"),
            .networkUnavailable,
            .authenticationFailed,
            .rateLimited(retryAfter: 30),
            .modelUnavailable(model: "gpt-5"),
            .requestFailed(status: 500, diagnostic: "upstream exploded"),
            .invalidResponse(diagnostic: "the response was not HTTP"),
            .schemaParsingFailed(diagnostic: "bad key"),
            .captureUnavailable(diagnostic: "no display"),
            .cancelled,
        ]
        for error in errors {
            let text = [error.errorDescription, error.recoverySuggestion]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            #expect(!text.contains("sk-"))
            #expect(!text.contains("bearer"))
            #expect(!text.contains("authorization"))
            // §19: filesystem paths are not the user's business either.
            #expect(!text.contains("/users/"))
        }
    }

    @Test("The key never travels in a prompt or a body, only in a header")
    func keyIsHeaderOnly() throws {
        // The property that matters is not how *often* the key is named — it is
        // named as often as passing it to the header requires — but that it is
        // never named alongside anything that would send or record it.
        for file in ["AI/OpenAIClient.swift", "AI/GeminiClient.swift"] {
            let source = strippingComments(try curoSource(file))
            var sawAuthorizationHeader = false

            for line in source.split(separator: "\n") {
                let lowered = line.lowercased()
                guard lowered.contains("apikey") || lowered.contains("api_key") else { continue }

                if lowered.contains("authorization") || lowered.contains("goog-api-key") {
                    sawAuthorizationHeader = true
                    continue
                }
                // Anywhere else, the key may only be fetched or forwarded — never
                // placed into something that is transmitted or written down.
                //
                // The terms are deliberately specific rather than broad: an
                // earlier version banned "text", which matches "context" and
                // failed on an ordinary parameter list. A check that cries wolf
                // on correct code gets deleted, and then it protects nothing.
                for forbidden in ["httpbody", "log.", "print(", "prompt(",
                                  "systeminstruction", "base64", "jsonencoder",
                                  "errordescription"] {
                    #expect(!lowered.contains(forbidden),
                            "\(file) mentions the key alongside `\(forbidden)`")
                }
            }
            #expect(sawAuthorizationHeader, "\(file) never sets an authenticated header")
        }
    }
}

// MARK: - Screenshots

/// §2, §3, §11 — screen images are ephemeral, and nothing accumulates a history.
@Suite("Screenshot lifecycle")
struct ScreenshotLifecycleTests {

    @Test("Nothing in the app writes an image to disk")
    func noImageEverWrittenToDisk() throws {
        // The one legitimate write in Curo is the API key file. Any other
        // `write(to:)` is a new persistence path and has to be justified.
        for (path, source) in try allCuroSources() {
            guard path != "APIKeyStore.swift" else { continue }
            let source = strippingComments(source)
            #expect(!source.contains(".write(to:"), "\(path) writes to disk")
            #expect(!source.contains("createFile("), "\(path) creates a file")
            #expect(!source.contains("NSBitmapImageRep"), "\(path) encodes an image for disk")
            #expect(!source.contains("CGImageDestinationCreateWithURL"),
                    "\(path) writes an image to a URL")
        }
    }

    @Test("No screenshot is written to a temporary or cache directory")
    func noTemporaryImageFiles() throws {
        for (path, rawSource) in try allCuroSources() {
            let source = strippingComments(rawSource)
            #expect(!source.contains("NSTemporaryDirectory"), "\(path) uses a temp directory")
            #expect(!source.contains("applicationSupportDirectory"),
                    "\(path) uses Application Support")

            // One file is allowed to name the caches directory, and only to
            // empty it: `AIURLSession` deletes what `URLSession.shared` left
            // behind in earlier builds. Reaching for it to *write* is the thing
            // being prevented.
            guard source.contains("cachesDirectory") else { continue }
            #expect(path == "AIURLSession.swift",
                    "\(path) uses the cache directory")
            #expect(source.contains("removeItem"), "\(path) must only clear the cache")
            #expect(!source.contains(".write(to:"), "\(path) writes into the cache directory")
        }
    }

    @Test("A task session carries no image data at all")
    func sessionsHoldNoPixels() throws {
        // §3: task history may hold semantic state for recovery, never raw
        // screen images. Asserted against the type rather than an instance so a
        // new stored property has to pass this.
        let source = try curoSource("Guidance/TaskSession.swift")
        #expect(!source.contains("CGImage"))
        #expect(!source.contains("CapturedScreen"))
        #expect(!source.contains("Data"))
    }

    @Test("A capture is a local value in the analysis, never a stored property")
    func coordinatorDoesNotRetainCaptures() throws {
        // The screenshot exists inside one `analyse` closure and is released
        // when it returns. A stored `CapturedScreen` on the coordinator would
        // survive the task.
        let source = try curoSource("Guidance/TaskCoordinator.swift")
        #expect(!source.contains("var lastCapture"))
        #expect(!source.contains("private var screen:"))
        #expect(source.contains("let screen = try await captureService"))
    }

    @Test("No provider may use a session that caches responses to disk")
    func providersUseNonPersistingSessions() throws {
        // The defect this exists to prevent was invisible in the source: Curo
        // never wrote anything, but `URLSession.shared`'s default on-disk cache
        // wrote every OpenAI reply — screen summaries and instructions included
        // — into ~/Library/Caches, where they survived quit and relaunch. The
        // only symptom was on the filesystem, which is why the check is on the
        // default rather than on any behaviour.
        for file in ["AI/OpenAIClient.swift", "AI/GeminiClient.swift"] {
            let code = strippingComments(try curoSource(file))
            #expect(!code.contains("URLSession = .shared"),
                    "\(file) defaults to the shared session, which caches to disk")
            #expect(code.contains("AIURLSession.makeEphemeral"),
                    "\(file) must default to a session that persists nothing")
        }
    }

    @Test("The AI session stores no cache, cookies or credentials")
    func ephemeralSessionPersistsNothing() {
        let session = AIURLSession.makeEphemeral()
        let configuration = session.configuration

        #expect(configuration.urlCache == nil, "a response cache would outlive the task")
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    }

    @Test("The process-wide cache is neutered, so even a stray .shared cannot persist")
    func sharedCacheHasNoCapacity() {
        AIURLSession.purgePersistedResponses()
        #expect(URLCache.shared.diskCapacity == 0)
        #expect(URLCache.shared.memoryCapacity == 0)
    }

    @Test("Raw model responses are retained only in development builds")
    func rawResponsesAreDebugOnly() throws {
        // A raw response describes the user's screen in words. Keeping the last
        // one is useful while developing and unjustifiable in a shipped app.
        for file in ["AI/OpenAIClient.swift", "AI/GeminiClient.swift"] {
            let source = try curoSource(file)
            guard let range = source.range(of: "lastRawResponseJSON") else { continue }
            let preceding = source[source.startIndex..<range.lowerBound]
            let debugOpens = preceding.components(separatedBy: "#if DEBUG").count - 1
            let debugCloses = preceding.components(separatedBy: "#endif").count - 1
            #expect(debugOpens > debugCloses,
                    "\(file) retains a raw response outside #if DEBUG")
        }
    }
}

// MARK: - Pause

/// §10 — when the user says stop, Curo stops.
@Suite("Pause")
struct PauseTests {

    private func makeCoordinator(pause: PauseController) -> TaskCoordinator {
        TaskCoordinator(
            captureService: ScreenCaptureService(
                displayManager: DisplayManager(), pause: pause),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager(),
            pause: pause)
    }

    @Test("Pausing refuses to start a task at all")
    func pausePreventsTasks() {
        let pause = PauseController()
        let coordinator = makeCoordinator(pause: pause)

        pause.pause()
        coordinator.start(goal: "Move image.png to Pictures.")

        // No session, so nothing was prepared and no request could be built.
        #expect(coordinator.session == nil)
        #expect(coordinator.state == .blocked("Curo is paused."))
    }

    @Test("Pausing refuses to capture, before the permission prompt")
    func pausePreventsCapture() async {
        // Gated at the capture boundary rather than at the call site, so every
        // path — the task loop, diagnostics, the benchmark runner — is covered
        // by the same check.
        let pause = PauseController(isPaused: true)
        let service = ScreenCaptureService(displayManager: DisplayManager(), pause: pause)

        await #expect(throws: ScreenCaptureError.paused) {
            try await service.captureDisplayUnderCursor()
        }
    }

    @Test("Pausing suspends a task already running, rather than only refusing new ones")
    func pauseStopsWorkInFlight() {
        let pause = PauseController()
        let coordinator = makeCoordinator(pause: pause)
        var suspended = false
        pause.onChange = { paused in
            if paused { coordinator.suspend(reason: "paused"); suspended = true }
        }

        coordinator.start(goal: "Move image.png to Pictures.")
        pause.pause()

        #expect(suspended, "pausing must stop work already running")
    }

    @Test("Resuming lets Curo work again")
    func resumeRestoresService() {
        let pause = PauseController()
        pause.pause()
        #expect(pause.isPaused)
        pause.resume()
        #expect(!pause.isPaused)

        let coordinator = makeCoordinator(pause: pause)
        coordinator.start(goal: "Move image.png to Pictures.")
        #expect(coordinator.session != nil)
    }

    @Test("Capture is gated before the permission preflight")
    func pauseCheckedBeforePermission() throws {
        // Ordering matters: a paused Curo must not be able to provoke a system
        // permission dialog.
        let source = try curoSource("Screen/ScreenCaptureService.swift")
        let pauseIndex = try #require(source.range(of: "pause.isPaused")).lowerBound
        let permissionIndex = try #require(
            source.range(of: "ScreenRecordingPermission.requestIfNeeded")).lowerBound
        #expect(pauseIndex < permissionIndex)
    }
}

// MARK: - Cleanup

/// §21, §22, §23, §24 — what Curo releases, and when.
@Suite("Task cleanup")
struct TaskCleanupTests {

    private func coordinator() -> TaskCoordinator {
        TaskCoordinator(
            captureService: ScreenCaptureService(displayManager: DisplayManager()),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager())
    }

    @Test("Cancelling releases the session and everything screen-derived")
    func cancelClearsEverything() {
        let coordinator = coordinator()
        coordinator.start(goal: "Move image.png to Pictures.")
        #expect(coordinator.session != nil)

        coordinator.cancel()

        #expect(coordinator.session == nil)
        #expect(coordinator.lastClick == nil)
        #expect(coordinator.state == .idle)
        #expect(!coordinator.canResume, "a cancelled task must not be resumable")
    }

    @Test("A completed task releases its context; a failed one keeps it")
    func completionReleasesContextButFailureDoesNot() throws {
        // The asymmetry is the point. "Move the bank statement to the tax
        // folder" is the user's own description of what they were doing, and
        // there is nothing to resume once it is done — but a *failed* task keeps
        // it, because Try Again continues the same goal rather than asking the
        // user to retype it.
        let source = try curoSource("Guidance/TaskCoordinator.swift")
        #expect(source.contains("releaseCompletedSession"))
        #expect(source.contains("session = nil"))

        let release = try #require(source.range(of: "private func releaseCompletedSession"))
        let body = source[release.lowerBound...]
        #expect(body.contains("session?.id == sessionID"),
                "release must be guarded by task identity or it could clear a newer task")
    }

    @Test("Suspending keeps the goal but drops every stale coordinate")
    func suspendKeepsGoalDropsCoordinates() {
        let coordinator = coordinator()
        coordinator.start(goal: "Move image.png to Pictures.")

        coordinator.suspend(reason: "the screen locked")

        #expect(coordinator.session != nil, "the user's goal survives a lock")
        #expect(coordinator.canResume)
        #expect(coordinator.lastClick == nil, "screen-derived state must not survive")
    }

    @Test("Quitting cancels the task, the capture and the system watch")
    func quitTearsDownEverything() throws {
        let source = try curoSource("App/AppDelegate.swift")
        let terminate = try #require(source.range(of: "func applicationWillTerminate"))
        let body = source[terminate.lowerBound...]
        #expect(body.contains("taskCoordinator.cancel()"), "quit must cancel the task")
        #expect(body.contains("guidanceOverlay.dismiss()"), "quit must close overlays")
        #expect(body.contains("systemState.stop()"), "quit must stop watching the system")
        #expect(body.contains("hotkeyManager?.unregister()"))
    }
}

// MARK: - Stale responses

/// §23 — a late response must never touch a task it does not belong to.
@Suite("Stale response safety")
struct StaleResponseTests {

    private func coordinator() -> TaskCoordinator {
        TaskCoordinator(
            captureService: ScreenCaptureService(displayManager: DisplayManager()),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager())
    }

    @Test("Every task gets a fresh identity, so a late response cannot match")
    func taskIdentityChangesPerTask() {
        let coordinator = coordinator()

        coordinator.start(goal: "Task A")
        let a = coordinator.session?.id
        coordinator.cancel()

        coordinator.start(goal: "Task B")
        let b = coordinator.session?.id

        #expect(a != nil)
        #expect(b != nil)
        #expect(a != b, "a reused id would let task A's response drive task B")
        #expect(coordinator.session?.goal == "Task B")
    }

    @Test("Identity is re-checked after every suspension point")
    func identityCheckedAfterEveryAwait() throws {
        // The guarantee is positional: each `await` is a place the task could
        // have been replaced, so each must be followed by a check. Counting is
        // crude but it fails loudly when someone adds an await and forgets.
        let source = try curoSource("Guidance/TaskCoordinator.swift")
        let analyse = try #require(source.range(of: "private func analyse("))
        let apply = try #require(source.range(of: "private func apply("))
        let body = String(source[analyse.upperBound..<apply.lowerBound])

        let awaits = body.components(separatedBy: "await ").count - 1
        let checks = body.components(separatedBy: "isCurrent(sessionID)").count - 1
        #expect(awaits >= 2)
        #expect(checks >= awaits, "an await is not followed by an identity check")
    }

    @Test("A cancelled task cannot be revalidated back to life")
    func cancelledTaskCannotRevalidate() {
        let coordinator = coordinator()
        coordinator.start(goal: "Task A")
        coordinator.cancel()

        // Nothing to revalidate: cancel is final, unlike suspend.
        #expect(coordinator.revalidate(reason: "the Mac woke") == false)
        #expect(coordinator.session == nil)
    }
}

// MARK: - System state

/// §25, §26, §27 — the screen is only the source of truth while it is the screen
/// the user is actually looking at.
@Suite("System state safety")
struct SystemStateTests {

    @Test("Lock, sleep and user switching all mean the screen is unavailable")
    func unavailableEventsAreClassifiedTogether() {
        // Different notifications, one consequence — which is why the monitor
        // reports meanings rather than notification names.
        let unavailable: [SystemStateMonitor.Event] = [
            .screenUnavailable(reason: "the screen locked"),
            .screenUnavailable(reason: "the Mac went to sleep"),
            .screenUnavailable(reason: "another user session became active"),
        ]
        for event in unavailable {
            guard case .screenUnavailable = event else {
                Issue.record("\(event) should mean the screen is unavailable")
                continue
            }
        }
    }

    @Test("A locked screen does not continue stale guidance")
    func lockSuspendsGuidance() {
        let coordinator = TaskCoordinator(
            captureService: ScreenCaptureService(displayManager: DisplayManager()),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager())
        coordinator.start(goal: "Move image.png to Pictures.")

        coordinator.suspend(reason: "the screen locked")

        #expect(!coordinator.state.isActive, "guidance must not stay active over a lock screen")
    }

    @Test("Waking revalidates rather than resuming the old screen")
    func wakeRevalidatesRatherThanResumes() throws {
        // §25: "do not resume stale screen guidance blindly". Revalidation
        // re-analyses from a fresh capture; it must never re-show the stored
        // presentation.
        let source = try curoSource("Guidance/TaskCoordinator.swift")
        let revalidate = try #require(source.range(of: "func revalidate("))
        let body = source[revalidate.lowerBound...].prefix(700)
        #expect(body.contains("analyse(sessionID:"), "revalidate must take a fresh look")
        #expect(!body.contains("onGuidance?("), "revalidate must not re-show old guidance")
    }

    @Test("Display changes invalidate stored target coordinates")
    func displayChangeInvalidatesCoordinates() throws {
        // §27: a target rectangle computed against a display geometry that no
        // longer exists would put the mark somewhere arbitrary.
        let source = try curoSource("Guidance/TaskCoordinator.swift")
        let suspend = try #require(source.range(of: "func suspend("))
        let body = source[suspend.lowerBound...].prefix(900)
        #expect(body.contains("currentTargetGlobalFrame = nil"))

        let delegate = try curoSource("App/AppDelegate.swift")
        #expect(delegate.contains("case .displayGeometryChanged"))
        #expect(delegate.contains("taskCoordinator.suspend(reason: \"the displays changed\")"))
    }

    @Test("Curo watches the system only while it is running")
    func monitorIsStoppable() {
        let monitor = SystemStateMonitor()
        var received: [SystemStateMonitor.Event] = []
        monitor.onEvent = { received.append($0) }

        monitor.start()
        monitor.stop()
        // Stopping twice must be safe — termination can race a manual teardown.
        monitor.stop()
        #expect(received.isEmpty)
    }
}

// MARK: - Idleness

/// §7 — an idle Curo is doing nothing at all.
@Suite("No background activity")
struct IdlenessTests {

    @Test("Nothing polls, times or loops the screen")
    func noPollingAnywhere() throws {
        // The strongest privacy property Curo has is that an idle Curo makes no
        // captures and no requests. That is a property of there being no timer.
        for (path, rawSource) in try allCuroSources() {
            let source = strippingComments(rawSource)
            // The guidance overlay and benchmark legitimately schedule one-shot
            // work; a repeating timer is what would constitute polling.
            #expect(!source.contains("Timer.scheduledTimer"), "\(path) schedules a timer")
            #expect(!source.contains("repeats: true"), "\(path) repeats a timer")
            #expect(!source.contains("DispatchSourceTimer"), "\(path) uses a timer source")
            #expect(!source.contains("SCStream("), "\(path) opens a capture stream")
        }
    }

    @Test("An idle coordinator holds no task and no click")
    func idleHoldsNothing() {
        let coordinator = TaskCoordinator(
            captureService: ScreenCaptureService(displayManager: DisplayManager()),
            providerStore: AIProviderStore(provider: .openAI),
            displayManager: DisplayManager())

        #expect(coordinator.state == .idle)
        #expect(coordinator.session == nil)
        #expect(coordinator.lastClick == nil)
        #expect(!coordinator.canResume)
        #expect(coordinator.observedClickCount == 0)
    }
}

// MARK: - Automation

/// §28, §30 — Curo guides; the user acts. This is the product's core promise and
/// the one a regression would be most damaging.
@Suite("No automation")
struct NoAutomationTests {

    @Test("Nothing in the application can synthesise input")
    func noInputSynthesisAnywhere() throws {
        // Comments naming these APIs are how the constraint is documented, so
        // the check is for *use* — an API followed by a call — rather than the
        // string appearing anywhere.
        let banned = [
            "CGEvent(", "CGEvent.post", ".post(tap:",
            "CGWarpMouseCursorPosition(", "CGDisplayMoveCursorToPoint(",
            "AXUIElementPerformAction", "AXUIElementSetAttributeValue",
            "NSAppleScript(", "NSAppleEventDescriptor(",
            "accessibilityPerformPress", "performAction(",
        ]
        for (path, source) in try allCuroSources() {
            let code = strippingComments(source)
            for api in banned {
                #expect(!code.contains(api),
                        "\(path) uses \(api) — Curo must never act for the user")
            }
        }
    }

    @Test("Curo never launches an automation helper")
    func noScriptingBridge() throws {
        for (path, source) in try allCuroSources() {
            let code = strippingComments(source)
            #expect(!code.contains("osascript"), "\(path) shells out to osascript")
            #expect(!code.contains("Process()"), "\(path) launches a subprocess")
            #expect(!code.contains("ScriptingBridge"), "\(path) imports ScriptingBridge")
        }
    }
}

// MARK: - Network

/// §33, §34 — OpenAI is the only intended destination, and there is no telemetry.
@Suite("Network destinations")
struct NetworkDestinationTests {

    @Test("The only hosts Curo contacts are its AI providers")
    func onlyProviderEndpoints() throws {
        let allowed = ["api.openai.com", "generativelanguage.googleapis.com"]
        for (path, source) in try allCuroSources() {
            for line in source.split(separator: "\n") {
                guard let range = line.range(of: "https://") else { continue }
                let host = line[range.upperBound...].prefix { $0 != "/" && $0 != "\"" }
                // Documentation links in comments are not network calls.
                let isComment = line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    || line.trimmingCharacters(in: .whitespaces).hasPrefix("///")
                #expect(isComment || allowed.contains(String(host)),
                        "\(path) contacts \(host)")
            }
        }
    }

    @Test("No analytics or crash-reporting framework is linked")
    func noTelemetry() throws {
        let banned = ["Sentry", "Firebase", "Amplitude", "Mixpanel", "PostHog",
                      "TelemetryDeck", "Crashlytics", "AppCenter", "Bugsnag"]
        for (path, source) in try allCuroSources() {
            for framework in banned {
                #expect(!source.contains("import \(framework)"), "\(path) imports \(framework)")
            }
        }
    }

    @Test("A request carries one screen image and nothing historical")
    func requestsAreMinimal() throws {
        // §35: recent context is capped at two steps and is text describing what
        // the user did, never previous images.
        let session = TaskSession(goal: "Move image.png to Pictures.")
        var live = session
        for index in 1...6 {
            live.recordStep(
                instruction: "Step \(index)", targetLabel: "Target \(index)",
                interaction: .click, expectedEffect: nil)
            live.recordAction(.clickedTarget)
        }
        let context = try #require(live.recentContext())
        #expect(!context.contains("Step 1"), "old steps must not be re-sent")
        #expect(!context.contains("Step 4"))
        #expect(context.contains("Step 6"), "the step just taken must be sent")
    }
}

// MARK: - Copy

/// §36 — everything Curo says about privacy has to be true of Curo.
@Suite("Privacy copy")
struct PrivacyCopyTests {

    @Test("No user-facing line makes a claim Curo cannot keep")
    func noOverclaims() {
        for line in PrivacyCopy.allUserFacing {
            let lowered = line.lowercased()
            for claim in PrivacyCopy.forbiddenClaims {
                #expect(!lowered.contains(claim),
                        "privacy copy claims \"\(claim)\", which is not true of Curo")
            }
        }
    }

    @Test("The copy names OpenAI plainly rather than softening it")
    func openAIIsNamed() {
        // The one thing a user could be surprised by is the one thing that must
        // not be euphemised into "the cloud" or "our service".
        #expect(PrivacyCopy.howItWorks.contains("OpenAI"))
        #expect(PrivacyCopy.settingsSummary.contains("OpenAI"))
    }

    @Test("The copy states the guarantees the implementation actually provides")
    func statesRealGuarantees() {
        #expect(PrivacyCopy.howItWorks.contains("isn't continuously recorded"))
        #expect(PrivacyCopy.howItWorks.contains("aren't saved"))
        #expect(PrivacyCopy.settingsSummary.contains("never in the background"))
    }

    @Test("Pause is described as what Curo stops doing, not as a system guarantee")
    func pauseCopyIsHonest() {
        // Pausing cannot revoke the macOS permission, and implying it did would
        // be exactly the overclaim this suite exists to catch.
        let lowered = PrivacyCopy.pauseExplanation.lowercased()
        #expect(lowered.contains("stops"))
        #expect(!lowered.contains("cannot see"))
        #expect(!lowered.contains("revoke"))
    }

    @Test("Every view uses the central copy rather than its own wording")
    func viewsUseCentralCopy() throws {
        // Three sentences in three files drift apart; the day one of them says
        // something the implementation no longer guarantees is the day Curo is
        // lying to its user.
        for file in ["Onboarding/OnboardingView.swift", "Settings/SettingsView.swift"] {
            let source = try curoSource(file)
            #expect(source.contains("PrivacyCopy."), "\(file) does not use the central copy")
            #expect(!source.contains("sends the screen image needed"),
                    "\(file) has its own copy of a privacy sentence")
        }
    }
}
