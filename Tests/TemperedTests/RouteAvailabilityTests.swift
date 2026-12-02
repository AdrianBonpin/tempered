import XCTest
@testable import Tempered

/// Route availability is the app's whole feature-detection story in one type:
/// a route opens because the keyboard proved it has the subsystem, and closes
/// because the keyboard said it does not. Nothing here consults a version, and
/// nothing here is allowed to open a route on absence of evidence.
final class RouteAvailabilityTests: XCTestCase {
    private func capabilities(
        combos: ProbedCapabilities.Support = .unprobed,
        customBehaviors: ProbedCapabilities.Support = .unprobed
    ) -> ProbedCapabilities {
        var probed = ProbedCapabilities()
        probed.combos = combos
        probed.customBehaviors = customBehaviors
        return probed
    }

    // MARK: - Fresh session

    func testAFreshSessionOpensOnlyTheKeymap() {
        let availability = RouteAvailability()
        XCTAssertTrue(availability.isEnabled(.keymap), "every ZMK Studio keyboard has a keymap")
        XCTAssertFalse(availability.isEnabled(.combos), "nothing was probed, so nothing is assumed")
        XCTAssertFalse(availability.isEnabled(.behaviours))
        XCTAssertEqual(availability.enabledRoutes, [.keymap])
    }

    func testUnprobedRoutesSayTheyAreUnconfirmedRatherThanUnavailable() {
        let availability = RouteAvailability()
        XCTAssertEqual(availability.unavailability(of: .combos), .notConfirmed)
        XCTAssertEqual(availability.unavailability(of: .behaviours), .notConfirmed)
        XCTAssertNil(availability.unavailability(of: .keymap))
        XCTAssertEqual(RouteUnavailability.notConfirmed.badge, "Not confirmed")
    }

    // MARK: - Stock persona / real stock keyboard

    func testStockKeyboardClosesBothForkOnlyRoutes() {
        // What the stock persona's RPC_NOT_FOUND answers produce.
        let availability = RouteAvailability(capabilities: capabilities(combos: .unsupported, customBehaviors: .unsupported))
        XCTAssertTrue(availability.isEnabled(.keymap))
        XCTAssertFalse(availability.isEnabled(.combos), "stock ZMK Studio has no combos subsystem")
        XCTAssertFalse(availability.isEnabled(.behaviours), "stock ZMK Studio has no custom behaviours")
        XCTAssertEqual(availability.enabledRoutes, [.keymap])
        XCTAssertEqual(availability.unavailability(of: .combos), .notOnThisKeyboard)
        XCTAssertEqual(availability.unavailability(of: .behaviours), .notOnThisKeyboard)
        XCTAssertEqual(RouteUnavailability.notOnThisKeyboard.badge, "Unavailable")
    }

    // MARK: - Temper persona / fork keyboard

    /// Two gates, two answers: capability decides the fork-only routes, and the session's
    /// offer decides whether the Keyboard Test's row exists at all.
    func testATemperKeyboardOverUSBHasEveryRoute() {
        let availability = RouteAvailability(
            capabilities: capabilities(combos: .supported, customBehaviors: .supported),
            keyboardTest: .offered(.usb(name: "RanTemper", identity: .keyboard()))
        )
        for route in AppRoute.allCases {
            XCTAssertTrue(availability.isEnabled(route), "\(route) should be open on the fork")
        }
        XCTAssertNil(availability.unavailability(of: .combos))
        XCTAssertNil(availability.unavailability(of: .behaviours))
        XCTAssertEqual(availability.enabledRoutes, ExpectedRoutes.forkOverUSB)
    }

    /// A Bluetooth session now offers all four routes: ticket 17 opened the offer by scoping the
    /// test to the keyboard's Bluetooth HID node, confirmed by a press.
    func testABluetoothSessionOffersEveryRoute() {
        let availability = RouteAvailability(
            capabilities: capabilities(combos: .supported, customBehaviors: .supported),
            keyboardTest: .offered(.bluetooth(name: "RanTemper"))
        )
        XCTAssertTrue(availability.isEnabled(.keyboardTest))
        XCTAssertNil(availability.unavailability(of: .keyboardTest))
        XCTAssertEqual(availability.enabledRoutes, ExpectedRoutes.forkOverBluetooth)
    }

    /// The same keyboard in Demo Mode and in a session with no link: the fork-only routes open
    /// and the Keyboard Test's row is absent, not disabled — a row with a reason would imply the
    /// person could change something, and a Synthetic Device has no HID device to test.
    func testTheKeyboardTestIsAbsentWhereTheSessionDoesNotOfferIt() {
        let temper = capabilities(combos: .supported, customBehaviors: .supported)
        for offer in [KeyboardTestOffer.absentDemoMode, .absentNoSession] {
            let availability = RouteAvailability(capabilities: temper, keyboardTest: offer)
            XCTAssertFalse(availability.isEnabled(.keyboardTest))
            XCTAssertEqual(availability.enabledRoutes, ExpectedRoutes.forkWithoutKeyboardTest)
            XCTAssertNil(
                availability.unavailability(of: .keyboardTest),
                "an absent route gets no badge: it is not drawn at all"
            )
        }
    }

