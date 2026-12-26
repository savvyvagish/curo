import CoreGraphics
import Foundation
import ScreenCaptureKit

/// Captures the contents of a display using ScreenCaptureKit.
///
/// The service returns models, never views: it hands back a `CapturedScreen` and
/// has no knowledge of SwiftUI or of what Curo intends to do with the pixels.
/// That keeps the perception layer usable by a later vision phase without
/// dragging UI along with it.
///
/// ## Privacy
///
/// Captures exist only in memory, only for as long as a caller holds them.
/// Nothing is written to disk, uploaded, or included in logs — the logging here
/// records geometry and timings, never anything derived from pixels.
final class ScreenCaptureService {

    private let displayManager: DisplayManager

    /// Consulted before every capture.
    ///
    /// Enforced here rather than at each call site so that no code path — the
    /// task loop, diagnostics, the benchmark runner, anything added later — can
    /// photograph the screen while the user has paused Curo. A refusal that
    /// depends on every caller remembering to ask is not a guarantee.
    private let pause: PauseController
    private let requestPermission: () -> ScreenRecordingPermission.Status

    init(displayManager: DisplayManager, pause: PauseController = PauseController(),
         requestPermission: @escaping () -> ScreenRecordingPermission.Status = { ScreenRecordingPermission.requestIfNeeded() }) {
        self.requestPermission = requestPermission
        self.displayManager = displayManager
        self.pause = pause
    }

    /// Which of the on-screen windows belong to Curo itself.
    ///
    /// Generic over the window type purely so the rule can be tested without
    /// ScreenCaptureKit: the decision is "same bundle identifier", and that is
    /// worth asserting directly rather than inferring from a screenshot.
    ///
    /// A nil own-identifier excludes nothing, which is the safe direction — a
    /// screenshot containing Curo's overlay is a degraded analysis, whereas
    /// wrongly excluding the user's windows would be a broken one.
    static func windowsBelongingToCuro<Window>(
        _ windows: [Window],
        bundleIdentifier: String?,
        identifierOf: (Window) -> String?
    ) -> [Window] {
        guard let bundleIdentifier else { return [] }
        return windows.filter { identifierOf($0) == bundleIdentifier }
    }

    /// Both ScreenCaptureKit operations can fail. Only its documented denial
    /// (domain AND code) proves missing permission; runtime errors do not.
    static func classifyCaptureError(_ error: any Error) -> any Error {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return CancellationError()
        }
        let failure = error as NSError
        if failure.domain == SCStreamError.errorDomain {
            if failure.code == SCStreamError.userDeclined.rawValue {
                return ScreenCaptureError.permissionDenied
            }
            if failure.code == SCStreamError.userStopped.rawValue {
                return CancellationError()
            }
        }
        return ScreenCaptureError.captureFailed(underlying: error.localizedDescription)
    }

    // MARK: - Capture

    /// Captures the display the pointer is currently on.
    func captureDisplayUnderCursor() async throws -> CapturedScreen {
        guard let display = displayManager.displayUnderCursor() else {
            throw ScreenCaptureError.noDisplaysFound
        }
        return try await capture(display)
    }

    /// Captures a specific display at its native pixel resolution.
    func capture(_ display: DisplayInfo) async throws -> CapturedScreen {
        // Checked before the permission preflight, so a paused Curo cannot even
        // provoke a system permission prompt.
        guard !pause.isPaused else {
            Log.screen.info("Capture refused: Curo is paused")
            throw ScreenCaptureError.paused
        }

        let generation = pause.generation
        try pause.checkAccess(generation: generation)

        guard requestPermission() == .authorized else {
            Log.screen.error("Capture refused: Screen Recording permission not granted")
            throw ScreenCaptureError.permissionDenied
        }

        try pause.checkAccess(generation: generation)
        let started = Date()
        Log.screen.info("Capture requested for display \(display.id, privacy: .public)")

        // SCShareableContent is the only route to an SCDisplay, and it is also
        // where a missing permission surfaces as a thrown error rather than a
        // false from the preflight check.
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(
                false,
                onScreenWindowsOnly: false
            )
        } catch {
            throw Self.classifyCaptureError(error)
        }

        try pause.checkAccess(generation: generation)
        guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
            throw ScreenCaptureError.displayUnavailable(display.id)
        }

        let configuration = SCStreamConfiguration()
        // Native pixel resolution: the display's point size multiplied by its
        // own scale factor, never a hardcoded 2x and never downscaled. A later
        // vision phase needs the full detail, and a resize here would silently
        // change what every coordinate means.
        configuration.width = display.pixelWidth
        configuration.height = display.pixelHeight
        // BGRA keeps the capture lossless. No JPEG, no compression.
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = false
        configuration.captureResolution = .best

        // Curo's own windows are excluded from its own screenshot.
        //
        // Without this the model is shown Curo's guidance drawn over the user's
        // screen: the cursor sitting on a control, the highlight ring around it,
        // and a bubble reading "Looking at what changed…". Every re-analysis
        // therefore contained Curo restating its own previous instruction on top
        // of the very interface it was being asked to read — an instruction that
        // can obscure the control it names, and that invites the model to repeat
        // a step the user has already taken.
        //
        // The idea is from Clicky (MIT, github.com/farzaa/clicky), which filters
        // its overlays out of capture the same way.
        let ownWindows = Self.windowsBelongingToCuro(
            content.windows,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            identifierOf: { $0.owningApplication?.bundleIdentifier })
        let filter = SCContentFilter(display: scDisplay, excludingWindows: ownWindows)

        Log.screen.info(
            "Excluding \(ownWindows.count, privacy: .public) of Curo's own window(s) from the capture"
        )

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: configuration
            )
        } catch {
            Log.screen.error("Capture failed")
            throw Self.classifyCaptureError(error)
        }

        try pause.checkAccess(generation: generation)
        let captured = CapturedScreen(image: image, display: display, capturedAt: Date(), privacyGeneration: generation)
        let duration = Date().timeIntervalSince(started)

        Log.screen.info(
            """
            Captured \(captured.pixelWidth, privacy: .public)×\
            \(captured.pixelHeight, privacy: .public)px from display \
            \(display.id, privacy: .public) at \
            \(String(format: "%.2f", captured.effectiveScale.width), privacy: .public)x \
            in \(String(format: "%.0f", duration * 1000), privacy: .public)ms
            """
        )

        if !captured.isNativeResolution {
            // Worth a warning rather than silence: every coordinate derived from
            // this image now depends on the resize being accounted for.
            Log.screen.notice(
                """
                Capture is not native resolution — expected \
                \(display.pixelWidth, privacy: .public)×\(display.pixelHeight, privacy: .public)px
                """
            )
        }

        return captured
    }
}
