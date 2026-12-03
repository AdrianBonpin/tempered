import Foundation
@testable import Tempered

/// A `HIDObserverDriving` a test scripts by hand: it reports the same events the IOKit
/// driver does, without a HID device, a consent prompt, or a registry.
///
/// This is how the whole Keyboard Test surface is proven without hardware. Every decision
/// the surface can render — consent, scoping, seized, not permitted, failed, glow, inferred
/// layer — is reached by reporting one event into this fake, and the production types run
/// unchanged above it.
@MainActor
final class FakeHIDObserver: HIDObserverDriving {
    nonisolated let events: AsyncStream<HIDObserverEvent>
    private let inbox: AsyncStream<HIDObserverEvent>.Continuation

    /// What the pre-flight answers.
    var access: InputMonitoringAccess = .notDetermined

    /// What asking answers. macOS applies a change on the next launch, so a test can model
    /// the refusal that follows a granted pre-flight.
    var accessAfterRequest: InputMonitoringAccess?

    /// Every interface `listInterfaces()` reports.
    var interfaces: [HIDDeviceDescription] = []

    /// What opening the interfaces produced, per request. Consumed in order.
    var captureOutcomes: [[HIDOpenOutcome]] = [[.opened]]

    /// Every call the model made, in order — the seam's own record, so a test can say what
    /// the surface asked macOS for and what it did not.
    private(set) var calls: [Call] = []

    /// Every interface set `observe` was given, in order.
    private(set) var observeRequests: [(interfaces: [HIDDeviceDescription], confirming: Bool)] = []

    enum Call: Equatable, Sendable {
        case checkAccess
        case requestAccess
        case listInterfaces
        case observe
        case stop
    }

    init() {
        (events, inbox) = AsyncStream.makeStream(of: HIDObserverEvent.self)
    }

    func checkAccess() {
        calls.append(.checkAccess)
        inbox.yield(.access(access))
    }

    func requestAccess() {
        calls.append(.requestAccess)
        if let accessAfterRequest {
            access = accessAfterRequest
        } else if access == .notDetermined {
            access = .granted
        }
        inbox.yield(.access(access))
    }

    func listInterfaces() {
        calls.append(.listInterfaces)
        inbox.yield(.interfaces(interfaces))
    }

    func observe(_ interfaces: [HIDDeviceDescription], confirming: Bool) {
        calls.append(.observe)
        observeRequests.append((interfaces, confirming))
        let outcomes = captureOutcomes.isEmpty ? [.opened] : captureOutcomes.removeFirst()
        inbox.yield(.capture(KeyTestCaptureDecision.resolve(outcomes: outcomes, deviceName: interfaces.first?.productName)))
    }

    func stop() {
        calls.append(.stop)
    }

    // MARK: - Reporting what a keyboard did

    /// Reports the usages currently down, exactly as a HID report is folded into them.
    func press(_ usages: [KeyTestUsage]) {
        inbox.yield(.pressed(usages))
    }

    /// Reports the confirm-by-press answer for one candidate interface.
    func confirm(interface registryID: UInt64) {
        inbox.yield(.confirmed(registryID))
    }

    /// Reports that the observer could not work at all.
    func fail(_ message: String) {
        inbox.yield(.failed(message))
    }
}

// MARK: - HID interface fixtures

extension HIDDeviceDescription {
    /// A USB keyboard's keyboard collection: the HID interface a ZMK keyboard's typing
    /// arrives on.
    static func usbKeyboard(
        registryID: UInt64 = 1001,
        name: String = "RanTemper",
        vendorID: UInt32? = 0x1915,
        productID: UInt32? = 0x52F0,
        locationID: UInt32? = 0x0110_0000
    ) -> HIDDeviceDescription {
        HIDDeviceDescription(
            registryID: registryID,
            productName: name,
            vendorID: vendorID,
            productID: productID,
            locationID: locationID,
            primaryUsagePage: HIDUsage.genericDesktopPage,
            primaryUsage: 0x06
        )
    }

    /// The same keyboard's consumer collection — the interface media keys arrive on, and the
    /// second interface of one physical keyboard.
    static func usbConsumer(
        registryID: UInt64 = 1002,
        name: String = "RanTemper",
        vendorID: UInt32? = 0x1915,
        productID: UInt32? = 0x52F0,
        locationID: UInt32? = 0x0110_0000
    ) -> HIDDeviceDescription {
        HIDDeviceDescription(
            registryID: registryID,
            productName: name,
            vendorID: vendorID,
            productID: productID,
            locationID: locationID,
            primaryUsagePage: HIDUsage.consumerPage,
            primaryUsage: 0x01
        )
    }

