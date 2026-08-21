import AppKit

/// Curo's entry point.
///
/// The application is bootstrapped by hand rather than through a SwiftUI `App`
/// because there is no window to declare: Curo's only surface is an `NSPanel`
/// managed by `OverlayController`. A SwiftUI scene would either create a window
/// Curo does not want or need an empty placeholder scene to suppress one.
///
/// `LSUIElement` in the generated Info.plist is what keeps Curo out of the Dock
/// and the application switcher; the accessory activation policy follows from it
/// automatically, so it is not set again here.
@main
enum CuroApp {

    /// `NSApplication.delegate` is a weak reference, so the delegate must be
    /// owned for the lifetime of the process or it would deallocate immediately
    /// after launch.
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}
