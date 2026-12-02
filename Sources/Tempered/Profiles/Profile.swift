import Foundation

/// Why a Profile, or the store holding them, is not something this build can use.
///
/// The same division every format error in this app makes: the typed case stays the
/// source of truth, and `message` chooses the sentence a person reads. A store that
/// cannot be read is **named**, never half-loaded — a list missing the profile that
/// failed to decode would look like a list that lost it.
enum ProfileStoreError: Error, Equatable, Sendable {
    /// There is nowhere to put the store: the app's own data location could not be
    /// resolved. The app still launches; the Profiles section says so.
    case locationUnavailable(String)

    /// The file is not a Profiles store this build can read — not JSON, missing a part,
    /// or carrying a value whose kind is wrong. `detail` is a whole sentence.
    case unreadableStore(String)

    /// The store file names a container format this build does not read. Refused whole,
    /// like the keymap document's own version refusal.
    case unsupportedSchemaVersion(found: Int)

    /// A profile inside the store names an envelope format this build does not read.
    /// Refused whole: a list with the unreadable profiles dropped would be a list that
    /// quietly lost them.
    case unsupportedProfileSchemaVersion(found: Int)

    /// A profile's payload is a keymap document at a version this build does not read.
    /// Refused whole for the same reason as its envelope: the payload's shape may have
    /// changed, and a half-read document is worse than a refused one.
    case unsupportedDocumentSchemaVersion(found: Int)

    /// The write failed. Nothing is claimed about the store: the bytes on disk are the
    /// previous save's, because every write is one atomic replacement.
    case writeFailed(String)

    /// What the user reads. The typed error stays the source of truth.
    var message: String {
        switch self {
        case .locationUnavailable(let detail):
            "Profiles cannot be stored. \(detail)"
        case .unreadableStore(let detail):
            "The Profiles store was not loaded. \(detail)"
        case .unsupportedSchemaVersion(let found):
            """
            The Profiles store was not loaded. It is version \(found); Tempered reads \
            version \(ProfileStore.schemaVersion). Nothing was loaded — update Tempered, or \
            move this store aside.
            """
        case .unsupportedProfileSchemaVersion(let found):
            """
            A profile was not loaded. It is version \(found); Tempered reads version \
            \(Profile.schemaVersion). Nothing was loaded — update Tempered, or move this \
            store aside.
            """
        case .unsupportedDocumentSchemaVersion(let found):
            """
            A profile was not loaded. Its keymap document is version \(found); Tempered reads \
            version \(KeymapArchive.schemaVersion). Nothing was loaded — update Tempered, or \
            move this store aside.
            """
        case .writeFailed(let detail):
            "The profile was not saved. \(detail)"
        }
    }
}

/// The envelope's timestamps: ISO 8601, UTC, to the second.
///
/// One spelling, in both directions, because a profile's bytes are compared: a date
/// formatted with the reader's locale would make two machines disagree about one profile,
/// and the keymap document's diff-stability rule is inherited here. Seconds rather than
/// fractions because nothing needs them — a profile is created once, by a click — and a
/// value that is recorded to the second is a value that survives a round trip exactly
/// (`Profile.init` normalises, so a saved profile and a loaded one are the same value).
enum ProfileTimestamp {
    /// `date` as the store records it, e.g. `2026-12-02T09:30:00Z`.
    static func text(_ date: Date) -> String {
        formatter().string(from: date)
    }

    /// The instant a recorded timestamp names, or `nil` when it is not one.
    static func date(_ text: String) -> Date? {
        formatter().date(from: text)
    }

    /// `date` truncated to the second — the precision the format records.
    static func normalised(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    /// A fresh formatter per call: `ISO8601DateFormatter` is a reference type and not
    /// `Sendable`, and a profile is written once rather than in a loop.
    private static func formatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }
}

/// One stored **Profile** (GLOSSARY.md): a named, icon- and colour-marked snapshot of one
/// keyboard's editable state, held by the app and never by the keyboard.
///
/// ## What it is
///
/// A thin, schema-versioned **envelope** around the payload Export writes:
///
/// | Field | Why it is here |
/// | --- | --- |
/// | `schema_version` | The envelope's own format, read first on its own |
/// | `id` | A stable identity, so a rename is an edit of one profile and not a new one |
/// | `title` | What the person calls it; defaults to the keyboard's own name |
/// | `icon`, `color` | Curated values from `ProfileStyle`, so a list is readable at a glance |
/// | `origin_device` | The keyboard it was taken from — an object, so a later version can say *which* one |
/// | `created` | When it was taken, ISO 8601 in UTC to the second |
/// | `document` | The `KeymapArchive` an export of that state would have written, verbatim |
///
/// The payload is a whole keymap document and not a format of this type's own: a profile
/// is a document with a name on it, so Import's validator, Import's applier and the
/// archive's version probe are the only code that ever reads it
/// ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)).
///
/// ## What it is not
///
/// **Not the keyboard's state.** A profile is restorable *input*: nothing here records
/// which profile is live, nothing compares a profile to the keyboard, and applying one
/// (ticket 13) runs the same validated Import path an unsaved edit takes. The absence of
/// an `active` flag is a format decision, pinned by a test.
///
/// **Not a file yet.** Where profiles live, how many there are, and how they are written
/// atomically is `ProfileStore`'s business; this type is one value.
struct Profile: Identifiable, Equatable, Sendable {
    /// The envelope format this build writes and the only one it reads. Bumping it is a
    /// deliberate act with a migration behind it.
    static let schemaVersion = 1

