import Foundation

/// The keyboard event tap, as the Keyboard Test needs it.
///
/// Everything the real Core Graphics layer does — creating a modifying tap in front of the
/// focused app, swallowing keyboard events, letting the documented chord through, and
/// reporting when macOS disables the tap — is behind this small protocol. Every *decision*
/// built on it (when capture may start, what every escape means, what the surface says) lives
/// in `KeyTestCaptureMachine`, a value that never sees Core Graphics, and is proven without a
/// tap. The real conformance is `CoreGraphicsEventTap`; tests substitute a fake that reports
/// the same events and records the calls.
///
/// Two rules the protocol itself encodes, because they are not the driver's to break:
///
/// - **Never seize.** There is no option for it: this is an event tap in front of the focused
///   application, not exclusive access to a HID device (ADR 0007). The HID observer keeps
///   reading the same way it always did, so the canvas still lights what is pressed.
/// - **The escape cannot be swallowed.** The driver always lets ⌃⌥⌘⎋ through and reports it as
///   `.escapeChord`; it also reports macOS disabling the tap instead of silently re-enabling
///   it and trapping the person in a keyboard that types nowhere.
protocol KeyboardEventTapDriving: AnyObject, Sendable {
    /// Everything the tap learns, in the order it happened.
    var events: AsyncStream<KeyboardEventTapEvent> { get }

    /// Installs the tap, off the caller's thread. The answer arrives as `.installed` or
    /// `.failed`; nothing is swallowed until `.installed`.
    func install() async

    /// Disables and releases the tap. Keystrokes reach their app again immediately.
    func stop() async
}

/// One thing the tap told the app.
enum KeyboardEventTapEvent: Equatable, Sendable {
    /// The tap is in place and keyboard events are being held back.
    case installed

    /// macOS would not install the tap, in its own words (usually: Accessibility is off).
    case failed(reason: String)

    /// macOS disabled the tap on its own — `kCGEventTapDisabledByTimeout` or
    /// `kCGEventTapDisabledByUserInput`. Capture ends; it is never silently re-armed.
    case disabledBySystem(reason: String)

    /// The always-passed chord was pressed. The event itself was already let through; this is
    /// the report that ends capture.
    case escapeChord
}
