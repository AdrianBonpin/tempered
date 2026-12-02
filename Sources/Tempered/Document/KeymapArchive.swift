import Foundation

/// The keyboard's editable state as it lives on disk: a **versioned**, diff-stable
/// JSON document.
///
/// This is the spec's "keymap document" (seam 5) — Export writes it, Import
/// validates it against the connected keyboard and then applies it through the
/// editor's own writes. It is deliberately **not** `KeymapDocument`, which is
/// what the canvas draws: that type carries the Physical Layout's geometry because
/// the canvas has to paint it, and this one carries the layout's **name** because a
/// document must never freeze a keyboard's geometry into a file. Two keyboards that
/// share a keymap and differ in layout are different keyboards; one that shares a
/// layout and differs in keymap is a different keymap. Only the second belongs in a
/// document.
///
/// ## What a document holds
///
/// | Part | Why it is here |
/// | --- | --- |
/// | `schema_version` | The format's own version, from the first release (spec: "schema-versioned so future format changes migrate deliberately") |
/// | `device.name` | The keyboard the document came from, so a person can tell two files apart — and so Import can say when it is applying a RanTemper's document to something else |
/// | `physical_layout.name` | A **reference**, not geometry: the layout the key positions were numbered against |
/// | `layers` | One binding per key position, per layer, addressed by the device's own layer id |
/// | `combos` | The sparse pool: slot index, chord, binding, and the three fields the firmware stores unchecked |
/// | `custom_behaviours` | The runtime-behaviour pool's claimed slots: kind, name, and every config field the keyboard reported |
///
/// Nothing else. Headroom (`available_layers`), the behaviour metadata the picker
/// renders, the lock state and the active route are facts about a *session*, not
/// about a keyboard, and a document that carried them would go stale in a way that
/// looks like state.
///
/// ## Why two exports are byte-identical
///
/// Diff-stability is a requirement, not a nicety: a document is something a person
/// puts in version control or compares between two keyboards, and "the same state"
/// must produce the same bytes or every export looks like an edit. Three properties
/// give that, and each is a test:
///
/// 1. **The encoder sorts keys** (`.sortedKeys`), at every level. The field order is
///    therefore lexicographic, which no refactor of this file can perturb — a
///    declared order would depend on the order `encode(to:)` happens to run in.
/// 2. **Arrays keep the keyboard's own order**, because that order is state: layers
///    in the order the keymap reports them, bindings by key position, combos by slot
///    index, custom behaviours in pool order. Nothing is sorted by a dictionary's
///    iteration order or by a `Set`.
/// 3. **No floating point, no dates, no locale.** Every number is an integer the wire
///    carries verbatim, so nothing here can round or localise differently on two
///    machines.
///
/// `encoded()` additionally appends one newline, so the file ends like a text file
/// should and a diff's last line is not "no newline at end of file".
struct KeymapArchive: Equatable, Sendable {
    /// The document format this build writes and the only one it reads.
    ///
    /// Bumping it is a deliberate act with a migration behind it (spec: "the keymap
    /// document is schema-versioned from the first release, so future format changes
    /// migrate deliberately"). Import refuses a version it does not know **whole**,
    /// naming the version it found, rather than reading the parts it recognises.
    static let schemaVersion = 1

    /// The file extension Export offers. `.json` because the document *is* JSON: a
    /// person can read it, diff it, and fix a typo in it.
    static let fileExtension = "json"

    /// The format version this document was written with.
    let schemaVersion: Int

    /// The keyboard it came from.
    let device: Device

    /// The Physical Layout the key positions were numbered against — by name.
    let physicalLayout: PhysicalLayout

    /// The keymap, layer by layer, in the order the keyboard reports them.
    let layers: [Layer]

    /// The occupied combo slots, by index.
    let combos: [Combo]

    /// The claimed runtime behaviours, in pool order.
    let customBehaviours: [CustomBehaviour]