    // MARK: - The capabilities are independent

    func testCombosSupportDoesNotImplyBehaviourSupport() {
        // A firmware could ship one fork-only subsystem and not the other; the
        // routes must follow each probe separately.
        let combosOnly = RouteAvailability(capabilities: capabilities(combos: .supported, customBehaviors: .unsupported))
        XCTAssertTrue(combosOnly.isEnabled(.combos))
        XCTAssertFalse(combosOnly.isEnabled(.behaviours))

        let behavioursOnly = RouteAvailability(capabilities: capabilities(combos: .unsupported, customBehaviors: .supported))
        XCTAssertFalse(behavioursOnly.isEnabled(.combos))
        XCTAssertTrue(behavioursOnly.isEnabled(.behaviours))
    }

    // MARK: - Selection

    /// The shipping path, not a helper beside it: `SidebarRoutes.selected(_:)` is what the
    /// editor calls when a click lands and when capabilities change, and it is the only place
    /// a selection is normalised. It holds both gates — a route that closes falls back to
    /// Keymap, and so does a row this session does not draw at all.
    func testSelectionFallsBackToTheKeymapWhenARouteCloses() {
        let stock = SidebarRoutes(
            availability: RouteAvailability(
                capabilities: capabilities(combos: .unsupported, customBehaviors: .unsupported)
            )
        )
        XCTAssertEqual(stock.selected(.combos), .keymap)
        XCTAssertEqual(stock.selected(.behaviours), .keymap)
        XCTAssertEqual(stock.selected(.keymap), .keymap)

        let temper = SidebarRoutes(
            availability: RouteAvailability(
                capabilities: capabilities(combos: .supported, customBehaviors: .supported)
            )
        )
        XCTAssertEqual(temper.selected(.combos), .combos)
        XCTAssertEqual(temper.selected(.behaviours), .behaviours)
    }

    /// The second gate the old helper lacked: a route this session does not draw is not
    /// somewhere a selection may land, even though nothing about the keyboard closed it.
    func testSelectionFallsBackWhenTheRouteIsNotDrawn() {
        let capabilities = capabilities(combos: .supported, customBehaviors: .supported)

        let demo = SidebarRoutes(availability: RouteAvailability(capabilities: capabilities, keyboardTest: .absentDemoMode))
        XCTAssertEqual(demo.selected(.keyboardTest), .keymap)

        let usb = SidebarRoutes(
            availability: RouteAvailability(
                capabilities: capabilities,
                keyboardTest: .offered(.usb(name: "RanTemper", identity: .keyboard()))
            )
        )
        XCTAssertEqual(usb.selected(.keyboardTest), .keyboardTest)
    }

    // MARK: - Copy

    func testClosedRoutesExplainThemselvesWithoutInventingACapability() {
        let unsupported = RouteUnavailability.notOnThisKeyboard.explanation(for: .combos)
        XCTAssertTrue(unsupported.contains("not found"), "the copy names the probe's answer")
        XCTAssertTrue(unsupported.contains("keymap"), "the copy says what still works")

        let behaviours = RouteUnavailability.notOnThisKeyboard.explanation(for: .behaviours)
        XCTAssertTrue(behaviours.contains("not found"))

        // ADR 0002: the app can never say "your firmware is too old". No
        // user-facing route copy may mention a version.
        for route in AppRoute.allCases {
            for unavailability in [RouteUnavailability.notOnThisKeyboard, .notConfirmed] {
                let copy = unavailability.explanation(for: route).lowercased()
                XCTAssertFalse(copy.contains("version"), "\(unavailability) copy for \(route) must not talk about versions")
                XCTAssertFalse(copy.contains("too old"), "\(unavailability) copy for \(route) must not talk about age")
            }
        }
    }

    func testRoutesMapOntoTheProtocolsSubsystems() {
        XCTAssertEqual(AppRoute.keymap.subsystem, .keymap)
        XCTAssertEqual(AppRoute.combos.subsystem, .combos)
        XCTAssertEqual(AppRoute.behaviours.subsystem, .behaviors)

        XCTAssertNil(AppRoute.keymap.requiredCapability)
        XCTAssertEqual(AppRoute.combos.requiredCapability, .combos)
        XCTAssertEqual(AppRoute.behaviours.requiredCapability, .customBehaviors)
    }

    func testEveryRouteHasSidebarCopy() {
        for route in AppRoute.allCases {
            XCTAssertFalse(route.title.isEmpty)
            XCTAssertFalse(route.symbolName.isEmpty)
        }
        XCTAssertEqual(
            AppRoute.allCases.map(\.title),
            ["Keymap", "Combos", "Behaviours", "Keyboard Test"]
        )
    }
}
