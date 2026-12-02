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
        XCTAssertEqual(offer.device?.join, .usb(port.usb))
    }

    /// A port whose registry walk found no USB device is still offered — the surface then
    /// says it cannot be scoped, which is a different sentence from "there is no test here".
    func testAPortWithoutUSBIdentityIsStillOfferedSoTheReasonCanBeSaid() {
        let offer = KeyboardTestOffer.of(isDemo: false, link: .serial(.cdcACMKeyboard(usb: nil)))
        XCTAssertTrue(offer.isOffered)
        XCTAssertEqual(offer.device?.join, .usb(nil), "nothing to join on, which the surface states")
    }

    /// Demo Mode is absent, not disabled: a Synthetic Device has no HID device and the banner
    /// rule forbids pretending it does.
    func testDemoModeDoesNotOfferTheKeyboardTest() {
        let offer = KeyboardTestOffer.of(isDemo: true, link: nil)
        XCTAssertEqual(offer, .absentDemoMode)
        XCTAssertFalse(offer.isOffered)
        XCTAssertNil(offer.device)
    }

    /// A Bluetooth session offers the test for its own keyboard. The registry states nothing
    /// that links a HID node to the peripheral the session is editing, so the offer carries no
    /// join key — the confirmation press is the whole of the scoping (ticket 17).
    func testABluetoothSessionOffersTheKeyboardTestForItsOwnKeyboard() {
        let offer = KeyboardTestOffer.of(
            isDemo: false,
            link: .bluetooth(BLEKeyboard(id: UUID(), name: "RanTemper", signalStrength: -50))
        )
        XCTAssertTrue(offer.isOffered)
        XCTAssertEqual(offer.device?.name, "RanTemper")
        XCTAssertEqual(offer.device?.join, .bluetooth)
    }

    // MARK: - The Bluetooth join

    /// The Bluetooth join looks at Bluetooth keyboard interfaces and nothing else: another
    /// keyboard on a cable and a Bluetooth mouse are not this keyboard, and the candidate set
    /// is never "every HID device" (ADR 0004: no global capture).
    func testTheBluetoothJoinOnlyLooksAtBluetoothKeyboardInterfaces() {
        let scoping = HIDScoping.resolve(
            join: .bluetooth,
            interfaces: [
                .usbKeyboard(),
                .bluetoothKeyboard(registryID: 8001),
                .bluetoothKeyboard(registryID: 8002),
                .bluetoothMouse(),
            ]
        )

        guard case .needsConfirmation(let candidates) = scoping else {
            return XCTFail("expected candidates to confirm, got \(scoping)")
        }
        XCTAssertEqual(candidates.map(\.registryID), [8001, 8002])
        XCTAssertFalse(
            scoping.isScoped,
            "nothing in the registry vouches for the peripheral-to-node mapping, so nothing may be scoped before a press"
        )
    }

    /// Even one Bluetooth keyboard node is confirmed by a press. Unlike the USB vendor/product
    /// fallback, there is no fact that narrows a single candidate to *this* peripheral, so a
    /// lone node is not treated as a vouched match.
    func testASingleBluetoothKeyboardNodeStillNeedsAConfirmationPress() {
        let scoping = HIDScoping.resolve(join: .bluetooth, interfaces: [.bluetoothKeyboard()])
        XCTAssertEqual(scoping, .needsConfirmation([.bluetoothKeyboard()]))
        XCTAssertFalse(scoping.isScoped)
    }

    /// macOS does not spell a Bluetooth HID device one way. A real RanTemper over BLE states
    /// `Transport = "Bluetooth Low Energy"` — with spaces — while a BR/EDR keyboard states
    /// `Bluetooth` and the registry's enum spelling is `BluetoothLowEnergy`. All three are this
    /// join's transport, and none may depend on another being absent.
    func testEverySpellingOfTheBluetoothTransportJoins() {
        let spellings = [
            "Bluetooth",
            "BluetoothLowEnergy",
            "Bluetooth Low Energy",
            "bluetooth low energy",
        ]
        for transport in spellings {
            let scoping = HIDScoping.resolve(
                join: .bluetooth,
                interfaces: [.bluetoothKeyboard(registryID: 8001, transport: transport)]
            )
            guard case .needsConfirmation(let candidates) = scoping else {
                return XCTFail("\(transport) was not recognised as a Bluetooth HID node: \(scoping)")
            }
            XCTAssertEqual(candidates.map(\.registryID), [8001], "\(transport)")
        }
    }

    /// The Bluetooth rule stays narrow: a node that states no transport is not guessed to be
    /// Bluetooth, and neither is a keyboard on a cable or another app's virtual keyboard — even
    /// one whose transport merely *mentions* Bluetooth. The match is the transport's whole
    /// normalised name, not a substring: "Virtual Bluetooth" is still a virtual node.
    func testANodeWithoutABluetoothTransportIsNeverACandidate() {
        for transport in [nil, "USB", "Virtual", "Virtual Bluetooth"] as [String?] {
            let node = HIDDeviceDescription.keyboardNode(registryID: 8101, transport: transport)
            let stated = transport ?? "no transport"

            XCTAssertFalse(node.isBluetooth, "\(stated) is not a Bluetooth transport")
            XCTAssertEqual(
                HIDScoping.resolve(join: .bluetooth, interfaces: [node]),
                .noBluetoothInterface,
                "\(stated) must not enter the candidate set"
            )
        }
    }

    /// A keyboard macOS publishes no HID node for — paired with another Mac, paired with
    /// nothing, or switched to another host — is stated honestly rather than shown as an
    /// empty test.
    func testAKeyboardWithNoBluetoothHIDNodeIsAbsentRatherThanEmpty() {
        XCTAssertEqual(
            HIDScoping.resolve(join: .bluetooth, interfaces: [.usbKeyboard(), .bluetoothMouse()]),
            .noBluetoothInterface
        )
        XCTAssertEqual(HIDScoping.resolve(join: .bluetooth, interfaces: []), .noBluetoothInterface)
    }

    /// A serial port whose USB identity is unknown still reports the USB sentence, not the
    /// Bluetooth one: the join the session offered decides which absence is true.
    func testAUSBJoinWithNoIdentityStillCannotIdentifyThePort() {
        XCTAssertEqual(HIDScoping.resolve(join: .usb(nil), interfaces: [.usbKeyboard()]), .cannotIdentifyPort)
        XCTAssertEqual(
            HIDScoping.resolve(join: .usb(.keyboard()), interfaces: [.usbKeyboard()]).interfaces.map(\.registryID),
            [1001]
        )
    }

    // MARK: - What the sidebar draws

    /// The row is drawn where the surface exists, and not where it does not — the difference
    /// between "absent" and "disabled with a reason".
    func testTheSidebarDrawsTheRowOnlyWhereTheSurfaceExists() {
        let offered = SidebarRoutes(
            availability: RouteAvailability(
                keyboardTest: .offered(.usb(name: "RanTemper", identity: .keyboard()))
            )
        )
        XCTAssertEqual(offered.rows(in: .editor), AppRoute.allCases)
        XCTAssertTrue(offered.isSelectable(.keyboardTest))

        // A Bluetooth session draws the same row: ticket 17 opened the offer, so the row is
        // present rather than disabled.
        let bluetooth = SidebarRoutes(
            availability: RouteAvailability(keyboardTest: .offered(.bluetooth(name: "RanTemper")))
        )
        XCTAssertEqual(bluetooth.rows(in: .editor), AppRoute.allCases)
        XCTAssertTrue(bluetooth.isSelectable(.keyboardTest))
        XCTAssertEqual(bluetooth.selected(.keyboardTest), .keyboardTest)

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