    /// A document from its parts. Everything is required: a document that is missing
    /// a part is not a shorter document, it is a different one.
    init(
        schemaVersion: Int = KeymapArchive.schemaVersion,
        device: Device,
        physicalLayout: PhysicalLayout,
        layers: [Layer],
        combos: [Combo],
        customBehaviours: [CustomBehaviour]
    ) {
        self.schemaVersion = schemaVersion
        self.device = device
        self.physicalLayout = physicalLayout
        self.layers = layers
        self.combos = combos
        self.customBehaviours = customBehaviours
    }

    // MARK: - Parts

    /// The keyboard a document was written from.
    ///
    /// An object rather than a bare string so a later version can add what a
    /// person needs to tell two keyboards apart (a serial number, say) without
    /// renaming a field. It is **not** applied by Import: a keyboard's name is
    /// firmware configuration, not something this client may rename.
    struct Device: Equatable, Sendable {
        /// The name `core.get_device_info` reported, e.g. `RanTemper`.
        let name: String
    }

    /// The Physical Layout a document's key positions are numbered against.
    ///
    /// Geometry is never embedded (spec: "active Physical Layout reference (by
    /// name; geometry is firmware data, never embedded)"). The name is what Import
    /// checks: bindings mean something only against the layout their positions were
    /// counted in, so a document whose layout is not this keyboard's is a document
    /// for a different keyboard.
    struct PhysicalLayout: Equatable, Sendable {
        /// The layout's `name`, as `keymap.get_physical_layouts` reported it.
        let name: String
    }

    /// One layer: the id it is addressed by, the keyboard's name for it, and one
    /// binding per key position.
    struct Layer: Equatable, Sendable {
        /// The layer's `layer_id` — the identity a write names, not its index in
        /// this list.
        let id: UInt32

        /// The `display-name` the keymap reports. Empty for a layer created at
        /// runtime that has not been named yet.
        let name: String

        /// One binding per key position, in the Physical Layout's order.
        let bindings: [Binding]
    }

    /// One **Binding** — a behaviour plus up to two parameters (glossary), exactly
    /// as the wire carries it.
    struct Binding: Equatable, Sendable {
        /// The behaviour's `local_id`. `sint32` because the firmware's local-id
        /// table is signed.
        let behaviorID: Int32

        let param1: UInt32

        let param2: UInt32
    }

    /// One occupied combo slot.
    ///
    /// The pool is **sparse** (glossary: *Slot*) — an absent index is an empty slot
    /// — so a document lists the occupied ones with the index each occupies, and an
    /// index missing from this list is empty rather than present-and-default.
    struct Combo: Equatable, Sendable {
        /// The pool index: the slot's identity.
        let index: UInt32

        /// The key positions the chord holds, in the order the combo reports them.
        let keyPositions: [Int]

        /// What the chord fires.
        let binding: Binding

        /// The layer mask; `0` means every layer.
        let layers: UInt32

        /// The chord window, in milliseconds.
        let timeoutMs: Int32

        /// How long the keyboard must have been idle before this combo may fire, or
        /// **−1** for "disabled".
        let requirePriorIdleMs: Int32

        /// Whether the keys are released in reverse order rather than together.
        let slowRelease: Bool
    }

    /// One claimed runtime behaviour: the slot it occupies, the family it belongs
    /// to, the name it was given, and every config field the keyboard reported.
    ///
    /// `id` is in the document because a keymap binding may name it: the local ids
    /// of the pool's spares are handed out at boot, so a binding that fires a
    /// runtime behaviour carries that behaviour's id. Import translates those
    /// references when the target keyboard hands out different ids
    /// (`KeymapArchivePlan`), which is what keeps a document applyable to a second
    /// Temper rather than only to the one it came from.
    struct CustomBehaviour: Equatable, Sendable {
        /// The pool slot's `local_id`.
        let id: UInt32

        /// The devicetree family, e.g. `hold-tap`. Interpreted by nobody: it is the
        /// keyboard's word, and the kinds a keyboard holds are its own business.
        let kind: String

        /// The name the keyboard reports for this instance.
        let displayName: String

