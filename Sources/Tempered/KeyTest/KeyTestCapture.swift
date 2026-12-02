import Foundation

/// How the observation is going, in the states the surface can be in.
///
/// A test that showed a blank canvas while nothing was being captured would be the one
/// failure mode this whole feature exists to avoid, so "capturing" is a state with
/// evidence (how many interfaces) and every other outcome is a state that says why. The
/// three ways a capture cannot start are genuinely different and get different words:
///
/// | outcome | the OS says | what happened |
/// | --- | --- | --- |
/// | `.seized` | `kIOReturnExclusiveAccess` | another app opened the device exclusively — Karabiner-Elements, a remapper, a VM |
/// | `.notPermitted` | `kIOReturnNotPermitted` | Input Monitoring is off for Tempered, whatever the pre-flight said |
/// | `.failed` | anything else | the open failed for a reason of its own, and the code is shown |
///
/// None of them seizes anything: Tempered opens observer-only, and an app that already
/// holds the device exclusively is reported rather than fought with.
enum KeyTestCaptureState: Equatable, Sendable {
    /// Nothing has been opened yet.
    case idle

    /// The interfaces were joined and are being opened.
    case starting(interfaceCount: Int)

    /// Observing: pressed usages will arrive.
    case observing(interfaceCount: Int)

    /// Another app holds the device exclusively.
    case seized(deviceName: String?)

    /// The open was refused for want of permission.
    case notPermitted

    /// The open failed, with the OS's own code kept as technical detail.
    case failed(code: String)

    /// Whether usages are being delivered.
    var isObserving: Bool {
        if case .observing = self { return true }
        return false
    }
}

/// What opening one HID interface returned, as a value the pure layer can reason about.
///
/// The numbers are IOKit's (`IOReturn`), written down here so the mapping is a decision
/// with a test instead of a constant inside the driver — and so this file imports no
/// IOKit, which is what lets the mapping be proven without a keyboard.
enum HIDOpenOutcome: Equatable, Sendable {
    /// `kIOReturnSuccess`: observer-only access was granted.
    case opened

    /// `kIOReturnExclusiveAccess` (`0xE00002EE`): another process has the device open
    /// with `kIOHIDOptionsTypeSeizeDevice`.
    case seized

    /// `kIOReturnNotPermitted` (`0xE00002EB`): this process may not watch this device —
    /// Input Monitoring is off.
    case notPermitted

    /// Anything else, with the code IOKit gave.
    case failed(code: Int32)

    /// IOKit's `kIOReturnSuccess`.
    static let success: Int32 = 0

    /// IOKit's `kIOReturnExclusiveAccess`, `iokit_common_err(0x2ee)` — `0xE00002EE`, which
    /// does not fit an `Int32` as a literal, so it is built from its bit pattern.
    static let exclusiveAccess = Int32(bitPattern: 0xE000_02EE)

    /// IOKit's `kIOReturnNotPermitted`, `iokit_common_err(0x2eb)`.
    static let notPermittedCode = Int32(bitPattern: 0xE000_02EB)

    /// The outcome for one `IOReturn`.
    init(returnCode: Int32) {
        switch returnCode {
        case Self.success: self = .opened
        case Self.exclusiveAccess: self = .seized
        case Self.notPermittedCode: self = .notPermitted
        default: self = .failed(code: returnCode)
        }
    }

    /// The code as technical micro copy: `0xE00002EE`, never a decimal nobody can read.
    static func describe(code: Int32) -> String {
        String(format: "0x%08X", UInt32(bitPattern: code))
    }
}

/// The capture state decided from what opening the interfaces returned.
///
/// One interface opening is enough to observe — a keyboard's consumer collection may
/// refuse while its keyboard collection opens — so the rules are about the *set*:
///
/// 1. anything opened → `.observing`, with the count of what did;
/// 2. else anything seized → `.seized`, naming which (the excluded app is the thing the
///    person has to close);
/// 3. else anything not permitted → `.notPermitted` (the consent is off: the surface
///    offers the Settings path again rather than a dead canvas);
/// 4. else `.failed`, with the first code the OS gave.
enum KeyTestCaptureDecision {
    /// The state for a set of opens, in the order they were attempted.
    ///
    /// - Parameters:
    ///   - outcomes: one per interface the driver tried to open.
    ///   - deviceName: what to call the keyboard in the seized sentence.
    static func resolve(
        outcomes: [HIDOpenOutcome],
        deviceName: String?
    ) -> KeyTestCaptureState {
        let opened = outcomes.count { $0 == .opened }
        if opened > 0 { return .observing(interfaceCount: opened) }
        if outcomes.contains(.seized) { return .seized(deviceName: deviceName) }
        if outcomes.contains(.notPermitted) { return .notPermitted }
        guard case .failed(let code)? = outcomes.first else {
            // No interfaces were attempted at all, which is a scoping failure rather
            // than a capture one — but it must never read as "observing".
            return .failed(code: "no interface")
        }
        return .failed(code: HIDOpenOutcome.describe(code: code))
    }
}
