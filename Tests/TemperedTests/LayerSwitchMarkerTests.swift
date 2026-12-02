import XCTest
@testable import Tempered

/// Which keys switch layers, which layer each one opens, and which keys hold the
/// layer on screen open — the three facts ticket 07 draws and ticket 16 reuses.
///
/// The expectations are written out by hand against the Temper's own keymap
/// (`TemperProfile.stockLayers`, transcribed from `config/temper.keymap`), so a bug
/// in the classification cannot make its own test agree with it:
///
/// | layer | key | binding | what the marker says |
/// | --- | --- | --- | --- |
/// | KEY | 30 | `&lt 1 ESCAPE` | Layer Tap, holds CTL open |
/// | KEY | 31 | `&lt 2 TAB` | Layer Tap, holds NAV open |
/// | KEY | 34 | `&lt 3 BACKSPACE` | Layer Tap, holds NUM open |
/// | KEY | 35 | `&lt 4 DELETE` | Layer Tap, holds FUN open |
/// | CTL | 29 | `&tog 5` | no marker: a toggle latches a layer, it does not hold one |
/// | FPS | 31 | `&mo 6` | Momentary Layer, holds FRG open |
///
/// Nothing here reads a behaviour **id**: the classification is the device's own
/// display name, for the reason `BindingPhrase` gives — a keyboard may number its
/// behaviours differently, and `&lt` is "Layer Tap" on every ZMK keyboard.
final class LayerSwitchMarkerTests: XCTestCase {
    // MARK: - Fixtures

    /// The behaviour table the canvas labels keycaps from, hand-written for the ids
    /// the Temper's keymap uses. Ids are the profile's, names are the firmware's.
    private static let behaviours: [UInt32: BehaviourDescriptor] = [
        0: BehaviourDescriptor(id: 0, displayName: "Key Press", parameterKinds: [.usage]),
        1: BehaviourDescriptor(id: 1, displayName: "None", parameterKinds: []),
        2: BehaviourDescriptor(id: 2, displayName: "Transparent", parameterKinds: []),
        3: BehaviourDescriptor(id: 3, displayName: "Momentary Layer", parameterKinds: [.layer]),
        4: BehaviourDescriptor(id: 4, displayName: "Toggle Layer", parameterKinds: [.layer]),
        5: BehaviourDescriptor(id: 5, displayName: "To Layer", parameterKinds: [.layer]),
        6: BehaviourDescriptor(id: 6, displayName: "Layer Tap", parameterKinds: [.layer, .usage]),
        7: BehaviourDescriptor(id: 7, displayName: "Mod Tap", parameterKinds: [.usage, .usage]),
        8: BehaviourDescriptor(id: 8, displayName: "Sticky Key", parameterKinds: [.usage]),
        9: BehaviourDescriptor(id: 9, displayName: "Sticky Layer", parameterKinds: [.layer]),
        12: BehaviourDescriptor(id: 12, displayName: "Studio Unlock", parameterKinds: []),
    ]