        /// Every config field, in the order the keyboard's descriptor lists them.
        let config: [ConfigField]
    }

    /// One config field of a runtime behaviour: the machine key the firmware matches
    /// on, and its value.
    struct ConfigField: Equatable, Sendable {
        /// e.g. `tapping_term_ms`. Never interpreted by this client.
        let key: String

        let value: ConfigValue
    }

    /// A config value, in the shape the protocol's `ConfigValue` carries.
    ///
    /// All six variants are here — including the two the edit form refuses to write
    /// (`behaviourReference`, `hidUsage`) — because a document is a record of what
    /// the keyboard holds, and dropping a field on the way out would make an export
    /// lossy. Import leaves the unwritable ones alone and says so per item.
    enum ConfigValue: Equatable, Sendable {
        case integer(Int32)
        case toggle(Bool)
        case choice(UInt32)
        case keyPositions([UInt32])
        case behaviourReference(UInt32)
        case hidUsage(UInt32)
    }
}

// MARK: - The same state, as JSON

extension KeymapArchive {
    /// The bytes Export writes.
    ///
    /// Sorted keys and stable array order are what make two exports of one state
    /// identical (see the type's note on diff-stability). Pretty-printed because the
    /// file is meant to be read and diffed by a person; one trailing newline so it
    /// ends like a text file.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }

    /// The document as text — what a save panel writes and what a test compares.
    func json() throws -> String {
        String(decoding: try encoded(), as: UTF8.self)
    }

    /// Reads a document, refusing a schema version this build does not know.
    ///
    /// The version is read **first**, on its own, so an unknown version is reported
    /// as exactly that instead of as a parse failure in fields whose shape may well
    /// have changed. Nothing else about the document is trusted until the version is.
    init(decoding data: Data) throws {
        let version: Int
        do {
            version = try JSONDecoder().decode(SchemaVersionProbe.self, from: data).schemaVersion
        } catch {
            throw KeymapArchiveError.unreadableDocument(
                "It is not a Tempered keymap document: the file could not be read as JSON with a schema version."
            )
        }
        guard version == Self.schemaVersion else {
            throw KeymapArchiveError.unsupportedSchemaVersion(found: version)
        }
        do {
            self = try JSONDecoder().decode(KeymapArchive.self, from: data)
        } catch {
            throw KeymapArchiveError.unreadableDocument(Self.describeDecodingFailure(error))
        }
    }

    /// The version field alone — the first thing read, and the only thing read from
    /// a document whose version this build may not understand.
    private struct SchemaVersionProbe: Decodable {
        let schemaVersion: Int

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
        }
    }

    /// A decoding failure as a sentence a person can act on.
    ///
    /// `DecodingError`'s own description says things like "The data couldn't be read
    /// because it is missing" and names the coding path in Swift's spelling; this
    /// says which part of the document is wrong, in the document's own field names.
    private static func describeDecodingFailure(_ error: any Error) -> String {
        /// The path to a value, in the document's own field names — ending with `last`
        /// when the failure is about a field that is absent, because `codingPath` stops at
        /// the container that should have held it.
        func path(_ context: DecodingError.Context, endingWith last: String? = nil) -> String {
            var steps = context.codingPath.map { key -> String in
                if let index = key.intValue { return "item \(index + 1)" }
                return key.stringValue
            }
            if let last { steps.append(last) }
            return steps.isEmpty ? "the document" : steps.joined(separator: " › ")
        }

        guard let error = error as? DecodingError else {
            return "It is not a Tempered keymap document: \(error.localizedDescription)"
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "It is not a Tempered keymap document: \(path(context, endingWith: key.stringValue)) is missing."
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "It is not a Tempered keymap document: \(path(context)) has a value of the wrong kind."
        case .dataCorrupted(let context):
            return "It is not a Tempered keymap document: \(path(context)) could not be read."
        @unknown default:
            return "It is not a Tempered keymap document."
        }
    }
}

// MARK: - Errors

