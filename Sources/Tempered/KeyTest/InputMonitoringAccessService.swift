import Foundation
import IOKit
import IOKit.hid

/// The one place Tempered talks to IOKit about **Input Monitoring**.
///
/// The consent itself is a decision, and it lives in `InputMonitoringConsent` with no
/// IOKit import so every state can be proven without a keyboard. What is left here is
/// the two calls the operating system owns: `IOHIDCheckAccess`, which never prompts,
/// and `IOHIDRequestAccess`, which is the only call in the app that can raise the
/// prompt.
///
/// There are two surfaces that read the same consent — the Keyboard Test
/// (`IOKitHIDObserver`) and the first-run flow (`SystemInputMonitoringAccess`) — and
/// they must not be two implementations of the platform call, for the same reason they
/// must not be two copies of the sentences: a permission reported one way in one place
/// and another way in the other is the defect ADR 0006 names.
///
/// Nothing here decides *when* to ask. Both callers ask only because a person opened a
/// surface that explains what the permission is for; the app never requests it at launch
/// (ADR 0004, ADR 0006).
enum InputMonitoringAccessService {
    /// macOS's current answer, read without prompting.
    static func current() -> InputMonitoringAccess {
        InputMonitoringAccess(accessType: Int(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent).rawValue))
    }

    /// Asks macOS for Input Monitoring, then reads the answer back.
    ///
    /// On modern macOS a recorded denial is never re-prompted: the call returns the
    /// denial silently, which is exactly why the surfaces offer a path to System
    /// Settings rather than a second request.
    @discardableResult
    static func request() -> InputMonitoringAccess {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        return current()
    }
}
