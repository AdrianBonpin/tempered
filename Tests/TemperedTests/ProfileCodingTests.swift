import XCTest
@testable import Tempered

/// A Profile's own format (v2 spec seam 1): the thin, schema-versioned envelope around
/// the payload Export writes.
///
/// The envelope is what makes a stored profile more than a file on disk — a title, an
/// icon, a colour, the keyboard it came from, when it was made, and an id that survives a
/// rename — and it is a **format**, so these tests pin it the way
/// `KeymapArchiveCodingTests` pins the document: exact fields, canonical bytes, and a
/// refusal of anything this build does not read.
final class ProfileCodingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    // MARK: - Criterion 1: the envelope, field by field

    /// The six metadata fields the spec names, plus the version and the payload, and
    /// nothing else. A field added without a schema bump is a field an older Tempered
    /// would silently drop on the next save.
    func testTheEnvelopeCarriesTheDocumentedFieldsAndNothingElse() throws {
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: ProfileFixtures.profile().encoded()) as? [String: Any]
        )

        XCTAssertEqual(
            Set(object.keys),
            [
                "schema_version", "id", "title", "icon", "color",
                "origin_device", "created", "document",
            ],
            "the envelope is exactly the spec's metadata around the payload"
        )

        XCTAssertEqual((object["schema_version"] as? NSNumber)?.intValue, Profile.schemaVersion)
        XCTAssertEqual(object["id"] as? String, ProfileFixtures.id.uuidString)
        XCTAssertEqual(object["title"] as? String, "RanTemper")
        XCTAssertEqual(object["icon"] as? String, "keyboard")
        XCTAssertEqual(object["color"] as? String, "blue")
        XCTAssertEqual(
            (object["origin_device"] as? [String: Any])?["name"] as? String,
            TemperProfile.deviceName,
            "the keyboard a profile came from is recorded by name"
        )
        XCTAssertEqual(object["created"] as? String, "2026-12-02T09:30:00Z")
        XCTAssertNotNil(object["document"] as? [String: Any], "the payload is the export document")
    }

    /// Lexicographic at the envelope's own level too, so a profile's bytes are a
    /// function of its value rather than of a declaration order.
    func testTheEnvelopeFieldOrderIsLexicographic() throws {
        let json = try ProfileFixtures.profile().json()

        assertOrder(
            [
                "\"color\" :", "\"created\" :", "\"document\" :", "\"icon\" :",
                "\"id\" :", "\"origin_device\" :", "\"schema_version\" :", "\"title\" :",
            ],
            in: json
        )
    }

    func testTwoEncodingsOfOneProfileAreByteIdentical() throws {
        let profile = ProfileFixtures.profile()

        XCTAssertEqual(try profile.encoded(), try profile.encoded())
        XCTAssertTrue(
            String(decoding: try profile.encoded(), as: UTF8.self).hasSuffix("}\n"),
            "the file ends with one newline, like every document this app writes"
        )
    }

    func testAProfileRoundTripsThroughItsBytes() throws {
        let profile = ProfileFixtures.profile(title: "Travel board", icon: .flame, color: .amber)

        let reread = try Profile(decoding: try profile.encoded())

        XCTAssertEqual(reread, profile)
        XCTAssertEqual(try reread.encoded(), try profile.encoded(), "reading and writing must not move a byte")
    }

    // MARK: - Criterion 1: the payload is the export's own document

    /// The ticket's rule, at the format level: a Profile's payload is an ordinary
    /// keymap document — the same value, and the same bytes, that Export writes. A
    /// profile that re-keyed the payload into a format of its own would be a second
    /// document to keep in step with the first.
    func testThePayloadIsTheExportDocumentVerbatim() throws {
        let document = ProfileFixtures.document()

        let reread = try Profile(decoding: try ProfileFixtures.profile(document: document).encoded())

        XCTAssertEqual(reread.document, document)
        XCTAssertEqual(
            try reread.document.encoded(),
            try document.encoded(),
            "a profile's payload encodes exactly as the export of the same state does"
        )
        XCTAssertEqual(reread.document.schemaVersion, KeymapArchive.schemaVersion)
    }

    /// A profile's payload is a keymap document, and the document's own version discipline
    /// applies inside the envelope: a payload this build does not read is refused, not
    /// half-read.
    func testAPayloadAtAnUnknownDocumentVersionIsRefused() throws {
        let current = KeymapArchiveFixtures.archive()
        let future = KeymapArchive(
            schemaVersion: KeymapArchive.schemaVersion + 1,
            device: current.device,
            physicalLayout: current.physicalLayout,
            layers: current.layers,
            combos: current.combos,
            customBehaviours: current.customBehaviours
        )

        XCTAssertThrowsError(try Profile(decoding: try ProfileFixtures.profile(document: future).encoded())) { error in
            guard case ProfileStoreError.unsupportedDocumentSchemaVersion(let found) = error else {
                return XCTFail("expected the payload's version to be refused, got \(error)")
            }
            XCTAssertEqual(found, KeymapArchive.schemaVersion + 1)
            XCTAssertTrue((error as? ProfileStoreError)?.message.contains("keymap document is version") ?? false)
        }
    }

    // MARK: - Criterion 4: no profile is the live one

    /// ADR 0003: nothing tracks which profile is live. The pin is the format — an
    /// envelope that grew an `active` flag would be a stored answer to a question the
    /// app is not allowed to ask.
    func testTheEnvelopeRecordsNoActiveProfile() throws {
        let json = try ProfileFixtures.profile().json()

        for forbidden in ["\"active", "\"current", "\"live", "\"selected", "\"last_used", "\"is_default"] {
            XCTAssertFalse(
                json.contains(forbidden),
                "a Profile is restorable input, never the keyboard's state: found \(forbidden)"
            )
        }
    }

    // MARK: - The created date

    func testTheCreatedDateIsISO8601InUTCToTheSecond() throws {
        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(
                with: ProfileFixtures.profile(created: Date(timeIntervalSince1970: 1_796_203_800.987)).encoded()
            ) as? [String: Any]
        )

        XCTAssertEqual(
            object["created"] as? String,
            "2026-12-02T09:30:00Z",
            "a date is recorded once, in UTC, to the second — so two machines agree on the bytes"
        )
        XCTAssertEqual(
            try Profile(decoding: try ProfileFixtures.profile(created: Date(timeIntervalSince1970: 1_796_203_800.987)).encoded()),
            ProfileFixtures.profile(),
            "the recorded date is the profile's date, so a saved and a loaded profile are one value"
        )
    }

    // MARK: - Refusal: a version this build does not read

    /// The version is read first, on its own — the archive's discipline, inherited.
    /// `{"schema_version": 2}` carries nothing else and is still refused by name.
    func testAnUnknownEnvelopeVersionIsRefusedNamingTheVersion() throws {
        XCTAssertThrowsError(try Profile(decoding: Data(#"{"schema_version": 2}"#.utf8))) { error in
            guard case ProfileStoreError.unsupportedProfileSchemaVersion(let found) = error else {
                return XCTFail("expected an unsupported-profile-version refusal, got \(error)")
            }
            XCTAssertEqual(found, 2)
            let message = (error as? ProfileStoreError)?.message ?? ""
            XCTAssertTrue(message.contains("version 2"), message)
            XCTAssertTrue(message.contains("Nothing was loaded"), message)
        }
    }

    func testSomethingThatIsNotAProfileIsRefusedWithASentence() throws {
        for text in ["not json at all", "[]", "{}", #"{"schema_version": 1, "id": "x"}"#] {
            XCTAssertThrowsError(try Profile(decoding: Data(text.utf8)), text) { error in
                guard case ProfileStoreError.unreadableStore(let detail) = error else {
                    return XCTFail("expected an unreadable-profile refusal for \(text), got \(error)")
                }
                XCTAssertTrue(
                    detail.hasPrefix("It is not a Tempered Profile"),
                    "the refusal says what the value is not: \(detail)"
                )
            }
        }
    }

    /// An icon or colour this build does not know is a profile it cannot draw, so it is
    /// refused rather than guessed at.
    func testAnUnknownIconOrColourIsRefused() throws {
        let json = try ProfileFixtures.profile().json()
        let badIcon = json.replacingOccurrences(of: "\"icon\" : \"keyboard\"", with: "\"icon\" : \"trident\"")
        let badColor = json.replacingOccurrences(of: "\"color\" : \"blue\"", with: "\"color\" : \"chartreuse\"")

        for (field, text) in [("icon", badIcon), ("color", badColor)] {
            XCTAssertThrowsError(try Profile(decoding: Data(text.utf8)), field) { error in
                guard case ProfileStoreError.unreadableStore(let detail) = error else {
                    return XCTFail("expected a refusal for an unknown \(field), got \(error)")
                }
                XCTAssertTrue(
                    detail.contains(field),
                    "the sentence names the field it could not read: \(detail)"
                )
            }
        }
    }

    // MARK: - Helpers

    /// Asserts that `keys` appear in `json` in this order, each after the one before it.
    private func assertOrder(_ keys: [String], in json: String) {
        var start = json.startIndex
        for key in keys {
            guard let range = json.range(of: key, range: start..<json.endIndex) else {
                return XCTFail("expected \(key) to follow its predecessor in the envelope")
            }
            start = range.upperBound
        }
    }
}