/// Why a file is not a document this build will apply.
enum KeymapArchiveError: Error, Equatable, Sendable {
    /// The file names a format version this build does not read. Refused whole: a
    /// newer document may hold fields this build would silently drop on the way
    /// back out.
    case unsupportedSchemaVersion(found: Int)

    /// The file is not a document at all, or is missing a part of one.
    case unreadableDocument(String)

    /// What the user reads. The typed error stays the source of truth; this chooses
    /// the sentence (the same division every model in this app makes).
    var message: String {
        switch self {
        case .unsupportedSchemaVersion(let found):
            """
            This document is version \(found); Tempered reads version \
            \(KeymapArchive.schemaVersion). Nothing was applied — update Tempered, or \
            export a fresh document from this keyboard.
            """
        case .unreadableDocument(let detail):
            "This file was not applied. \(detail)"
        }
    }
}

// MARK: - Coding

// The keys are the document's own vocabulary: snake_case, and the protocol's own
// spellings where a field means exactly what the wire field means (`behavior_id`,
// `timeout_ms`), so a reader can look one up in `keymap.proto` and find it.
// Ordering is the encoder's business (`.sortedKeys`), not this table's.

extension KeymapArchive: Codable {
    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case device
        case physicalLayout = "physical_layout"
        case layers
        case combos
        case customBehaviours = "custom_behaviours"
    }
}

extension KeymapArchive.Device: Codable {
    enum CodingKeys: String, CodingKey {
        case name
    }
}

extension KeymapArchive.PhysicalLayout: Codable {
    enum CodingKeys: String, CodingKey {
        case name
    }
}

extension KeymapArchive.Layer: Codable {
    enum CodingKeys: String, CodingKey {
        case id
        case name
        case bindings
    }
}

extension KeymapArchive.Binding: Codable {
    enum CodingKeys: String, CodingKey {
        case behaviorID = "behavior_id"
        case param1
        case param2
    }
}

extension KeymapArchive.Combo: Codable {
    enum CodingKeys: String, CodingKey {
        case index
        case keyPositions = "key_positions"
        case binding
        case layers
        case timeoutMs = "timeout_ms"
        case requirePriorIdleMs = "require_prior_idle_ms"
        case slowRelease = "slow_release"
    }
}

extension KeymapArchive.CustomBehaviour: Codable {
    enum CodingKeys: String, CodingKey {
        case id
        case kind
        case displayName = "display_name"
        case config
    }
}

extension KeymapArchive.ConfigField: Codable {
    enum CodingKeys: String, CodingKey {
        case key
        case value
    }
}

extension KeymapArchive.ConfigValue: Codable {
    /// One tag object per value — `{"int": 200}`, `{"positions": [1, 2]}`.
    ///
    /// A single-key object rather than a bare number, because a number alone cannot
    /// say whether it is an integer, an enum index or a HID usage, and a document
    /// that cannot tell those apart cannot be applied: `flavor` is an index into the
    /// keyboard's option names, and `0x70014` is a usage on the keyboard page.
    private struct Tag: CodingKey {
        let stringValue: String

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        var intValue: Int? { nil }

        init?(intValue: Int) {
            return nil
        }

