import XCTest
@testable import Tempered

/// Scoping and the offer: which HID interface belongs to the session's keyboard, and when
/// the Editor section offers the surface at all.
///
/// Both are decisions over registry facts, so both are proven without a USB device — and
/// both are about honesty rather than convenience: a test that watched the wrong keyboard
/// would be worse than no test, and a row in Demo Mode would break the banner rule.
final class KeyTestScopingTests: XCTestCase {
    // MARK: - The join

    /// The location id is the join: the two interfaces on the session's USB device are the
    /// keyboard, and a second keyboard with identical vendor and product ids is excluded.
    func testTheJoinIsTheLocationIDSAndNotTheVendorAndProductIDs() {
        let scoping = HIDScoping.resolve(
            port: .keyboard(),
            interfaces: [.usbKeyboard(), .usbConsumer(), .otherKeyboard()]
        )

        XCTAssertEqual(scoping.interfaces.map(\.registryID), [1001, 1002])
        XCTAssertTrue(scoping.isScoped)
    }

    /// **Scoped by construction** is the whole point: one keyboard's incident is not another
    /// keyboard's, so a device on a different port cannot contribute a keystroke.
    func testAnotherKeyboardsInterfaceIsNeverScoped() {
        let scoping = HIDScoping.resolve(port: .keyboard(), interfaces: [.otherKeyboard()])
        XCTAssertEqual(scoping, .noInterface)
    }

    /// A USB device with no HID interface at all is stated, not silently unwatched.
    func testADeviceWithNoHIDInterfaceIsAbsentRatherThanScoped() {
        XCTAssertEqual(HIDScoping.resolve(port: .keyboard(), interfaces: []), .noInterface)
    }

    /// A port that reported no USB identity has nothing to join on. This is the honest
    /// refusal: the alternative is a device-blind capture, which ADR 0004 forbids.
    func testAPortWithNoUSBIdentityCannotBeJoined() {
        XCTAssertEqual(HIDScoping.resolve(port: nil, interfaces: [.usbKeyboard()]), .cannotIdentifyPort)
        XCTAssertEqual(
            HIDScoping.resolve(port: USBDeviceIdentity(), interfaces: [.usbKeyboard()]),
            .cannotIdentifyPort,
            "an identity that states nothing is not an identity"
        )
    }

    /// No location id, but vendor and product ids: the designed fallback. Several matches are
    /// candidates for a press to confirm, and exactly one is already unambiguous.
    func testWithoutALocationIDSeveralMatchingInterfacesAreCandidates() {
        let identity = USBDeviceIdentity(locationID: nil, vendorID: 0x1915, productID: 0x52F0)

        let several = HIDScoping.resolve(
            port: identity,
            interfaces: [.withoutLocation(registryID: 3001), .withoutLocation(registryID: 3002)]
        )
        guard case .needsConfirmation(let candidates) = several else {
            return XCTFail("expected candidates to confirm, got \(several)")
        }
        XCTAssertEqual(candidates.map(\.registryID), [3001, 3002])

        let one = HIDScoping.resolve(port: identity, interfaces: [.withoutLocation(registryID: 3001)])
        XCTAssertEqual(one.interfaces.map(\.registryID), [3001])
    }

    /// A location id that agrees but vendor/product ids that do not is not this device: a
    /// stale entry, or a hub. The join refuses rather than guessing.
    func testALocationMatchWithDisagreeingVendorIDsIsRejected() {
        let identity = USBDeviceIdentity(locationID: 0x0110_0000, vendorID: 0x1234, productID: 0x52F0)
        XCTAssertEqual(HIDScoping.resolve(port: identity, interfaces: [.usbKeyboard()]), .noInterface)
    }

