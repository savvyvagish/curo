#if DEBUG
import CoreGraphics
import Foundation

/// Backs the development-only screen diagnostics window.
///
/// Exists purely to prove the perception layer reports the truth. It is compiled
/// out of release builds entirely, along with the rest of `Curo/Debug`.
@Observable
final class ScreenDiagnosticsModel {

    /// One known point pushed through every coordinate space, so the numbers can
    /// be checked against the real display by eye.
    struct CoordinateCheck: Identifiable {
        let id = UUID()
        let label: String
        let imagePixel: CGPoint
        let displayLocal: CGPoint
        let globalCG: CGPoint
        let globalAppKit: CGPoint
        /// Whether converting back to image pixels returns the original point.
        let roundTripsCleanly: Bool
    }

    let displayManager: DisplayManager
    private let captureService: ScreenCaptureService
    private let providerStore: AIProviderStore

    // MARK: - AI provider

    private(set) var analysis: ScreenAnalysis?
    private(set) var analysisError: String?
    private(set) var isAnalyzing = false
    private(set) var analysisPhaseLabel = ""
    private(set) var rawResponseJSON: String?

    @ObservationIgnored
    private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var operationID = UUID()

    var provider: AIProvider {
        get { providerStore.provider }
        set { providerStore.provider = newValue }
    }
    var modelIdentifier: String { providerStore.currentClient().modelIdentifier }
    let confidenceThreshold: Double = 0.6

    /// Runs one goal through both providers against a single shared capture.
    let benchmark: BenchmarkRunner

    /// Captures the screen and asks the selected provider, exactly as the overlay
    /// would. Uses the same Phase 1 capture path — there is no second capture
    /// implementation anywhere in Curo.
    func analyze(goal: String) {
        cancelAnalysis()
        let id = operationID
        let task = Task { await self.performAnalysis(goal: goal, id: id) }
        analysisTask = task
    }

    private func performAnalysis(goal: String, id: UUID) async {
        guard id == operationID, !Task.isCancelled else { return }
        isAnalyzing = true
        analysisError = nil
        analysis = nil
        rawResponseJSON = nil
        defer { if id == operationID { isAnalyzing = false; analysisPhaseLabel = "" } }

        do {
            analysisPhaseLabel = "Capturing…"
            let screen = try await captureService.captureDisplayUnderCursor()
            guard id == operationID, !Task.isCancelled else { return }
            capture = screen

            analysisPhaseLabel = "Asking \(providerStore.provider.displayName)…"
            let client = providerStore.currentClient()
            let result = try await client.analyzeScreen(goal: goal, screen: screen, context: nil)
            guard id == operationID, !Task.isCancelled else { return }
            analysis = result
            // Raw response is an optional capability, not part of AIClient, so
            // a provider that does not expose it simply yields nil here.
            rawResponseJSON = (client as? any AIDiagnosticsProviding)?.lastRawResponseJSON
        } catch {
            guard id == operationID, AIError.from(error) != .cancelled, !Task.isCancelled else { return }
            analysisError = (error as? AIError)?.errorDescription
                ?? (error as? ScreenCaptureError)?.errorDescription
                ?? error.localizedDescription
        }
        analysisPhaseLabel = ""
    }

    func cancelAnalysis() {
        operationID = UUID()
        analysisTask?.cancel()
        analysisTask = nil
        captureTask?.cancel()
        captureTask = nil
        isCapturing = false
        capture = nil
        checks = []
        analysis = nil
        rawResponseJSON = nil
        isAnalyzing = false
        analysisPhaseLabel = ""
    }

    private(set) var capture: CapturedScreen?
    private(set) var checks: [CoordinateCheck] = []
    private(set) var errorMessage: String?
    private(set) var isCapturing = false

    var permissionStatus: ScreenRecordingPermission.Status { ScreenRecordingPermission.status }
    var cursorLocation: CGPoint { displayManager.cursorLocation }
    var displayUnderCursor: DisplayInfo? { displayManager.displayUnderCursor() }

    init(
        displayManager: DisplayManager,
        captureService: ScreenCaptureService,
        providerStore: AIProviderStore
    ) {
        self.displayManager = displayManager
        self.captureService = captureService
        self.providerStore = providerStore
        self.benchmark = BenchmarkRunner(
            captureService: captureService,
            providerStore: providerStore
        )
    }

    var providerStoreForUI: AIProviderStore { providerStore }

    func refreshDisplays() {
        displayManager.refresh()
    }

    func captureDisplayUnderCursor() {
        captureTask?.cancel()
        let id = operationID
        let task = Task { await self.performCapture(id: id) }
        captureTask = task
    }

    private func performCapture(id: UUID) async {
        guard id == operationID, !Task.isCancelled else { return }
        isCapturing = true
        errorMessage = nil
        defer { if id == operationID { isCapturing = false } }

        do {
            let captured = try await captureService.captureDisplayUnderCursor()
            guard id == operationID, !Task.isCancelled else { return }
            capture = captured
            checks = Self.coordinateChecks(
                for: captured,
                primaryDisplayHeight: displayManager.primaryDisplayHeight
            )
        } catch {
            guard id == operationID, !Task.isCancelled else { return }
            // Release the stale image rather than leaving a previous screen's
            // pixels in memory next to an error message.
            capture = nil
            checks = []
            errorMessage = (error as? ScreenCaptureError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    /// Drops the held capture so its pixels are not retained longer than needed.
    func releaseCapture() {
        cancelAnalysis()
        captureTask?.cancel()
        captureTask = nil
        isCapturing = false
        capture = nil
        checks = []
    }

    func clearSensitiveData() {
        releaseCapture()
        analysis = nil
        analysisError = nil
        rawResponseJSON = nil
        errorMessage = nil
        benchmark.clearSensitiveData()
    }

    // MARK: - Coordinate verification

    /// Pushes the image's corners and centre through the full conversion chain.
    ///
    /// The corners matter most: an error in the Y flip or in Retina scaling is
    /// invisible at the centre of a square image and obvious at its edges.
    private static func coordinateChecks(
        for capture: CapturedScreen,
        primaryDisplayHeight: CGFloat
    ) -> [CoordinateCheck] {
        let mapper = capture.coordinateMapper(primaryDisplayHeight: primaryDisplayHeight)
        let width = CGFloat(capture.pixelWidth)
        let height = CGFloat(capture.pixelHeight)

        let samples: [(String, CGPoint)] = [
            ("Top-left", CGPoint(x: 0, y: 0)),
            ("Top-right", CGPoint(x: width, y: 0)),
            ("Centre", CGPoint(x: width / 2, y: height / 2)),
            ("Bottom-left", CGPoint(x: 0, y: height)),
            ("Bottom-right", CGPoint(x: width, y: height)),
        ]

        return samples.map { label, pixel in
            let local = mapper.displayLocalPoint(fromImagePixel: pixel)
            let global = mapper.globalPoint(fromImagePixel: pixel)
            let appKit = mapper.appKitPoint(fromImagePixel: pixel)
            let backAgain = mapper.imagePixel(fromGlobal: global)

            return CoordinateCheck(
                label: label,
                imagePixel: pixel,
                displayLocal: local,
                globalCG: global,
                globalAppKit: appKit,
                roundTripsCleanly: abs(backAgain.x - pixel.x) < 0.001
                    && abs(backAgain.y - pixel.y) < 0.001
            )
        }
    }
}
#endif
