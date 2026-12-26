import AppKit
import SwiftUI
import Testing

@testable import Curo

@Suite("Official branding", .serialized)
struct BrandingTests {
    @Test("Bundled branding renders in Light and Dark appearances")
    func appearances() async throws {
        for dark in [false, true] {
            let appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
            let mark = try #require(NSImage(named: "CuroMark"))
            let menu = try #require(StatusItemController.menuBarImage())
            #expect(!menu.isTemplate, "A template would hide the glyph inside the opaque tile")
            #expect(menu.size.width == CuroTheme.Metrics.menuBarIconSize)
            #expect(mark.size.width >= 128, "The 64pt onboarding mark needs a Retina source")
            let iconName = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String)
            #expect(iconName == "curo doc logo")
            let iconURL = try #require(Bundle.main.url(forResource: iconName, withExtension: "icns"))
            let bundledIcon = try #require(NSImage(contentsOf: iconURL))
            let iconPixels = try #require(bundledIcon.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let icon = NSImage(cgImage: iconPixels, size: NSSize(width: 128, height: 128))
            let view = NSHostingView(rootView:
                VStack(spacing: 20) {
                    OnboardingView(model: OnboardingModel(shortcutDisplay: "⌥.", provider: .openAI))
                    Divider()
                    AboutSettingsView()
                    Divider()
                    HStack(spacing: 30) {
                        Image(nsImage: menu).frame(width: menu.size.width, height: menu.size.height)
                        Image(nsImage: icon).renderingMode(.original).resizable().frame(width: 128, height: 128)
                    }
                }
                .padding(24)
                .frame(width: 620, height: 760)
                .background(dark ? Color.black : Color.white)
                .environment(\.colorScheme, dark ? .dark : .light))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 760),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = view
            window.orderFront(nil)
            defer { window.orderOut(nil); window.contentView = nil }
            view.appearance = appearance
            view.frame = NSRect(x: 0, y: 0, width: 620, height: 760)
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            appearance.performAsCurrentDrawingAppearance {
                view.cacheDisplay(in: view.bounds, to: bitmap)
            }
            // cacheDisplay primes SwiftUI's asynchronous text/image rendering.
            // Let that rendering finish before capturing the review artifact.
            try await Task.sleep(for: .milliseconds(250))
            view.layoutSubtreeIfNeeded()
            appearance.performAsCurrentDrawingAppearance {
                view.cacheDisplay(in: view.bounds, to: bitmap)
            }
            // Explicit opt-in for review artifacts; tests normally write nothing.
            if ProcessInfo.processInfo.environment["CURO_BRANDING_PREVIEWS"] == "1" {
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: "/tmp/curo-branding-\(dark ? "dark" : "light").png"))
            }
        }
    }
}