        static let integer = Tag(stringValue: "int")
        static let toggle = Tag(stringValue: "bool")
        static let choice = Tag(stringValue: "enum")
        static let keyPositions = Tag(stringValue: "positions")
        static let behaviourReference = Tag(stringValue: "behavior_ref")
        static let hidUsage = Tag(stringValue: "hid_usage")
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Tag.self)
        guard container.allKeys.count == 1, let tag = container.allKeys.first else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "A config value must carry exactly one tag."
                )
            )
        }
        switch tag.stringValue {
        case Tag.integer.stringValue: self = .integer(try container.decode(Int32.self, forKey: tag))
        case Tag.toggle.stringValue: self = .toggle(try container.decode(Bool.self, forKey: tag))
        case Tag.choice.stringValue: self = .choice(try container.decode(UInt32.self, forKey: tag))
        case Tag.keyPositions.stringValue:
            self = .keyPositions(try container.decode([UInt32].self, forKey: tag))
        case Tag.behaviourReference.stringValue:
            self = .behaviourReference(try container.decode(UInt32.self, forKey: tag))
        case Tag.hidUsage.stringValue:
            self = .hidUsage(try container.decode(UInt32.self, forKey: tag))
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "\(tag.stringValue) is not a config value this Tempered knows."
                )
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Tag.self)
        switch self {
        case .integer(let value): try container.encode(value, forKey: .integer)
        case .toggle(let value): try container.encode(value, forKey: .toggle)
        case .choice(let value): try container.encode(value, forKey: .choice)
        case .keyPositions(let value): try container.encode(value, forKey: .keyPositions)
        case .behaviourReference(let value): try container.encode(value, forKey: .behaviourReference)
        case .hidUsage(let value): try container.encode(value, forKey: .hidUsage)
        }
    }
}

// MARK: - From the editor's own values

extension KeymapArchive.Binding {
    /// A binding as the keymap reports it.
    init(_ binding: BindingValue) {
        self.init(
            behaviorID: binding.behaviorID,
            param1: binding.param1,
            param2: binding.param2
        )
    }

    /// The same binding as the editor writes it — the value `setLayerBinding` carries,
    /// so an applied document and a Quick-assign write are the same write.
    var bindingValue: BindingValue {
        BindingValue(behaviorID: behaviorID, param1: param1, param2: param2)
    }
}

extension KeymapArchive.Layer {
    /// A layer as the canvas's document reports it.
    init(_ layer: KeymapLayer) {
        self.init(
            id: layer.id,
            name: layer.name,
            bindings: layer.bindings.map(KeymapArchive.Binding.init)
        )
    }
}

extension KeymapArchive.ConfigValue {
    /// The same value in the shape the Behaviour Picker's form edits and validates,
    /// so a document's config is checked by the keyboard's schema through exactly the
    /// code an edit goes through (`BehaviourFormField.issue()`) rather than by a
    /// second set of rules written for Import.
    var fieldValue: BehaviourFieldValue {
        switch self {
        case .integer(let number): .integer(number)
        case .toggle(let flag): .toggle(flag)
        case .choice(let index): .choice(index: index)
        case .keyPositions(let positions): .keyPositions(positions)
        case .behaviourReference(let id): .behaviourReference(id)
        case .hidUsage(let usage): .hidUsage(usage)
        }
    }

    /// A value the form holds, recorded as a document records it, or `nil` for a
    /// value this client could not read at all — which is never invented into a
    /// default, because a document that guessed would write the guess back on the
    /// next Import. The reader skips such a field and says so.
    init?(_ value: BehaviourFieldValue) {
        switch value {
        case .integer(let number): self = .integer(number)
        case .toggle(let flag): self = .toggle(flag)
        case .choice(let index): self = .choice(index)
        case .keyPositions(let positions): self = .keyPositions(positions)
        case .behaviourReference(let id): self = .behaviourReference(id)
        case .hidUsage(let usage): self = .hidUsage(usage)
        case .unrecognised: return nil
        }
    }
}

extension KeymapArchive.Combo {
    /// A combo slot as the pool reports it.
    init(_ slot: ComboSlot) {
        self.init(
            index: slot.index,
            keyPositions: slot.combo.keyPositions,
            binding: KeymapArchive.Binding(slot.combo.binding),
            layers: slot.combo.layers,
            timeoutMs: slot.combo.timeoutMs,
            requirePriorIdleMs: slot.combo.requirePriorIdleMs,
            slowRelease: slot.combo.slowRelease
        )
    }

    /// The same combo as the editor writes it.
    var comboValue: ComboValue {
        ComboValue(
            keyPositions: keyPositions,
            binding: binding.bindingValue,
            layers: layers,
            timeoutMs: timeoutMs,
            requirePriorIdleMs: requirePriorIdleMs,
            slowRelease: slowRelease
        )
    }
}
