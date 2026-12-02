import XCTest
@testable import Tempered

/// The client's own validation of a combo — the ticket's core, because the
/// firmware has none.
///
/// The device is the evidence for why this exists: `SyntheticDeviceComboTests`
/// pins that `timeout_ms`, `require_prior_idle_ms` and `layers` are stored **as
/// sent** (an out-of-range timeout, a prior-idle below its −1 floor, a mask naming
/// layers the keyboard does not have), and that an `add_combo` flattens every
/// conversion failure into one `INVALID_PARAMETERS`. So a client that leaned on the
/// keyboard would write nonsense and be told nothing useful. These tests pin each
/// rule, its boundary, and the one rule that has two halves — `layers`: **zero means
/// every layer**, and any other mask may only name the keymap's own layers.
final class ComboValidationTests: XCTestCase {
    /// The bounds a Temper reports: 36 key positions, seven bound layers (ids 0…6),
    /// four keys per combo.
    private let bounds = ComboBounds(
        keyPositionCount: TemperProfile.keyPositionCount,
        layerIDs: TemperProfile.stockLayers().map(\.id),
        maxKeysPerCombo: Int(TemperForkPool.comboMaxKeys)
    )

    // MARK: - The chord

    func testAComboNeedsAtLeastOneKeyPosition() {
        let issues = ComboValidation.issues(in: combo(positions: []), bounds: bounds)
        XCTAssertEqual(issues.map(\.field), [.keyPositions])
        XCTAssertTrue(
            issues[0].message.contains("at least one key position"),
            "the refusal explains itself: \(issues[0].message)"
        )
    }

    func testAChordWiderThanTheKeyboardTakesIsRefused() {
        // The keyboard says four; five is a write it answers INVALID_PARAMETERS for
        // (via an add) or INVALID_LOCATION for (via a set), with no clue which key
        // was the problem.
        let issues = ComboValidation.issues(in: combo(positions: [0, 1, 2, 3, 4]), bounds: bounds)
        XCTAssertEqual(issues.map(\.field), [.keyPositions])
        XCTAssertTrue(
            issues[0].message.contains("at most 4 keys; 5 were chosen"),
            "the message carries both numbers: \(issues[0].message)"
        )

        XCTAssertTrue(
            ComboValidation.issues(in: combo(positions: [0, 1, 2, 3]), bounds: bounds).isEmpty,
            "exactly the reported maximum is legal"
        )
    }

    func testAChordWhoseKeysAreNotOnTheLayoutIsRefused() {
        let offLayout = combo(positions: [0, TemperProfile.keyPositionCount])
        let issues = ComboValidation.issues(in: offLayout, bounds: bounds)
        XCTAssertEqual(issues.map(\.field), [.keyPositions])
        XCTAssertTrue(
            issues[0].message.contains("Key position \(TemperProfile.keyPositionCount) is not on this keyboard's layout"),
            "the message names the position and the layout's range: \(issues[0].message)"
        )
    }

    /// A device that reports a wider chord than the wire's fixed array can carry
    /// must not make the client offer one the encoder cannot produce.
    func testTheWireArrayCapacityCapsWhateverTheDeviceReports() {
        XCTAssertEqual(
            ComboBounds(keyPositionCount: 36, layerIDs: [0], maxKeysPerCombo: 32).maximumKeyCount,
            ComboBounds.wireKeyPositionCapacity
        )
        XCTAssertEqual(
            ComboBounds(keyPositionCount: 36, layerIDs: [0], maxKeysPerCombo: 2).maximumKeyCount,
            2,
            "a device's own smaller limit still wins"
        )
        XCTAssertEqual(
            Int(TemperForkPool.comboKeyPositionLimit),
            ComboBounds.wireKeyPositionCapacity,
            "the wire's ZMK_COMBO_MAX_KEYS is one number, whichever file names it"
        )
    }

    // MARK: - The chord window

    func testTheChordWindowIsRefusedOutsideItsRailsIncludingBelowZero() {
        // The firmware stores 60_000 verbatim (`SyntheticDeviceComboTests`), so this
        // is the only check the field ever gets.
        let tooLong = ComboValidation.issues(in: combo(timeout: 60_000), bounds: bounds)
        XCTAssertEqual(tooLong.map(\.field), [.timeoutMs])
        XCTAssertTrue(
            tooLong[0].message.contains("60000 ms was given"),
            "the refusal names the number that was typed: \(tooLong[0].message)"
        )

        let negative = ComboValidation.issues(in: combo(timeout: -1), bounds: bounds)
        XCTAssertEqual(negative.map(\.field), [.timeoutMs])
        XCTAssertTrue(negative[0].message.contains("0…5000"))
    }

    func testTheChordWindowAcceptsBothOfItsBoundaries() {
        XCTAssertTrue(ComboValidation.issues(in: combo(timeout: 0), bounds: bounds).isEmpty)
        XCTAssertTrue(ComboValidation.issues(in: combo(timeout: 5000), bounds: bounds).isEmpty)
        XCTAssertEqual(
            ComboValidation.issues(in: combo(timeout: 5001), bounds: bounds).count,
            1,
            "one millisecond past the rail is outside it"
        )
    }

    // MARK: - Require prior idle