    /// Another keyboard on another USB port, with the same vendor and product: the case the
    /// location id exists to exclude.
    static func otherKeyboard(registryID: UInt64 = 2001, locationID: UInt32 = 0x0120_0000) -> HIDDeviceDescription {
        usbKeyboard(registryID: registryID, name: "Lucky65", locationID: locationID)
    }

    /// A HID interface that states no location — a virtual node, or a Bluetooth keyboard's
    /// IOHIDSystem copy.
    static func withoutLocation(registryID: UInt64 = 3001) -> HIDDeviceDescription {
        usbKeyboard(registryID: registryID, locationID: nil)
    }

    /// A Bluetooth keyboard's virtual HID node, as macOS publishes it for the peripheral the
    /// Mac is using: no location id (it hangs off no USB port), the transport a Bluetooth HID
    /// device states, and the keyboard collection.
    ///
    /// The transport is a parameter because macOS does not spell a Bluetooth HID device one way
    /// (`Bluetooth` for a BR/EDR keyboard, `BluetoothLowEnergy` for one over GATT, and
    /// `Bluetooth Low Energy` — with spaces — which a real BLE keyboard reports), and the join
    /// must not depend on which spelling a given node happens to use.
    static func bluetoothKeyboard(
        registryID: UInt64 = 8001,
        name: String = "RanTemper",
        transport: String = "Bluetooth"
    ) -> HIDDeviceDescription {
        HIDDeviceDescription(
            registryID: registryID,
            productName: name,
            vendorID: 0x1915,
            productID: 0x52F0,
            locationID: nil,
            transport: transport,
            primaryUsagePage: HIDUsage.genericDesktopPage,
            primaryUsage: 0x06
        )
    }

    /// A keyboard HID node carrying an explicit transport, for the scoping guard cases: a
    /// keyboard on a cable (`USB`), another app's synthetic keyboard (`Virtual`), or a node that
    /// states no transport at all (`nil`, which is never guessed to be Bluetooth).
    static func keyboardNode(
        registryID: UInt64 = 7001,
        name: String = "Keyboard",
        transport: String?
    ) -> HIDDeviceDescription {
        HIDDeviceDescription(
            registryID: registryID,
            productName: name,
            locationID: nil,
            transport: transport,
            primaryUsagePage: HIDUsage.genericDesktopPage,
            primaryUsage: 0x06
        )
    }

    /// A Bluetooth mouse: a HID node on the same transport that does not carry keystrokes,
    /// and therefore must never become a candidate for the keyboard being tested.
    static func bluetoothMouse(registryID: UInt64 = 9001, name: String = "MX Master") -> HIDDeviceDescription {
        HIDDeviceDescription(
            registryID: registryID,
            productName: name,
            vendorID: 0x046D,
            productID: 0xB034,
            locationID: nil,
            transport: "Bluetooth",
            primaryUsagePage: HIDUsage.genericDesktopPage,
            primaryUsage: 0x02
        )
    }
}

extension USBDeviceIdentity {
    /// The identity a Temper's USB device reports: location id plus vendor/product ids.
    static func keyboard(locationID: UInt32? = 0x0110_0000) -> USBDeviceIdentity {
        USBDeviceIdentity(locationID: locationID, vendorID: 0x1915, productID: 0x52F0)
    }
}

/// The route set the two availability gates produce, named so a test that asserts "every
/// route is open" says *which* routes a session has.
///
/// The Keyboard Test is the one route with no capability gate: it exists in a USB-serial or
/// Bluetooth session (tickets 16 and 17) and is absent in Demo Mode (the banner rule) and in a
/// session with no link. Those files therefore assert one of these lists rather than
/// `AppRoute.allCases`, because "all of them" is not every session's answer.
enum ExpectedRoutes {
    /// Every route a USB-serial session has when the keyboard supports the fork's subsystems.
    static let forkOverUSB: [AppRoute] = [.keymap, .combos, .behaviours, .keyboardTest]

    /// The same four routes over Bluetooth: ticket 17 opened the BLE half of the Keyboard
    /// Test. Kept as its own name beside `forkOverUSB` because the two lists are answers about
    /// different sessions — if one transport changes, the session that changed fails rather
    /// than both hiding behind one constant.
    static let forkOverBluetooth: [AppRoute] = [.keymap, .combos, .behaviours, .keyboardTest]

    /// Demo Mode, and a session with no link: a Synthetic Device has no HID device to test, so
    /// the Keyboard Test has no row at all.
    static let forkWithoutKeyboardTest: [AppRoute] = [.keymap, .combos, .behaviours]

    /// A keyboard without the fork's subsystems on a USB-serial session.
    static let stockOverUSB: [AppRoute] = [.keymap, .keyboardTest]
}
