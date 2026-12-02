import Foundation
@testable import Tempered

/// Profiles for the store's tests: one fixed instant, one fixed id, and a document
/// built from the archive fixtures.
///
/// The date is fixed because the envelope records it: a profile whose `created` moved
/// with the clock could not be compared byte for byte, and the schema-stability test
/// compares bytes.
enum ProfileFixtures {
    /// 2026-12-02T09:30:00Z — the instant every fixture profile was created at.
    static let created = Date(timeIntervalSince1970: 1_796_203_800)

    /// The stable id every fixture profile carries.
    static let id = UUID(uuidString: "0B7B0E7A-6E1C-4C1B-9A0E-3F2B7C4D5E60")!

    /// The document a fixture profile holds: one of everything, so a payload test is
    /// not accidentally passing on an empty document.
    static func document() -> KeymapArchive {
        KeymapArchiveFixtures.archive(
            combos: [KeymapArchiveFixtures.combo(index: 0)],
            customBehaviours: [KeymapArchiveFixtures.holdTap()]
        )
    }

    /// A profile, with every field overridable so a test can move exactly one.
    static func profile(
        id: UUID = id,
        title: String = "RanTemper",
        icon: ProfileIcon = .keyboard,
        color: ProfileColor = .blue,
        originDeviceName: String = TemperProfile.deviceName,
        created: Date = created,
        document: KeymapArchive? = nil
    ) -> Profile {
        Profile(
            id: id,
            title: title,
            icon: icon,
            color: color,
            originDeviceName: originDeviceName,
            created: created,
            document: document ?? Self.document()
        )
    }

    /// Two profiles that differ only in their metadata, for the list tests.
    static func pair() -> [Profile] {
        [
            profile(),
            profile(
                id: UUID(uuidString: "7C4E2A10-8B33-4F0D-9C1E-5A6B7C8D9E0F")!,
                title: "Second",
                icon: .moon,
                color: .violet,
                created: created.addingTimeInterval(60)
            ),
        ]
    }
}
