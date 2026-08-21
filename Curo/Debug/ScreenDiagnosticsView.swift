#if DEBUG
import SwiftUI

/// Development-only view for checking the screen-perception layer against
/// reality. Plain on purpose — the numbers are the point, not the styling.
struct ScreenDiagnosticsView: View {

    /// Read-only: the view observes the model but never writes through it, so a
    /// plain reference is enough and `@Bindable` would only invite the wrong
    /// `ForEach` overload.
    let model: ScreenDiagnosticsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                permissionSection
                Divider()
                cursorSection
                Divider()
                displaysSection
                Divider()
                captureSection
                Divider()
                ProviderDiagnosticsView(model: model)
                Divider()
                BenchmarkView(runner: model.benchmark, providerStore: model.providerStoreForUI)
                if !model.checks.isEmpty {
                    Divider()
                    coordinateSection
                }
            }
            .padding(20)
            .textSelection(.enabled)
        }
        .frame(minWidth: 720, minHeight: 560)
    }

    // MARK: - Permission

    private var permissionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Screen Recording permission")
            HStack(spacing: 12) {
                Text(permissionLabel).font(.system(.body, design: .monospaced))
                if model.permissionStatus != .authorized {
                    Button("Open System Settings") {
                        ScreenRecordingPermission.openSystemSettings()
                    }
                }
            }
        }
    }

    private var permissionLabel: String {
        switch model.permissionStatus {
        case .authorized: "authorized"
        case .notRequested: "not yet requested — capturing will ask"
        case .denied: "denied — must be enabled in System Settings"
        }
    }

    // MARK: - Cursor

    private var cursorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Cursor")
            row("Global CG point", format(model.cursorLocation))
            row("Display under cursor", model.displayUnderCursor?.name ?? "none")
        }
    }

    // MARK: - Displays

    private var displaysSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Displays (\(model.displayManager.displays.count))")
                Spacer()
                Button("Refresh") { model.refreshDisplays() }
            }

            ForEach(model.displayManager.displays) { display in
                VStack(alignment: .leading, spacing: 4) {
                    Text(display.name + (display.isPrimary ? "  (primary)" : ""))
                        .font(.headline)
                    row("Display ID", "\(display.id)")
                    row("Logical bounds", "\(Int(display.bounds.width)) × \(Int(display.bounds.height)) pt")
                    row("Pixel size", "\(display.pixelWidth) × \(display.pixelHeight) px")
                    row("Scale factor", "\(display.scaleFactor)")
                    row("Global origin", format(display.globalOrigin))
                }
                .padding(10)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: - Capture

    private var captureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Capture")
                Spacer()
                if model.capture != nil {
                    Button("Release") { model.releaseCapture() }
                }
                Button("Capture display under cursor") {
                    Task { await model.captureDisplayUnderCursor() }
                }
                .disabled(model.isCapturing)
            }

            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .font(.system(.body, design: .monospaced))
            }

            if let capture = model.capture {
                row("From display", "\(capture.display.name) (id \(capture.display.id))")
                row("Capture size", "\(capture.pixelWidth) × \(capture.pixelHeight) px")
                row("Display logical", "\(Int(capture.display.bounds.width)) × \(Int(capture.display.bounds.height)) pt")
                row("Effective scale", String(format: "%.3f × %.3f", capture.effectiveScale.width, capture.effectiveScale.height))
                row("Declared scale", "\(capture.display.scaleFactor)")
                row("Native resolution", capture.isNativeResolution ? "yes" : "NO — capture was resized")
                row("Captured at", capture.capturedAt.formatted(date: .omitted, time: .standard))

                Image(decorative: capture.image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 300)
                    .border(.secondary)
            }
        }
    }

    // MARK: - Coordinates

    private var coordinateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Coordinate mapping")
            Text("Image pixel → display-local pt → global CG pt → global AppKit pt")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                checkRow(
                    "Point", "Image px", "Local pt", "Global CG", "Global AppKit", "Round trip",
                    isHeader: true, failed: false
                )
                ForEach(model.checks, id: \.id) { check in
                    checkRow(
                        check.label,
                        format(check.imagePixel),
                        format(check.displayLocal),
                        format(check.globalCG),
                        format(check.globalAppKit),
                        check.roundTripsCleanly ? "ok" : "FAILED",
                        isHeader: false,
                        failed: !check.roundTripsCleanly
                    )
                }
            }
        }
    }

    // MARK: - Helpers

    private func heading(_ text: String) -> some View {
        Text(text).font(.title3.bold())
    }

    /// Fixed-width columns so the numbers line up for scanning by eye.
    private func checkRow(
        _ label: String,
        _ imagePixel: String,
        _ local: String,
        _ globalCG: String,
        _ appKit: String,
        _ status: String,
        isHeader: Bool,
        failed: Bool
    ) -> some View {
        HStack(spacing: 14) {
            Text(label).frame(width: 90, alignment: .leading)
            Text(imagePixel).frame(width: 110, alignment: .leading)
            Text(local).frame(width: 110, alignment: .leading)
            Text(globalCG).frame(width: 110, alignment: .leading)
            Text(appKit).frame(width: 120, alignment: .leading)
            Text(status)
                .frame(width: 70, alignment: .leading)
                .foregroundStyle(failed ? Color.red : Color.secondary)
        }
        .font(.system(.caption, design: .monospaced))
        .fontWeight(isHeader ? .bold : .regular)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 170, alignment: .leading)
            Text(value).font(.system(.body, design: .monospaced))
        }
    }

    private func format(_ point: CGPoint) -> String {
        String(format: "%.1f, %.1f", point.x, point.y)
    }
}
#endif
