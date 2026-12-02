import Foundation

/// The HID observer, as the Keyboard Test needs it.
///
/// Everything the real IOKit layer does — checking and requesting Input Monitoring,
/// walking the registry for HID interfaces, opening one observer-only, and turning
/// `IOHIDValue` reports into pressed usages — is behind this small protocol. Every
/// *decision* built on top of it (which interface is the keyboard being edited, what a
/// seized device says, which keycaps glow, which layer is inferred) lives in types that
/// never see IOKit, and is proven without a keyboard. The real conformance is
/// `IOKitHIDObserver`; tests substitute a fake that reports the same events.
///
/// Two rules the protocol itself encodes, because they are not the driver's to break:
///
/// - **Never seize.** There is no option for it: `observe(_:)` opens observer-only, and
///   an app that already holds a device exclusively is reported as `.seized` rather than
///   taken from underneath it (ADR 0004).
/// - **Ask in context.** `checkAccess()` never prompts, and `requestAccess()` is only ever
///   called because a person opened the test. Nothing here is called at launch.
@MainActor
protocol HIDObserverDriving: AnyObject {
    /// Everything the observer learns, in the order it happened.
    var events: AsyncStream<HIDObserverEvent> { get }

    /// Pre-flights Input Monitoring **without prompting**: what macOS would say if asked.
    /// The answer arrives as `.access`.
    func checkAccess()

    /// Asks macOS for Input Monitoring. This is the only call in the app that can raise
    /// the consent prompt, and it is made when the test opens — never at launch.
    /// The answer arrives as `.access`.
    func requestAccess()

    /// Lists every HID interface the registry publishes, unfiltered: the scoping rules
    /// decide which of them are the keyboard being edited. The answer arrives as
    /// `.interfaces`.
    func listInterfaces()

    /// Opens `interfaces` observer-only and begins reporting pressed usages. Never
    /// seizes; an interface another app holds exclusively is reported as `.seized`.
    ///
    /// - Parameter confirming: `true` for the confirm-by-press fallback, where the
    ///   interfaces are *candidates* rather than one keyboard's known interfaces — a USB
    ///   device narrowed only by vendor/product ids, or the Bluetooth HID nodes on a Mac that
    ///   publishes no mapping from peripheral to node. The driver then keeps the first
    ///   interface that reports a keystroke, says so with `.confirmed`, and ignores the rest —
    ///   so one keyboard's presses can never be attributed to another's keymap.
    func observe(_ interfaces: [HIDDeviceDescription], confirming: Bool)

    /// Stops observing and releases every interface. Called when the surface closes.
    func stop()
}

/// One thing the observer told the app.
enum HIDObserverEvent: Equatable, Sendable {
    /// What macOS says about Input Monitoring — from a pre-flight check or from the
    /// request itself.
    case access(InputMonitoringAccess)

    /// Every HID interface the registry held, as the facts the join is decided from.
    case interfaces([HIDDeviceDescription])

    /// The result of opening the joined interfaces, already folded into a state by
    /// `KeyTestCaptureDecision`.
    case capture(KeyTestCaptureState)

    /// The usages currently down on the observed interfaces, in press order.
    ///
    /// A **set**, not a stream of press/release events: a HID report is the current
    /// state of the keyboard, and a surface that added usages on report and removed them
    /// on a second report would get stuck with a modifier held forever the moment one
    /// release was missed. The driver diffs reports and hands over the whole answer.
    case pressed([KeyTestUsage])

    /// The interface that reported a keystroke first, by its registry id.
    ///
    /// The confirm-by-press fallback, for the joins the registry cannot settle: a USB port
    /// whose identity has no location id and whose vendor/product ids match several
    /// interfaces, and every Bluetooth keyboard, whose peripheral-to-node mapping macOS does
    /// not expose. The interface that reports a press *is* the keyboard being tested, and this
    /// event is how that answer comes back. It is inert when the join was exact, because the
    /// driver only sends it while confirming.
    case confirmed(UInt64)

    /// The observer could not list or open anything at all, in the OS's own words.
    case failed(String)
}
