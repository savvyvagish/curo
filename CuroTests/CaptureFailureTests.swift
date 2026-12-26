import Foundation
import ScreenCaptureKit
import Testing

@testable import Curo

@Suite("Capture failure classification")
struct CaptureFailureTests {
    @Test("ScreenCaptureKit's denial retains the permission recovery action")
    func denied() {
        let error = NSError(domain: SCStreamError.errorDomain, code: SCStreamError.userDeclined.rawValue)
        let classified = ScreenCaptureService.classifyCaptureError(error)
        #expect(classified as? ScreenCaptureError == .permissionDenied)
        #expect(AIError.from(classified).suggestedAction == .openScreenRecordingSettings)
    }

    @Test("A matching numeric code in another domain is not permission denial")
    func unrelatedDomain() {
        let error = NSError(domain: "unrelated", code: SCStreamError.userDeclined.rawValue)
        let classified = ScreenCaptureService.classifyCaptureError(error)
        #expect(classified as? ScreenCaptureError != .permissionDenied)
        #expect(AIError.from(classified).suggestedAction == .retry)
    }

    @Test("Runtime and entitlement failures are not mistaken for user denial", arguments: [
        SCStreamError.failedToStart.rawValue, SCStreamError.internalError.rawValue,
        SCStreamError.missingEntitlements.rawValue,
    ])
    func runtimeFailure(code: Int) {
        let error = NSError(domain: SCStreamError.errorDomain, code: code)
        let classified = ScreenCaptureService.classifyCaptureError(error)
        #expect(classified as? ScreenCaptureError != .permissionDenied)
        #expect(AIError.from(classified).suggestedAction == .retry)
    }

    @Test("Capture cancellation is not converted to a recoverable failure")
    func cancellation() {
        for error: any Error in [CancellationError(), URLError(.cancelled),
            NSError(domain: SCStreamError.errorDomain, code: SCStreamError.userStopped.rawValue)] {
            let classified = ScreenCaptureService.classifyCaptureError(error)
            #expect(classified is CancellationError)
            #expect(AIError.from(classified).suggestedAction == nil)
        }
    }
}