    /// The stable identity. A UUID rather than a title, so renaming (ticket 12) is an
    /// edit of the same profile.
    let id: UUID

    /// What the person calls it.
    let title: String

    /// The curated glyph the row draws.
    let icon: ProfileIcon

    /// The curated colour the row draws.
    let color: ProfileColor

    /// The keyboard this snapshot was taken from, by the name it reported. Ticket 13
    /// refuses a profile that does not fit the connected keyboard, and this is what the
    /// refusal names.
    let originDeviceName: String

    /// When the snapshot was taken, normalised to the second (the format's precision).
    let created: Date

    /// The keyboard's editable state: the document Export writes for the same state.
    let document: KeymapArchive

    init(
        id: UUID = UUID(),
        title: String,
        icon: ProfileIcon = .default,
        color: ProfileColor = .default,
        originDeviceName: String,
        created: Date,
        document: KeymapArchive
    ) {
        self.id = id
        self.title = title
        self.icon = icon
        self.color = color
        self.originDeviceName = originDeviceName
        self.created = ProfileTimestamp.normalised(created)
        self.document = document
    }

    /// The profile a "Save current state as Profile…" click makes from a session.
    ///
    /// Nothing is decided here that the person will not be able to change: the title
    /// defaults to the keyboard's own name (what the profile is *of*), the icon and colour
    /// to the design tokens' defaults, and ticket 12 renames, re-icons and re-colours in
    /// place. What is *not* defaulted is the payload: `document` must be the archive
    /// Export would have written for the same state, which is why the caller reads it
    /// through `KeymapArchiveTransfer.export(using:)` rather than assembling one.
    static func captured(
        document: KeymapArchive,
        deviceName: String,
        title: String? = nil,
        icon: ProfileIcon = .default,
        color: ProfileColor = .default,
        id: UUID = UUID(),
        created: Date
    ) -> Profile {
        Profile(
            id: id,
            title: defaultTitle(requested: title, deviceName: deviceName),
            icon: icon,
            color: color,
            originDeviceName: deviceName,
            created: created,
            document: document
        )
    }

    /// A title, or the best default there is: the keyboard's own name, then a plain noun.
    /// Never empty — an untitled row is a row a person cannot name in a list.
    static func defaultTitle(requested: String?, deviceName: String) -> String {
        for candidate in [requested, deviceName] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return "Keyboard"
    }
}

// MARK: - The metadata a person edits

extension Profile {
    /// The three things a person can change about a stored profile without touching what it
    /// holds: its title, its icon and its colour.
    ///
    /// It exists as a value for two reasons. It is what the manage popover edits — a draft,
    /// living in the view for as long as the popover is open — and it is what `ProfilesModel`
    /// accepts: a metadata edit can therefore never move a profile's id, its origin, its
    /// `created` instant or its payload, because those are not in the type. A profile's
    /// *content* changes when a new one is taken or imported, never by renaming it.
    ///
    /// Both curated sets are `ProfileStyle`'s: an icon is one of the SF Symbols the app draws
    /// and a colour is one of the design tokens' swatches, so no value here can be a free-form
    /// image or a colour wheel (spec open question 4).
    struct Metadata: Equatable, Sendable {
        /// What the person calls it. Normalised when worn: see `Profile.wearing(_:)`.
        var title: String

        /// The curated glyph the row draws.
        var icon: ProfileIcon

        /// The curated colour the row draws.
        var color: ProfileColor
    }

    /// This profile's metadata — what the manage popover edits.
    var metadata: Metadata {
        Metadata(title: title, icon: icon, color: color)
    }

    /// This profile wearing `metadata`, and nothing else about it changed.
    ///
    /// The title is normalised here rather than in the view, so a typed title and a
    /// captured one obey one rule: surrounding whitespace is not part of a name, and a
    /// blank name is not an edit — a row nobody can name is not a row
    /// (`Profile.defaultTitle`).
    func wearing(_ metadata: Metadata) -> Profile {
        let trimmed = metadata.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return Profile(
            id: id,
            title: trimmed.isEmpty ? title : trimmed,
            icon: metadata.icon,
            color: metadata.color,
            originDeviceName: originDeviceName,
            created: created,
            document: document
        )
    }

