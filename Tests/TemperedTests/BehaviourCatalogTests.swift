import XCTest
@testable import Tempered

/// The Behaviour Picker's list: what it lists, how it is grouped, and what a
/// search finds.
///
/// Two sources, on purpose. The grouping rules are pinned against metadata built
/// by hand — including a behaviour no keyboard has — and then the *same* rules are
/// run over the real Synthetic Temper's own behaviour table, so the group titles
/// in a screenshot are traceable to the metadata the device served.
final class BehaviourCatalogTests: XCTestCase {
    /// The Temper's built-in table, as the device describes it.
    private func deviceCatalog() async throws -> BehaviourCatalog {
        let harness = SyntheticDeviceHarness()
        try await harness.connect()
        return try await KeymapLoader.loadBehaviourCatalog(using: harness.client)
    }

    // MARK: - Grouping

    /// The group is the device's own name for the behaviour's first parameter.
    /// Nothing in this app holds a category table, so a new behaviour lands in the
    /// right group by being described.
    func testGroupsAreTheDevicesOwnNameForEachBehavioursFirstParameter() async throws {
        let catalog = try await deviceCatalog()

        XCTAssertEqual(
            catalog.groups.map(\.title),
            ["Key", "No parameters", "Layer", "Modifiers", "Command", "Output"],
            "groups follow the keyboard's enumeration order (lowest behaviour id first)"
        )
        XCTAssertEqual(
            catalog.groups.first { $0.title == "Key" }?.entries.map(\.displayName),
            ["Key Press", "Sticky Key"]
        )
        XCTAssertEqual(
            catalog.groups.first { $0.title == "No parameters" }?.entries.map(\.displayName),
            ["Bootloader", "None", "Reset", "Studio Unlock", "Transparent"]
        )
        XCTAssertEqual(
            catalog.groups.first { $0.title == "Layer" }?.entries.map(\.displayName),
            ["Layer Tap", "Momentary Layer", "Sticky Layer", "To Layer", "Toggle Layer"]
        )
        XCTAssertEqual(catalog.groups.first { $0.title == "Modifiers" }?.entries.map(\.displayName), ["Mod Tap"])
        XCTAssertEqual(catalog.groups.first { $0.title == "Command" }?.entries.map(\.displayName), ["Bluetooth"])
        XCTAssertEqual(catalog.groups.first { $0.title == "Output" }?.entries.map(\.displayName), ["Output Selection"])
    }

    /// Every behaviour the device lists is in exactly one group, and no behaviour
    /// is lost on the way.
    func testEveryDescribedBehaviourIsListedExactlyOnce() async throws {
        let catalog = try await deviceCatalog()
        let listed = catalog.groups.flatMap(\.entries).map(\.id)

        XCTAssertEqual(listed.count, catalog.metadata.count, "grouping must not drop a behaviour")
        XCTAssertEqual(Set(listed), Set(catalog.metadata.keys))
        XCTAssertEqual(catalog.metadata.count, 15, "the Temper's built-in behaviour table")
    }

    /// A behaviour whose parameter the keyboard did not name still gets a group,
    /// named after what the parameter is.
    func testAnUnnamedParameterFallsBackToItsDomainForTheGroupTitle() {
        let unnamed = BehaviourMetadataFixtures.metadata(id: 1, name: "Unnamed Layer", param1: [
            .with {
                $0.layerID = Zmk_Behaviors_BehaviorParameterLayerId()
            },
        ])
        let catalog = BehaviourCatalog(metadata: [1: unnamed])

        XCTAssertEqual(catalog.groups.map(\.title), ["Layer"])
    }

    // MARK: - Search

    func testSearchMatchesDisplayNamesCaseInsensitively() async throws {
        let catalog = try await deviceCatalog()

        let matched = catalog.groups(matching: "layer").flatMap(\.entries).map(\.displayName)
        XCTAssertEqual(
            matched,
            ["Layer Tap", "Momentary Layer", "Sticky Layer", "To Layer", "Toggle Layer"]
        )

        let shouted = catalog.groups(matching: "KEY PRESS").flatMap(\.entries).map(\.id)
        XCTAssertEqual(shouted, [0], "the search is case-insensitive and matches the device's own words")

        let trimmed = catalog.groups(matching: "  mod  ").flatMap(\.entries).map(\.displayName)
        XCTAssertEqual(trimmed, ["Mod Tap"], "surrounding whitespace is not part of the query")
    }

