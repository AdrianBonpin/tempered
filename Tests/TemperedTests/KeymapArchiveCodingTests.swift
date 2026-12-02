import XCTest
@testable import Tempered

/// The document's own format: a schema version, a stable field order, byte-identical
/// double exports, no geometry — and a refusal of anything this build does not read.
///
/// These are the tests the spec's seam 5 names first ("catches format stability and
/// diff-stability"): a document that two exports of one state render differently is a
/// document that turns every export into a diff, and a document that quietly embedded a
/// Physical Layout would go stale the day the keyboard's geometry changed.
final class KeymapArchiveCodingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    /// A document with one of everything: two layers, a combo, a runtime behaviour.
    private func fullDocument() -> KeymapArchive {
        KeymapArchiveFixtures.archive(
            combos: [
                KeymapArchiveFixtures.combo(index: 0),
                KeymapArchiveFixtures.combo(index: 3, keyPositions: [2, 1], layers: 0b10),
            ],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )
    }

    // MARK: - Criterion 1: versioned, stable field order, byte-identical

    func testTwoExportsOfUnchangedStateAreByteIdentical() throws {
        let document = fullDocument()

        let first = try document.encoded()
        let second = try document.encoded()

        XCTAssertEqual(first, second, "two exports of one state must produce the same bytes")
        XCTAssertEqual(try document.json(), try document.json())
        XCTAssertTrue(
            String(decoding: first, as: UTF8.self).hasSuffix("}\n"),
            "the file ends with one newline, so a diff's last line is not `no newline`"
        )
    }

    func testEncodingIsCanonicalSoAReExportOfAReadDocumentIsUnchanged() throws {
        let original = try fullDocument().encoded()

        let reread = try KeymapArchive(decoding: original)

        XCTAssertEqual(reread, fullDocument())
        XCTAssertEqual(try reread.encoded(), original, "reading and writing a document must not move a byte")
    }

    func testFieldOrderIsLexicographicAtEveryLevel() throws {
        let json = try fullDocument().json()

        // The top level, in the order the bytes carry it — `.sortedKeys`, at every level.
        assertOrder(
            ["\"combos\" :", "\"custom_behaviours\" :", "\"device\" :",
             "\"layers\" :", "\"physical_layout\" :", "\"schema_version\" :"],
            in: json
        )

        // One layer object's own keys, inside the layers array.
        assertOrder(["\"bindings\" :", "\"id\" :", "\"name\" :"], in: json, after: "\"layers\" :")
    }

    func testArraysKeepTheKeyboardsOrderBecauseThatOrderIsState() throws {
        let document = fullDocument()
        let reread = try KeymapArchive(decoding: try document.encoded())

        XCTAssertEqual(reread.layers.map(\.id), [0, 1], "layers in the keymap's order")
        XCTAssertEqual(reread.layers[0].bindings.count, 3, "bindings by key position")
        XCTAssertEqual(reread.combos.map(\.index), [0, 3], "combos by slot index")
        XCTAssertEqual(reread.combos[1].keyPositions, [2, 1], "a chord's positions in the order it reports them")
    }

    // MARK: - Criterion 2: what the document covers

    func testTheDocumentCoversLayersBindingsCombosBehavioursLayoutAndDevice() throws {
        let document = fullDocument()
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any]
        )

        XCTAssertEqual((object["schema_version"] as? NSNumber)?.intValue ?? -1, KeymapArchive.schemaVersion)
        XCTAssertEqual((object["device"] as? [String: Any])?["name"] as? String, TemperProfile.deviceName)
        XCTAssertEqual(
            (object["physical_layout"] as? [String: Any])?["name"] as? String,
            TemperLayout.name,
            "the layout travels as a name, and only as a name"
        )

        let layers = try XCTUnwrap(object["layers"] as? [[String: Any]])
        XCTAssertEqual(layers.compactMap { ($0["id"] as? NSNumber)?.uint32Value }, [0, 1])
        XCTAssertEqual(layers.map { $0["name"] as? String }, ["KEY", "CTL"])

        let bindings = try XCTUnwrap(layers[0]["bindings"] as? [[String: Any]])
        XCTAssertEqual(bindings.count, 3)
        XCTAssertEqual((bindings[0]["behavior_id"] as? NSNumber)?.int32Value ?? .min, Int32(TemperBehaviour.keyPress.localID))
        XCTAssertEqual((bindings[0]["param1"] as? NSNumber)?.uint32Value ?? 0, 0x04)

        let combos = try XCTUnwrap(object["combos"] as? [[String: Any]])
        XCTAssertEqual(combos.count, 2)
        XCTAssertEqual((combos[0]["index"] as? NSNumber)?.uint32Value ?? .max, 0)
        XCTAssertEqual((combos[0]["key_positions"] as? [NSNumber])?.map(\.intValue) ?? [], [0, 1])
        XCTAssertEqual((combos[0]["timeout_ms"] as? NSNumber)?.int32Value ?? .min, 50)
        XCTAssertEqual((combos[0]["require_prior_idle_ms"] as? NSNumber)?.int32Value ?? .min, 0)
        XCTAssertEqual(combos[0]["slow_release"] as? Bool, false)
        XCTAssertNotNil(combos[0]["binding"], "a combo's binding is part of the combo")

        let behaviours = try XCTUnwrap(object["custom_behaviours"] as? [[String: Any]])
        XCTAssertEqual(behaviours.count, 1)
        XCTAssertEqual(behaviours[0]["kind"] as? String, TemperCustomBehaviourKind.holdTap.rawValue)
        XCTAssertEqual(behaviours[0]["display_name"] as? String, "Home Row")
        XCTAssertEqual((behaviours[0]["id"] as? NSNumber)?.uint32Value ?? 0, KeymapArchiveFixtures.firstPoolID)

        let config = try XCTUnwrap(behaviours[0]["config"] as? [[String: Any]])
        XCTAssertEqual(config.count, 7, "every reported config field travels, in descriptor order")
        XCTAssertEqual(config[0]["key"] as? String, "tapping_term_ms")
        XCTAssertEqual(((config[0]["value"] as? [String: Any])?["int"] as? NSNumber)?.int32Value ?? .min, 200)
    }

    func testGeometryIsNeverEmbedded() throws {
        let document = fullDocument()
        let json = try document.json()

        // The name is present…
        XCTAssertTrue(json.contains(TemperLayout.name), "the active Physical Layout is named")

        // …and no key geometry is, at any depth.
        let geometryFields: Set<String> = [
            "keys", "keycaps", "width", "height", "x", "y", "r", "rx", "ry",
            "content_bounds", "bounds", "position",
        ]
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any]
        )
        var visitedKeys: [String] = []
        collectKeys(of: object, into: &visitedKeys)

        XCTAssertTrue(
            Set(visitedKeys).isDisjoint(with: geometryFields),
            "a document must not carry geometry; found \(Set(visitedKeys).intersection(geometryFields).sorted())"
        )
        XCTAssertEqual(
            (object["physical_layout"] as? [String: Any])?.keys.sorted(),
            ["name"],
            "the layout is a reference by name and nothing else"
        )
    }

    // MARK: - The version, and files that are not documents

    func testAnUnknownSchemaVersionIsRefusedNamingTheVersion() throws {
        let json = try fullDocument().json()
            .replacingOccurrences(of: "\"schema_version\" : 1", with: "\"schema_version\" : 2")

        XCTAssertThrowsError(try KeymapArchive(decoding: Data(json.utf8))) { error in
            guard case KeymapArchiveError.unsupportedSchemaVersion(let found) = error else {
                return XCTFail("expected an unsupported-version refusal, got \(error)")
            }
            XCTAssertEqual(found, 2)
            let message = (error as? KeymapArchiveError)?.message ?? ""
            XCTAssertTrue(message.contains("version 2"), message)
            XCTAssertTrue(message.contains("Nothing was applied"), message)
        }
    }

    func testAFileThatIsNotADocumentIsRefusedWithASentence() throws {
        let noVersion = try fullDocument().json()
            .replacingOccurrences(of: "\"schema_version\" : 1", with: "\"version\" : 1")
        for text in ["not json at all", "[]", "{\"layers\": []}", noVersion] {
            XCTAssertThrowsError(try KeymapArchive(decoding: Data(text.utf8)), text) { error in
                guard case KeymapArchiveError.unreadableDocument(let detail) = error else {
                    return XCTFail("expected an unreadable-document refusal for \(text), got \(error)")
                }
                XCTAssertTrue(
                    detail.hasPrefix("It is not a Tempered keymap document"),
                    "the refusal says what the file is not: \(detail)"
                )
            }
        }
    }

    func testADocumentMissingAPartSaysWhichPart() throws {
        let json = try fullDocument().json()
            .replacingOccurrences(of: "\"combos\" : [", with: "\"not_combos\" : [")
            .replacingOccurrences(of: "\"bindings\" : [", with: "\"not_bindings\" : [")
            .replacingOccurrences(of: "\"device\" : {", with: "\"not_device\" : {")

        XCTAssertThrowsError(try KeymapArchive(decoding: Data(json.utf8))) { error in
            guard case KeymapArchiveError.unreadableDocument(let detail) = error else {
                return XCTFail("expected an unreadable-document refusal, got \(error)")
            }
            XCTAssertTrue(detail.contains("missing"), detail)
            XCTAssertTrue(
                detail.contains("combos") || detail.contains("layers") || detail.contains("device"),
                "the sentence names the part that is missing: \(detail)"
            )
        }
    }

    // MARK: - Every config value keeps its shape

    func testEveryConfigValueVariantSurvivesEncoding() throws {
        let config: [KeymapArchive.ConfigValue] = [
            .integer(-1),
            .toggle(true),
            .choice(3),
            .keyPositions([0, 35, 7]),
            .behaviourReference(15),
            .hidUsage(0x70014),
        ]
        let document = KeymapArchiveFixtures.archive(
            customBehaviours: [
                KeymapArchive.CustomBehaviour(
                    id: 15,
                    kind: "hold-tap",
                    displayName: "Everything",
                    config: config.enumerated().map { index, value in
                        KeymapArchive.ConfigField(key: "field\(index)", value: value)
                    }
                )
            ]
        )

        let reread = try KeymapArchive(decoding: try document.encoded())

        XCTAssertEqual(reread, document)
        XCTAssertEqual(
            reread.customBehaviours[0].config.map(\.value),
            config,
            "an integer stays an integer, an enum index does not become a HID usage, and 0x70014 is not clamped"
        )
    }

    /// One tag object per value, so a person reading the file can tell an enum index from
    /// a usage.
    func testConfigValuesAreTaggedObjects() throws {
        let json = try KeymapArchiveFixtures.archive(
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        ).json()

        XCTAssertTrue(json.contains("\"int\" : 200"), json)
        XCTAssertTrue(json.contains("\"enum\" : 1"), json)
        XCTAssertTrue(json.contains("\"bool\" : false"), json)
        XCTAssertTrue(json.contains("\"positions\" : ["), json)
    }

    // MARK: - Helpers

    /// Every key in the JSON object, at any depth.
    private func collectKeys(of value: Any, into keys: inout [String]) {
        if let object = value as? [String: Any] {
            keys.append(contentsOf: object.keys)
            for nested in object.values {
                collectKeys(of: nested, into: &keys)
            }
        } else if let array = value as? [Any] {
            for element in array {
                collectKeys(of: element, into: &keys)
            }
        }
    }

    /// Asserts that `keys` appear in `json` in this order, each after the one before it —
    /// the written order a diff and a byte comparison see.
    ///
    /// A search rather than a parse: `JSONSerialization` throws the order away, and the
    /// order is exactly the thing under test.
    private func assertOrder(
        _ keys: [String],
        in json: String,
        after anchor: String? = nil
    ) {
        var start = json.startIndex
        if let anchor {
            guard let range = json.range(of: anchor) else {
                return XCTFail("expected to find \(anchor) in the document")
            }
            start = range.upperBound
        }
        for key in keys {
            guard let range = json.range(of: key, range: start..<json.endIndex) else {
                return XCTFail("expected \(key) to follow its predecessor in the document")
            }
            start = range.upperBound
        }
    }
}