    func testRequirePriorIdleAcceptsMinusOneAsDisabledAndRefusesBelowIt() {
        XCTAssertTrue(
            ComboValidation.issues(in: combo(priorIdle: -1), bounds: bounds).isEmpty,
            "−1 is disabled and must never be treated as out of range"
        )
        XCTAssertTrue(ComboValidation.issues(in: combo(priorIdle: 0), bounds: bounds).isEmpty)
        XCTAssertTrue(ComboValidation.issues(in: combo(priorIdle: 5000), bounds: bounds).isEmpty)

        let belowFloor = ComboValidation.issues(in: combo(priorIdle: -500), bounds: bounds)
        XCTAssertEqual(belowFloor.map(\.field), [.requirePriorIdleMs])
        XCTAssertTrue(
            belowFloor[0].message.contains("−1 means disabled"),
            "the message says what −1 is for: \(belowFloor[0].message)"
        )
        XCTAssertTrue(
            belowFloor[0].message.contains("−500 ms was given"),
            "and it names the value the device would have stored: \(belowFloor[0].message)"
        )
    }

    // MARK: - The layer mask, both halves

    func testAZeroLayerMaskMeansEveryLayerAndIsAlwaysLegal() {
        // The half that a naive "a mask must name a layer" rule gets wrong: zero is
        // not the empty set, it is the unrestricted case, and it is what a new combo
        // starts with. The device stores 0 as sent and treats it as all layers.
        XCTAssertTrue(combo(layers: 0).layers == 0)
        XCTAssertTrue(
            ComboValidation.issues(in: combo(layers: 0), bounds: bounds).isEmpty,
            "every layer is not a mask that names nothing"
        )
        XCTAssertTrue(ComboValidation.maskableBits(of: 0).isEmpty, "…even though its bits are empty")
    }

    func testAMaskNamingTheKeymapsOwnLayersIsLegal() {
        for mask: UInt32 in [1, 0b10, 0b11, 0b111_1111] {
            XCTAssertTrue(
                ComboValidation.issues(in: combo(layers: mask), bounds: bounds).isEmpty,
                "layers 0…6 are reported by the keymap, so mask 0b\(String(mask, radix: 2)) is fine"
            )
        }
    }

    func testAMaskNamingALayerTheKeyboardDoesNotHaveIsRefused() {
        // A Reserved Layer is not a layer until it is created: the keymap reports
        // ids 0…6, so bit 7 names nothing this combo could ever fire on.
        let reserved = UInt32(1) << TemperProfile.reservedLayerIDs[0]
        let issues = ComboValidation.issues(in: combo(layers: reserved), bounds: bounds)
        XCTAssertEqual(issues.map(\.field), [.layers])
        XCTAssertTrue(
            issues[0].message.contains("layers this keyboard does not have"),
            "the refusal says what is wrong with the mask: \(issues[0].message)"
        )

        // The mask a device would have stored and then never fired on, verbatim
        // ("layers this keymap does not have" in the device's own tests).
        let nonsense = ComboValidation.issues(in: combo(layers: 0xFFFF_FFFF), bounds: bounds)
        XCTAssertEqual(nonsense.map(\.field), [.layers])
    }

    func testALayerAboveTheMasksWidthIsLeftAloneRatherThanRefusingEveryMask() {
        // A keyboard numbering a layer 32 or above has an id no 32-bit mask can
        // name. Nothing here can be validated against it, and refusing every mask
        // on such a keyboard would make the route unusable.
        let wide = ComboBounds(keyPositionCount: 36, layerIDs: [0, 40], maxKeysPerCombo: 4)
        XCTAssertEqual(wide.maskableLayerIDs, [0])
        XCTAssertTrue(ComboValidation.issues(in: combo(layers: 0b1), bounds: wide).isEmpty)
        XCTAssertEqual(ComboBounds.mask(ofLayer: 40), 0, "no bit can name it")
    }

    // MARK: - Several fields at once

    func testEveryOffendingFieldIsReportedInReadingOrder() {
        let wrong = ComboValue(
            keyPositions: [],
            binding: TemperBinding.kp(.a).proto.asValue,
            layers: UInt32(1) << 9,
            timeoutMs: 9_000,
            requirePriorIdleMs: -7,
            slowRelease: true
        )

        XCTAssertEqual(
            ComboValidation.issues(in: wrong, bounds: bounds).map(\.field),
            [.keyPositions, .timeoutMs, .requirePriorIdleMs, .layers],
            "the chord, then the settings in the order the form shows them"
        )
    }

    func testAValidComboHasNoIssues() {
        let valid = ComboValue(
            keyPositions: [3, 4],
            binding: TemperBinding.kp(.escape).proto.asValue,
            layers: 0,
            timeoutMs: 50,
            requirePriorIdleMs: -1,
            slowRelease: false
        )
        XCTAssertTrue(ComboValidation.issues(in: valid, bounds: bounds).isEmpty)
    }

    func testTheFirmwaresDefaultsAreInsideEveryRule() {
        // The combo a new one starts as must not be born refused: these numbers are
        // the firmware's own devicetree defaults.
        XCTAssertTrue(ComboBounds.timeoutMsRange.contains(ComboValue.standard.timeoutMs))
        XCTAssertTrue(ComboBounds.requirePriorIdleMsRange.contains(ComboValue.standard.requirePriorIdleMs))
        XCTAssertEqual(ComboValue.standard.layers, 0, "a new combo is active on every layer")
        XCTAssertFalse(ComboValue.standard.slowRelease)
    }

    // MARK: - Builders

    private func combo(
        positions: [Int] = [0, 1],
        timeout: Int32 = ComboValue.standard.timeoutMs,
        priorIdle: Int32 = ComboValue.standard.requirePriorIdleMs,
        layers: UInt32 = 0
    ) -> ComboValue {
        ComboValue(
            keyPositions: positions,
            binding: TemperBinding.kp(.a).proto.asValue,
            layers: layers,
            timeoutMs: timeout,
            requirePriorIdleMs: priorIdle,
            slowRelease: false
        )
    }
}

extension Zmk_Keymap_BehaviorBinding {
    /// The plain-value form of a test's binding, so a fixture reads like the device's
    /// own `&kp A`.
    var asValue: BindingValue { BindingValue(self) }
}