    /// An independent copy of this profile, titled so a list of them can be told apart.
    ///
    /// "Independent" is a fact about the value, not a promise: a copy has its own `id`, so
    /// every later edit of one is an edit of that one, and its payload is the same value
    /// (a `KeymapArchive` is a value too — the copy cannot share mutable state with its
    /// original, because neither has any).
    ///
    /// The title is derived from the titles already stored — "Copy", then "Copy 2", and so
    /// on — rather than from a counter kept somewhere, so naming a copy is a function of the
    /// store it lands in: the same store twice is the same store.
    ///
    /// - Parameters:
    ///   - existingTitles: the titles already in the store, in stored order.
    ///   - id: the copy's identity, a fresh one unless a test needs it fixed.
    ///   - created: the instant the copy was made.
    func duplicated(existingTitles: [String], id: UUID = UUID(), created: Date) -> Profile {
        Profile(
            id: id,
            title: Self.copyTitle(of: title, existingTitles: existingTitles),
            icon: icon,
            color: color,
            originDeviceName: originDeviceName,
            created: created,
            document: document
        )
    }

    /// `title` with "Copy" on it, numbered when that name is taken: the first free one.
    static func copyTitle(of title: String, existingTitles: [String]) -> String {
        let taken = Set(existingTitles)
        let copied = "\(title) Copy"
        guard taken.contains(copied) else { return copied }

        var number = 2
        while taken.contains("\(copied) \(number)") { number += 1 }
        return "\(copied) \(number)"
    }
}

// MARK: - The envelope, as JSON

extension Profile {
    /// The bytes the store records for this profile.
    ///
    /// Sorted keys and a fixed date spelling are what make two saves of one value
    /// identical — the keymap document's diff-stability rule, inherited.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }

    /// The envelope as text — what a test compares and a person can read.
    func json() throws -> String {
        String(decoding: try encoded(), as: UTF8.self)
    }

    /// Reads one profile, refusing an envelope version this build does not know.
    ///
    /// The version is read **first**, on its own (`init(from:)`), so an unknown version is
    /// reported as exactly that instead of as a parse failure in fields whose shape may
    /// have changed.
    init(decoding data: Data) throws {
        do {
            self = try JSONDecoder().decode(Profile.self, from: data)
        } catch let error as ProfileStoreError {
            throw error
        } catch {
            throw ProfileStoreError.unreadableStore(
                JSONDecodingFailure.describe(error, subject: "It is not a Tempered Profile")
            )
        }
    }
}

// MARK: - Coding

extension Profile: Codable {
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case id
        case title
        case icon
        case color
        case originDevice = "origin_device"
        case created
        case document
    }

    /// The keyboard a profile came from.
    ///
    /// An object rather than a bare string, exactly as the keymap document's `device` is:
    /// a later version can add what a person needs to tell two keyboards with one name
    /// apart without renaming a field.
    struct OriginDevice: Equatable, Sendable, Codable {
        /// The name `core.get_device_info` reported, e.g. `RanTemper`.
        let name: String
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        // The version first, and on its own: nothing else about the envelope is trusted
        // until it is.
        let version = try container.decode(Int.self, forKey: .schemaVersion)
        guard version == Self.schemaVersion else {
            throw ProfileStoreError.unsupportedProfileSchemaVersion(found: version)
        }

        let createdText = try container.decode(String.self, forKey: .created)
        guard let created = ProfileTimestamp.date(createdText) else {
            throw DecodingError.dataCorruptedError(
                forKey: .created,
                in: container,
                debugDescription: "created is not an ISO 8601 timestamp."
            )
        }

        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            title: try container.decode(String.self, forKey: .title),
            icon: try container.decode(ProfileIcon.self, forKey: .icon),
            color: try container.decode(ProfileColor.self, forKey: .color),
            originDeviceName: try container.decode(OriginDevice.self, forKey: .originDevice).name,
            created: created,
            document: try Self.document(in: container)
        )
    }

    /// The payload, refused if its own format is one this build does not read.
    ///
    /// A keymap document reads its version first and refuses an unknown one
    /// (`KeymapArchive(decoding:)`); a profile embeds the document rather than decoding it
    /// from bytes, so the same refusal is made here, where the envelope's decoder is. A
    /// profile whose payload is a newer document is a profile this build could misread — and
    /// a store holding one is refused whole.
    private static func document(in container: KeyedDecodingContainer<CodingKeys>) throws -> KeymapArchive {
        let document = try container.decode(KeymapArchive.self, forKey: .document)
        guard document.schemaVersion == KeymapArchive.schemaVersion else {
            throw ProfileStoreError.unsupportedDocumentSchemaVersion(found: document.schemaVersion)
        }
        return document
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.schemaVersion, forKey: .schemaVersion)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(icon, forKey: .icon)
        try container.encode(color, forKey: .color)
        try container.encode(OriginDevice(name: originDeviceName), forKey: .originDevice)
        try container.encode(ProfileTimestamp.text(created), forKey: .created)
        try container.encode(document, forKey: .document)
    }
}
