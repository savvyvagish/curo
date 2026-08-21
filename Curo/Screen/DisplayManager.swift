import AppKit
import CoreGraphics

/// Discovers the connected displays and their geometry.
///
/// Deliberately built on `NSScreen` and `CGDisplayBounds` alone, **not**
/// ScreenCaptureKit. Those APIs need no permission, so Curo knows the shape of
/// the user's desktop from launch without ever triggering a Screen Recording
/// prompt. Only `ScreenCaptureService` — which actually reads pixels — requires
/// permission, and only when a capture is attempted.
///
/// Every value is read from the running system. No resolution, scale factor or
/// display position is assumed anywhere.
@Observable
final class DisplayManager {

    /// The connected displays, ordered with the primary display first.
    private(set) var displays: [DisplayInfo] = []

    /// `nonisolated(unsafe)` so `deinit`, which is nonisolated, can unregister
    /// the observer. Safe here: it is written exactly once during `init` and
    /// read exactly once during `deinit`, never concurrently.
    @ObservationIgnored
    private nonisolated(unsafe) var screenChangeObserver: (any NSObjectProtocol)?

    init() {
        refresh()

        // Displays can be connected, disconnected, rearranged or have their
        // scale changed at any moment; cached geometry would silently go stale.
        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue, so the isolation is already correct.
            MainActor.assumeIsolated {
                Log.screen.info("Display configuration changed; refreshing")
                self?.refresh()
            }
        }
    }

    deinit {
        if let screenChangeObserver {
            NotificationCenter.default.removeObserver(screenChangeObserver)
        }
    }

    // MARK: - Discovery

    func refresh() {
        let discovered = NSScreen.screens.compactMap(Self.displayInfo(from:))

        // Primary first, then by position, so diagnostics list displays in a
        // stable order rather than whatever order the system happened to return.
        displays = discovered.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
            if lhs.bounds.minY != rhs.bounds.minY { return lhs.bounds.minY < rhs.bounds.minY }
            return lhs.bounds.minX < rhs.bounds.minX
        }

        Log.screen.info("Found \(self.displays.count, privacy: .public) display(s)")
        for display in displays {
            Log.screen.info("  \(display.description, privacy: .public)")
        }
    }

    private static func displayInfo(from screen: NSScreen) -> DisplayInfo? {
        guard let number = screen.deviceDescription[
            NSDeviceDescriptionKey("NSScreenNumber")
        ] as? NSNumber else {
            Log.screen.error("An NSScreen reported no display ID; skipping it")
            return nil
        }

        let id = CGDirectDisplayID(number.uint32Value)

        // CGDisplayBounds, not NSScreen.frame: it is already in the global
        // top-left-origin space that captures and ScreenCaptureKit use, so no
        // Y flip is needed here and none can be forgotten later.
        return DisplayInfo(
            id: id,
            name: screen.localizedName,
            bounds: CGDisplayBounds(id),
            scaleFactor: screen.backingScaleFactor
        )
    }

    // MARK: - Lookup

    func display(withID id: CGDirectDisplayID) -> DisplayInfo? {
        displays.first { $0.id == id }
    }

    /// The primary display — the one at the global origin.
    var primaryDisplay: DisplayInfo? {
        displays.first(where: \.isPrimary) ?? displays.first
    }

    /// Height in points of the primary display, the pivot every CG↔AppKit
    /// conversion flips about.
    var primaryDisplayHeight: CGFloat {
        primaryDisplay?.bounds.height ?? 0
    }

    // MARK: - Cursor

    /// The pointer's position in global CoreGraphics points.
    ///
    /// Reading the pointer is not moving it. Curo never controls the cursor.
    var cursorLocation: CGPoint {
        // NSEvent reports in AppKit space (bottom-left origin, Y up); everything
        // in this layer speaks CG space, so it is converted immediately rather
        // than being passed around in the wrong units.
        let appKit = NSEvent.mouseLocation
        return CGPoint(x: appKit.x, y: primaryDisplayHeight - appKit.y)
    }

    /// The display the pointer is currently on — Curo's notion of "the display
    /// the user is working on".
    func displayUnderCursor() -> DisplayInfo? {
        let cursor = cursorLocation

        if let containing = displays.first(where: { $0.bounds.contains(cursor) }) {
            return containing
        }

        // `CGRect.contains` excludes the far edges, so a pointer parked exactly
        // on a display's right or bottom boundary matches nothing. Fall back to
        // the nearest display rather than returning nil for a pointer that is
        // plainly on screen.
        let nearest = displays.min { lhs, rhs in
            Self.squaredDistance(from: cursor, to: lhs.bounds)
                < Self.squaredDistance(from: cursor, to: rhs.bounds)
        }

        if nearest != nil {
            Log.screen.debug("Cursor outside every display's bounds; using nearest")
        }
        return nearest
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