    /// Searching the keyboard's own parameter word finds the behaviours that ask
    /// for one, which is how a user finds "the ones that take a layer" without
    /// knowing what they are called.
    func testSearchAlsoMatchesTheParameterNamesTheKeyboardReports() async throws {
        let catalog = try await deviceCatalog()
        let matched = catalog.groups(matching: "Modifiers").flatMap(\.entries).map(\.id)

        XCTAssertEqual(matched, [7], "`Mod Tap` is the behaviour that asks for Modifiers")
    }

    /// An empty query lists everything; a query nothing matches lists nothing —
    /// and, critically, does not list empty group headings.
    func testNoMatchYieldsNoGroups() async throws {
        let catalog = try await deviceCatalog()

        XCTAssertEqual(catalog.groups(matching: "zzz"), [])
        XCTAssertEqual(catalog.groups(matching: "   "), catalog.groups, "whitespace is an empty query")
        XCTAssertFalse(catalog.groups.isEmpty)
    }

    /// The keycap labels read the same metadata, so a behaviour's one-word
    /// parameter kinds cannot disagree with the picker's editors.
    func testTheLabelDescriptorsAreDerivedFromTheSameMetadata() async throws {
        let catalog = try await deviceCatalog()

        XCTAssertEqual(catalog.descriptors[0]?.parameterKinds, [.usage])
        XCTAssertEqual(catalog.descriptors[6]?.parameterKinds, [.layer, .usage])
        XCTAssertEqual(catalog.descriptors[12]?.parameterKinds, [])
        XCTAssertEqual(catalog.descriptors.count, catalog.metadata.count)
    }

    // MARK: - One behaviour's full description

    func testTheTempersBluetoothAndOutputAreDescribedFromTheMetadata() async throws {
        let catalog = try await deviceCatalog()

        let bluetooth = try XCTUnwrap(catalog.entry(id: 10))
        XCTAssertEqual(bluetooth.displayName, "Bluetooth")
        XCTAssertEqual(
            bluetooth.metadata.parameterSets.count, 2,
            "the firmware registers two alternatives: with and without a profile index"
        )
        XCTAssertEqual(
            bluetooth.editors,
            [
                .enumeration(options: [
                    BehaviourParameterOption(value: 0, label: "Clear Selected Profile", deviceName: "Clear Selected Profile"),
                    BehaviourParameterOption(value: 1, label: "Next Profile", deviceName: "Next Profile"),
                    BehaviourParameterOption(value: 2, label: "Previous Profile", deviceName: "Previous Profile"),
                    BehaviourParameterOption(value: 3, label: "Select Profile", deviceName: "Select Profile"),
                    BehaviourParameterOption(value: 4, label: "Clear All Profiles", deviceName: "Clear All Profiles"),
                    BehaviourParameterOption(value: 5, label: "Disconnect Profile", deviceName: "Disconnect Profile"),
                ]),
            ],
            """
            the no-argument command set is the shape a fresh `&bt` takes, and its one cell offers \
            every command either alternative reports — so Select Profile and Disconnect Profile \
            are reachable, which is what reading only the first set made impossible
            """
        )

        let output = try XCTUnwrap(catalog.entry(id: 11))
        XCTAssertEqual(output.editors, [.range(minimum: 0, maximum: 2)])

        let momentaryLayer = try XCTUnwrap(catalog.entry(id: 3))
        XCTAssertEqual(momentaryLayer.editors, [.layer])

        let modTap = try XCTUnwrap(catalog.entry(id: 7))
        XCTAssertEqual(
            modTap.editors,
            [
                .hidUsage(keyboardMax: 0xE7, consumerMax: 0),
                .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C),
            ],
            "a modifiers-only hold and any key as the tap"
        )
    }
}