    /// The Temper's stock keymap and behaviour table, in the canvas's own value.
    private func temperDocument() -> KeymapDocument {
        KeymapDocument(
            layers: TemperProfile.stockLayers().map { layer in
                KeymapLayer(
                    id: layer.id,
                    name: layer.name,
                    bindings: layer.bindings.map(BindingValue.init)
                )
            },
            availableLayers: 4,
            maxLayerNameLength: 32,
            layoutName: "Default Layout",
            geometry: KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init)),
            behaviours: Self.behaviours,
            modifierDisplay: .appDefault
        )
    }

    /// A one-layer document holding one binding, for the shapes the Temper does not
    /// happen to carry.
    private func document(
        bindings: [BindingValue],
        named layerNames: [UInt32: String] = [0: "KEY", 1: "CTL", 2: "NAV"],
        behaviours: [UInt32: BehaviourDescriptor] = LayerSwitchMarkerTests.behaviours
    ) -> KeymapDocument {
        KeymapDocument(
            layers: layerNames.keys.sorted().map { id in
                KeymapLayer(
                    id: id,
                    name: layerNames[id] ?? "",
                    bindings: id == 0 ? bindings : []
                )
            },
            availableLayers: 0,
            maxLayerNameLength: 32,
            layoutName: "Test Layout",
            geometry: KeymapGeometry(keys: []),
            behaviours: behaviours,
            modifierDisplay: .appDefault
        )
    }

    // MARK: - Classification: what is marked

    /// The base layer's four thumb keys are the layer keys, and each names the layer
    /// its hold opens — read from the keymap, not from a table.
    func testTheBaseLayersThumbKeysAreMarkedWithTheLayerTheyOpen() {
        let document = temperDocument()
        let switches = document.layerSwitches

        XCTAssertEqual(
            switches.markers(onLayer: 0).map(\.position),
            [30, 31, 34, 35],
            "the Temper's layer keys are its four layer-tap thumbs"
        )
        XCTAssertEqual(
            switches.markers(onLayer: 0).map(\.kind),
            [.layerTap, .layerTap, .layerTap, .layerTap],
            "all four are &lt: a layer held, a key tapped"
        )
        XCTAssertEqual(
            switches.markers(onLayer: 0).map(\.opensLayerID),
            [1, 2, 3, 4],
            "each names the layer it opens: the same ids the keymap writes"
        )
        XCTAssertEqual(
            switches.markers(onLayer: 0).map(\.opensLayerLabel),
            ["CTL", "NAV", "NUM", "FUN"],
            "a marker says the layer's display name, because that is what the strip lists"
        )
    }

    /// A marked key is marked on the layer its binding lives on, and nowhere else:
    /// the same position on another layer is a different binding.
    func testAMomentaryLayerKeyIsMarkedOnTheLayerItLivesOn() {
        let switches = temperDocument().layerSwitches

        XCTAssertEqual(
            switches.markers(onLayer: 5).map(\.position),
            [31],
            "FPS binds &mo 6 on its key 31, and nothing else on FPS switches layers"
        )
        let marker = switches.markers(onLayer: 5)[0]
        XCTAssertEqual(marker.kind, .momentary)
        XCTAssertEqual(marker.opensLayerID, 6)
        XCTAssertEqual(marker.opensLayerLabel, "FRG")

        XCTAssertNil(
            switches.marker(onLayer: 5, at: 30),
            "key 30 is a layer key on KEY and a plain &kp on FPS: the marker belongs to the binding"
        )
        XCTAssertEqual(switches.marker(onLayer: 0, at: 31)?.opensLayerID, 2)
    }

    /// The three behaviours that switch layers are marked; the ones that merely move
    /// a key are not. `&tog` is deliberately absent: it latches a layer on and off,
    /// so it neither holds a layer open nor earns the marker the ticket asks for.
    func testOnlyMomentaryLayerTapAndToAreMarked() {
        let switches = temperDocument().layerSwitches

        XCTAssertNil(
            switches.marker(onLayer: 1, at: 29),
            "CTL's key 29 is &tog 5 — a latch, not one of &mo/&lt/&to"
        )
        XCTAssertNil(switches.marker(onLayer: 0, at: 0), "&kp is not a layer switch")
        XCTAssertNil(switches.marker(onLayer: 6, at: 2), "&trans is not a layer switch")
        XCTAssertNil(switches.marker(onLayer: 0, at: 10), "&mt holds a modifier, not a layer")
        XCTAssertEqual(
            switches.markers(onLayer: 0).count + switches.markers(onLayer: 5).count,
            5,
            "the stock keymap has exactly five &mo/&lt/&to bindings in total"
        )
    }

    /// Every layer is walked, so a layer switch on a layer nobody is looking at is
    /// still found — that is what makes "held open by" possible at all.
    func testEveryLayerIsWalked() {
        let switches = temperDocument().layerSwitches

        XCTAssertEqual(
            switches.allMarkers.map { "\($0.layerID)/\($0.position)" },
            ["0/30", "0/31", "0/34", "0/35", "5/31"],
            "markers in layer order, then position order"
        )
    }

    /// A `&to` is marked — it switches layers — but it does not *hold* the layer
    /// open, so the layer it lands on has nobody to name.
    func testAToLayeredKeyIsMarkedButHoldsNothingOpen() {
        let document = document(bindings: [
            BindingValue(behaviorID: 5, param1: 2, param2: 0),
        ])
        let switches = document.layerSwitches

        let marker = switches.markers(onLayer: 0)[0]
        XCTAssertEqual(marker.kind, .to)
        XCTAssertEqual(marker.opensLayerID, 2)
        XCTAssertFalse(marker.holdsLayerOpen, "&to stays on a layer until another &to; nothing is held")

        XCTAssertEqual(switches.heldOpenBy(layerID: 2), [], "no key holds NAV open, so the strip says nothing")
        XCTAssertNil(switches.heldOpenSummary(layerID: 2))
    }

    /// A behaviour the device never described is not classified: the client has no
    /// name for it, so it cannot claim the key switches layers.
    func testAnUndescribedBehaviourIsNeverMarked() {
        let document = document(bindings: [
            BindingValue(behaviorID: 99, param1: 1, param2: 0),
        ])

        XCTAssertTrue(document.layerSwitches.isEmpty)
    }

    /// The metadata says which cell is the layer, and it is that cell the marker
    /// reads — not the first parameter blindly.
    func testTheLayerParameterIsReadFromTheMetadataNotFromTheFirstCell() {
        let swapped: [UInt32: BehaviourDescriptor] = [
            6: BehaviourDescriptor(id: 6, displayName: "Layer Tap", parameterKinds: [.usage, .layer]),
            0: Self.behaviours[0]!,
        ]
        let document = document(
            bindings: [BindingValue(behaviorID: 6, param1: 0x14, param2: 2)],
            behaviours: swapped
        )

        let marker = document.layerSwitches.markers(onLayer: 0)[0]
        XCTAssertEqual(marker.opensLayerID, 2, "the layer cell is param2 for this device, and it says so")
        XCTAssertEqual(marker.opensLayerLabel, "NAV")
    }

    /// A layer the document does not have is named by its id: the number is the
    /// truth, so it is what the marker says.
    func testALayerTheDocumentDoesNotHaveIsNamedByItsID() {
        let document = document(bindings: [
            BindingValue(behaviorID: 3, param1: 9, param2: 0),
        ])

        let marker = document.layerSwitches.markers(onLayer: 0)[0]
        XCTAssertEqual(marker.opensLayerID, 9)
        XCTAssertNil(marker.opensLayerName)
        XCTAssertEqual(marker.opensLayerLabel, "Layer 9")
    }

    /// A binding that is not a layer switch at all is not marked, even when its
    /// behaviour's name contains the word "layer": the classification matches the
    /// whole name, so an invented behaviour cannot pass for a layer key.
    func testTheNameIsMatchedWholeAndCaseInsensitively() {
        XCTAssertEqual(LayerSwitchKind(behaviourDisplayName: "Layer Tap"), .layerTap)
        XCTAssertEqual(LayerSwitchKind(behaviourDisplayName: "momentary layer"), .momentary)
        XCTAssertEqual(LayerSwitchKind(behaviourDisplayName: "  To Layer  "), .to)
        XCTAssertNil(LayerSwitchKind(behaviourDisplayName: "Layer Tap Hold"))
        XCTAssertNil(LayerSwitchKind(behaviourDisplayName: "Toggle Layer"))
        XCTAssertNil(LayerSwitchKind(behaviourDisplayName: "Sticky Layer"))
    }

    // MARK: - Held open by

    /// Each thumb-held layer names the key that holds it, and only that key.
    func testHeldOpenByNamesTheHoldKeysOfTheLayerOnScreen() {
        let switches = temperDocument().layerSwitches

        // CTL is held by the base layer's key 30 (&lt 1 ESCAPE). NAV, NUM and FUN
        // are each one thumb further along.
        for (layerID, position) in [(UInt32(1), 30), (2, 31), (3, 34), (4, 35)] {
            let held = switches.heldOpenBy(layerID: layerID)
            XCTAssertEqual(held.map(\.position), [position], "layer \(layerID) is held by key \(position)")
            XCTAssertEqual(held[0].layerID, 0, "and that key lives on KEY")
            XCTAssertTrue(held[0].holdsLayerOpen)
        }

        // FRG is held by a key on FPS, not on KEY: the derivation walks every layer,
        // which is what tickets 07 and 16 need it to do.
        let frag = switches.heldOpenBy(layerID: 6)
        XCTAssertEqual(frag.map(\.position), [31])
        XCTAssertEqual(frag[0].layerID, 5)
        XCTAssertEqual(frag[0].kind, .momentary)

        // FPS is only reachable by CTL's &tog 5, and the base layer is where every
        // keyboard starts: neither is held open.
        XCTAssertEqual(switches.heldOpenBy(layerID: 5), [])
        XCTAssertEqual(switches.heldOpenBy(layerID: 0), [])
        XCTAssertEqual(switches.heldOpenBy(layerID: 7), [], "a Reserved Layer is nobody's")
    }

    /// Two keys holding one layer: both are named, and the sentence reads as one.
    func testTwoHoldersAreBothNamed() {
        let document = document(bindings: [
            BindingValue(behaviorID: 6, param1: 1, param2: 0x29),
            BindingValue(behaviorID: 3, param1: 1, param2: 0),
        ])

        let switches = document.layerSwitches
        XCTAssertEqual(switches.heldOpenBy(layerID: 1).map(\.position), [0, 1])
        XCTAssertEqual(
            switches.heldOpenSummary(layerID: 1),
            "Held open by Key 0 (Layer Tap) and Key 1 (Momentary Layer)"
        )
    }

    /// The strip's sentence for one holder, and the longer note behind it, which says
    /// in as many words that the marker warns and does not block.
    func testTheHeldOpenCopyNamesTheKeyAndSaysNothingIsBlocked() {
        let switches = temperDocument().layerSwitches

        XCTAssertEqual(
            switches.heldOpenSummary(layerID: 1),
            "Held open by Key 30 (Layer Tap)"
        )
        XCTAssertNil(switches.heldOpenSummary(layerID: 0), "the base layer is held open by nothing")

        let detail = switches.heldOpenDetail(layerID: 1) ?? ""
        XCTAssertTrue(detail.contains("Key 30"), "the note names the key: \(detail)")
        XCTAssertTrue(detail.contains("CTL"), "and the layer on screen: \(detail)")
        XCTAssertTrue(
            detail.lowercased().contains("rebind"),
            "the note says the marker never blocks a rebind: \(detail)"
        )
    }

    /// The marker's own two sentences: what a keycap says about the key, and what the
    /// family of markers means.
    func testAMarkerSaysWhatHoldingTheKeyDoes() {
        let switches = temperDocument().layerSwitches

        XCTAssertEqual(
            switches.marker(onLayer: 0, at: 30)?.spokenNote,
            "holds CTL open while held",
            "a layer-tap holds its layer while held, and its value line says so"
        )
        XCTAssertEqual(
            switches.marker(onLayer: 0, at: 30)?.summary,
            "Key 30 (Layer Tap)"
        )
        XCTAssertEqual(
            switches.marker(onLayer: 5, at: 31)?.spokenNote,
            "holds FRG open while held"
        )
    }

    /// The summary of what is marked on the layer being drawn — the strip's own copy,
    /// which is where a person finds out that the marks on the canvas mean something.
    func testTheLayerSummaryCountsAndNamesItsLayerKeys() {
        let switches = temperDocument().layerSwitches

        XCTAssertEqual(switches.summary(onLayer: 0), "4 layer keys")
        XCTAssertEqual(switches.summary(onLayer: 5), "1 layer key")
        XCTAssertNil(switches.summary(onLayer: 1), "CTL's only layer-switching key is a &tog")

        let help = switches.summaryHelp(onLayer: 0) ?? ""
        XCTAssertTrue(help.contains("Key 30"), "the help names the keys: \(help)")
        XCTAssertTrue(help.contains("CTL"), "and where each one goes: \(help)")
    }
}