    /// A device that states no vendor id is still joinable by location: absence is not a
    /// mismatch.
    func testAnAbsentVendorIDDoesNotBreakTheLocationJoin() {
        let identity = USBDeviceIdentity(locationID: 0x0110_0000, vendorID: nil, productID: nil)
        XCTAssertEqual(HIDScoping.resolve(port: identity, interfaces: [.usbKeyboard()]).interfaces.count, 1)
    }

    // MARK: - The offer

    /// Offered for a USB-serial session, scoped by the port's own USB identity.
    func testAUSBSerialSessionOffersTheKeyboardTest() {
        let port = SerialPort.cdcACMKeyboard()
        let offer = KeyboardTestOffer.of(isDemo: false, link: .serial(port))

        XCTAssertTrue(offer.isOffered)
        XCTAssertEqual(offer.device?.name, "RanTemper")
        XCTAssertEqual(offer.device?.identity, port.usb)
    }

    /// A port whose registry walk found no USB device is still offered — the surface then
    /// says it cannot be scoped, which is a different sentence from "there is no test here".
    func testAPortWithoutUSBIdentityIsStillOfferedSoTheReasonCanBeSaid() {
        let offer = KeyboardTestOffer.of(isDemo: false, link: .serial(.cdcACMKeyboard(usb: nil)))
        XCTAssertTrue(offer.isOffered)
        XCTAssertNil(offer.device?.identity)
    }

    /// Demo Mode is absent, not disabled: a Synthetic Device has no HID device and the banner
    /// rule forbids pretending it does.
    func testDemoModeDoesNotOfferTheKeyboardTest() {
        let offer = KeyboardTestOffer.of(isDemo: true, link: nil)
        XCTAssertEqual(offer, .absentDemoMode)
        XCTAssertFalse(offer.isOffered)
        XCTAssertNil(offer.device)
    }

    /// Bluetooth is absent too: ticket 16 is the USB half, and a test scoped by a guess would
    /// be worse than no test.
    func testABluetoothSessionDoesNotOfferTheKeyboardTestYet() {
        let offer = KeyboardTestOffer.of(
            isDemo: false,
            link: .bluetooth(BLEKeyboard(id: UUID(), name: "RanTemper", signalStrength: nil))
        )
        XCTAssertEqual(offer, .absentOverBluetooth)
        XCTAssertFalse(offer.isOffered)
    }

    // MARK: - What the sidebar draws

    /// The row is drawn where the surface exists, and not where it does not — the difference
    /// between "absent" and "disabled with a reason".
    func testTheSidebarDrawsTheRowOnlyWhereTheSurfaceExists() {
        let offered = SidebarRoutes(
            availability: RouteAvailability(
                keyboardTest: .offered(USBKeyboardDevice(name: "RanTemper", identity: .keyboard()))
            )
        )
        XCTAssertEqual(offered.rows(in: .editor), AppRoute.allCases)
        XCTAssertTrue(offered.isSelectable(.keyboardTest))

        let demo = SidebarRoutes(availability: RouteAvailability(keyboardTest: .absentDemoMode))
        XCTAssertEqual(demo.rows(in: .editor), [.keymap, .combos, .behaviours])
        XCTAssertFalse(demo.draws(.keyboardTest))
        // And a selection that outlived its session lands on the Keymap rather than on a pane
        // that is not drawn.
        XCTAssertEqual(demo.selected(.keyboardTest), .keymap)
    }

    /// The Keyboard Test is not a protocol subsystem and has no capability gate: it reads the
    /// platform's HID side instead (ADR 0004).
    func testTheKeyboardTestHasNoSubsystemAndNoCapability() {
        XCTAssertNil(AppRoute.keyboardTest.subsystem)
        XCTAssertNil(AppRoute.keyboardTest.requiredCapability)
        XCTAssertEqual(AppRoute.keyboardTest.title, "Keyboard Test")
        // Everyone else keeps theirs.
        XCTAssertEqual(AppRoute.keymap.subsystem, .keymap)
        XCTAssertEqual(AppRoute.behaviours.requiredCapability, .customBehaviors)
    }
}
