import AppKit
import ScreenCaptureKit
import CoreMedia

protocol LocalScreenObserving: AnyObject {
    var hasFrame: Bool { get }
    var failed: Bool { get }
    var onChange: (() -> Void)? { get set }
    func start(display: DisplayInfo, pause: PauseController) async throws
    func stop()
}

/// Only a small luminance grid survives a frame callback. No video buffer is
/// retained or transmitted. The stream exists only during an active task.
final class LiveScreenObserver: LocalScreenObserving {
    private var stream: SCStream?
    private var sink: FrameSink?
    private var epoch = UUID()
    private(set) var hasFrame = false
    private(set) var failed = false
    var onChange: (() -> Void)?

    func start(display: DisplayInfo, pause: PauseController) async throws {
        if stream != nil { return }
        let generation = pause.generation
        let ticket = epoch
        try pause.checkAccess(generation: generation)
        // Optional local observation never prompts. Explicit vision capture
        // retains the existing Screen Recording permission recovery flow.
        guard ScreenRecordingPermission.isAuthorized else { return }
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try pause.checkAccess(generation: generation)
            guard ticket == epoch else { throw CancellationError() }
            guard let selected = content.displays.first(where: { $0.displayID == display.id }) else {
                throw PerceptionFailure.unavailable
            }
            let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            let filter = SCContentFilter(display: selected, excludingApplications: own, exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.width = 320
            config.height = max(1, Int(320 * display.bounds.height / display.bounds.width))
            config.minimumFrameInterval = CMTime(value: 1, timescale: 5)
            config.queueDepth = 3
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = false
            config.capturesAudio = false
            let output = FrameSink { [weak self] changed, failure in
                Task { @MainActor [weak self] in
                    guard let self, self.epoch == ticket, pause.allowsScreenData,
                          pause.generation == generation else { return }
                    self.hasFrame = !failure
                    self.failed = failure
                    if changed || failure { self.onChange?() }
                }
            }
            let created = SCStream(filter: filter, configuration: config, delegate: output)
            try created.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            stream = created
            sink = output
            try await created.startCapture()
            try pause.checkAccess(generation: generation)
            guard epoch == ticket else { throw CancellationError() }
        } catch {
            guard epoch == ticket else { throw CancellationError() }
            stop()
            if error is CancellationError { throw error }
            // A stream runtime error is not proof that TCC permission is absent.
            failed = true
        }
    }

    func stop() {
        epoch = UUID()
        let old = stream
        stream = nil
        sink = nil
        hasFrame = false
        failed = false
        // Retire callbacks synchronously; OS teardown may finish later.
        if let old { Task { try? await old.stopCapture() } }
    }
}

private final class FrameSink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    nonisolated let queue = DispatchQueue(label: "com.curo.local-frame-change")
    private nonisolated let receive: @Sendable (Bool, Bool) -> Void
    private nonisolated(unsafe) var previous: [UInt8]?

    nonisolated init(receive: @escaping @Sendable (Bool, Bool) -> Void) { self.receive = receive }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) { receive(false, true) }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                            of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int else { return }
        if status == SCFrameStatus.blank.rawValue || status == SCFrameStatus.suspended.rawValue {
            receive(false, true)
            return
        }
        guard status == SCFrameStatus.complete.rawValue, let buffer = sampleBuffer.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let address = CVPixelBufferGetBaseAddress(buffer) else { return }
        let bytes = address.assumingMemoryBound(to: UInt8.self)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var grid: [UInt8] = []
        grid.reserveCapacity(64 * 40)
        for y in 0..<40 {
            for x in 0..<64 {
                let offset = (y * height / 40) * stride + (x * width / 64) * 4
                grid.append(UInt8((Int(bytes[offset]) + 2 * Int(bytes[offset + 1]) + Int(bytes[offset + 2])) / 4))
            }
        }
        let changed = previous.map { VisualChangeDetector.changed($0, grid) } ?? false
        // Compare against the last meaningful baseline, so small cumulative
        // changes eventually count rather than being erased on every frame.
        if previous == nil || changed { previous = grid }
        receive(changed, false)
    }
}

enum VisualChangeDetector {
    nonisolated static func changed(_ old: [UInt8], _ new: [UInt8]) -> Bool {
        guard old.count == new.count, !old.isEmpty else { return true }
        let different = zip(old, new).filter { abs(Int($0) - Int($1)) > 12 }.count
        return Double(different) / Double(old.count) > 0.008
    }
}
