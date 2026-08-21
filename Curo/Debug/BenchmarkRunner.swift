#if DEBUG
import Foundation

/// Runs one goal through both providers against **the same screenshot**.
///
/// Capturing once and sharing the image is the whole point: two separate
/// captures would differ by a blinking cursor, a clock digit or a hover state,
/// and any difference in the answers could then be blamed on the screen rather
/// than the model.
///
/// ## Cost safety
///
/// One tap, one capture, exactly two requests. There is no loop, no retry, no
/// background scheduling, and no automatic re-run. Providers without a
/// configured key are skipped rather than attempted, so a missing key never
/// spends a request on the other side.
@Observable
final class BenchmarkRunner {

    private(set) var results: [AIProvider: BenchmarkResult] = [:]
    private(set) var isRunning = false
    private(set) var lastGoal: String?
    private(set) var captureSize: CGSize?
    private(set) var statusMessage: String?

    private let captureService: ScreenCaptureService
    private let providerStore: AIProviderStore

    @ObservationIgnored
    private var task: Task<Void, Never>?

    init(captureService: ScreenCaptureService, providerStore: AIProviderStore) {
        self.captureService = captureService
        self.providerStore = providerStore
    }

    /// Captures once, then asks each configured provider independently.
    func run(goal: String) {
        guard !isRunning else { return }
        task?.cancel()

        task = Task { [weak self] in
            guard let self else { return }
            isRunning = true
            results = [:]
            lastGoal = goal
            statusMessage = "Capturing…"
            defer { isRunning = false; statusMessage = nil }

            let screen: CapturedScreen
            do {
                screen = try await captureService.captureDisplayUnderCursor()
                captureSize = screen.pixelSize
            } catch {
                statusMessage = (error as? ScreenCaptureError)?.errorDescription
                    ?? error.localizedDescription
                return
            }

            // Sequential rather than concurrent: two large uploads at once slow
            // each other down and would distort the latency comparison, which is
            // one of the things being measured.
            for provider in AIProvider.allCases {
                guard !Task.isCancelled else { return }

                guard providerStore.isConfigured(provider) else {
                    Log.ai.info("Skipping \(provider.rawValue, privacy: .public): no key configured")
                    continue
                }

                statusMessage = "Asking \(provider.displayName)…"
                let client = providerStore.client(for: provider)
                let started = Date()

                do {
                    let analysis = try await client.analyzeScreen(
                        goal: goal, screen: screen, context: nil
                    )
                    results[provider] = BenchmarkResult(
                        provider: provider,
                        model: client.modelIdentifier,
                        analysis: analysis,
                        errorMessage: nil,
                        duration: Date().timeIntervalSince(started),
                        usage: (client as? any AIDiagnosticsProviding)?.lastUsage
                    )
                } catch {
                    results[provider] = BenchmarkResult(
                        provider: provider,
                        model: client.modelIdentifier,
                        analysis: nil,
                        errorMessage: (error as? AIError)?.errorDescription
                            ?? error.localizedDescription,
                        duration: Date().timeIntervalSince(started),
                        usage: nil
                    )
                }
            }
            // The capture is released here; only text and numbers are retained.
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
        statusMessage = nil
    }

    func setVerdict(_ verdict: BenchmarkResult.Verdict, for provider: AIProvider) {
        results[provider]?.verdict = verdict
    }

    /// A copyable summary of what was recorded. Contains no pixel data.
    var exportSummary: String {
        guard let lastGoal else { return "No benchmark run yet." }
        var lines = ["Goal: \(lastGoal)"]
        if let captureSize {
            lines.append("Image: \(Int(captureSize.width))×\(Int(captureSize.height))px")
        }
        for provider in AIProvider.allCases {
            guard let result = results[provider] else {
                lines.append("\n\(provider.displayName): not run")
                continue
            }
            lines.append("\n\(provider.displayName) (\(result.model))")
            lines.append("  latency: \(String(format: "%.2fs", result.duration))")
            lines.append("  usage: \(result.usage?.summary ?? "not reported")")
            lines.append("  verdict: \(result.verdict.rawValue)")
            if let error = result.errorMessage {
                lines.append("  error: \(error)")
            } else if let analysis = result.analysis {
                lines.append("  task state: \(analysis.taskState.rawValue)")
                lines.append("  confidence: \(String(format: "%.2f", analysis.confidence))")
                lines.append("  instruction: \(analysis.nextStep?.instruction ?? "—")")
                if let target = analysis.nextStep?.target {
                    let bounds = target.normalizedBounds
                    lines.append("  target: \(target.label)")
                    lines.append(String(
                        format: "  bounds: x %.3f y %.3f w %.3f h %.3f",
                        bounds.minX, bounds.minY, bounds.width, bounds.height
                    ))
                } else {
                    lines.append("  target: none")
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}
#endif
