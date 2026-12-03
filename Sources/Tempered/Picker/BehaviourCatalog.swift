import Foundation

/// The Behaviour Picker's vocabulary: every behaviour the keyboard described,
/// grouped by the thing each one asks for first, and searchable by name.
///
/// ## What the groups are, and why
///
/// The behaviour metadata carries no category field. It carries a display name
/// and, per parameter, the keyboard's own name for it — "Key", "Layer",
/// "Modifiers", "Command". So the group is **the device's name for the
/// behaviour's first parameter**: a behaviour that asks for a key first sits with
/// the other key-taking behaviours, one that asks for a layer sits with the layer
/// behaviours, and a behaviour that asks for nothing sits in "No parameters".
///
/// That is derivable from the metadata alone, which is the point: any other
/// grouping (by family, by risk, by colour) would be a table of behaviour ids in
/// this client, and would be wrong the moment the keyboard grows a behaviour.
/// Adding one to the metadata puts it in the right group with no code change.
///
/// Order: groups follow the keyboard's own enumeration (the lowest behaviour id
/// in each group), and members are alphabetical within a group so a list of ten
/// key behaviours is scannable.
struct BehaviourCatalog: Equatable, Sendable {
    /// One behaviour the keyboard described.
    struct Entry: Identifiable, Equatable, Sendable {
        /// Everything the picker and its editors are generated from.
        let metadata: BehaviourMetadata

        var id: UInt32 { metadata.id }
        var displayName: String { metadata.displayName }

        /// One editor per parameter, in binding order, for the shape a fresh assign takes.
        /// Derived on demand from the metadata, so nothing here can go stale against it.
        var editors: [BehaviourParameterEditor] {
            metadata.defaultEditors
        }
    }

    /// Behaviours that ask for the same first thing.
    struct Group: Identifiable, Equatable, Sendable {
        /// The group's heading.
        let title: String

        /// The behaviours in it, alphabetical by display name.
        let entries: [Entry]

        var id: String { title }
    }

    /// Every described behaviour, by the device's own id.
    let metadata: [UInt32: BehaviourMetadata]

    /// The group a behaviour that takes no parameters is listed under.
    static let noParametersGroup = "No parameters"

    init(metadata: [UInt32: BehaviourMetadata]) {
        self.metadata = metadata
    }

    /// The same catalog, without the behaviours this client cannot show. Nothing
    /// is filtered in practice — a described behaviour is a bindable one — and
    /// this exists so an entry point that *does* filter (a future capability)
    /// has one place to say so.
    var entries: [Entry] {
        metadata.values
            .map(Entry.init(metadata:))
            .sorted { ($0.id, $0.displayName) < ($1.id, $1.displayName) }
    }

    /// Every behaviour, in groups, with no search applied.
    var groups: [Group] {
        groups(matching: "")
    }

    /// The groups that survive a search, with empty groups dropped.
    ///
    /// Matching is a case-insensitive substring of the display name — the same
    /// words the keyboard reported — plus, when the query is not empty, the
    /// parameter names a behaviour takes. Typing "layer" therefore finds the
    /// behaviours whose names say layer, and typing a keyboard's own word for a
    /// parameter ("Modifiers") finds the behaviours that ask for one.
    func groups(matching query: String) -> [Group] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched = entries.filter { entry in
            guard !needle.isEmpty else { return true }
            if entry.displayName.localizedCaseInsensitiveContains(needle) { return true }
            // The cells' names as the parameter rows read them — the keyboard's own word
            // where it gave one, and this app's word for a command set it knows beside it.
            let shape = entry.metadata.defaultShape
            return shape.indices.contains { index in
                let name = entry.metadata.parameterName(at: index, in: shape)
                return !name.isEmpty && name.localizedCaseInsensitiveContains(needle)
            }
        }

        var byTitle: [String: [Entry]] = [:]
        var lowestID: [String: UInt32] = [:]
        for entry in matched {
            let title = Self.groupTitle(for: entry.metadata)
            byTitle[title, default: []].append(entry)
            lowestID[title] = min(lowestID[title] ?? entry.id, entry.id)
        }

        return byTitle
            .map { title, entries in
                Group(
                    title: title,
                    entries: entries.sorted {
                        $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                    }
                )
            }
            .sorted { (lowestID[$0.title] ?? 0, $0.title) < (lowestID[$1.title] ?? 0, $1.title) }
    }

    /// One behaviour the keyboard described, if it did.
    func entry(id: UInt32) -> Entry? {
        metadata[id].map(Entry.init(metadata:))
    }

    /// The keycap labels' view of the same metadata — one value, two readers.
    var descriptors: [UInt32: BehaviourDescriptor] {
        metadata.mapValues(BehaviourDescriptor.init)
    }

    /// The heading a behaviour is listed under: the name the keyboard gave its first
    /// parameter, this app's word for a command set it knows, or a word derived from that
    /// parameter's domain — the same derivation `BehaviourParameter.derivedName` makes, so
    /// a behaviour listed under "Key" also reads "Key = …".
    static func groupTitle(for metadata: BehaviourMetadata) -> String {
        guard let first = metadata.parameters.first else { return noParametersGroup }
        let name = metadata.parameterName(at: 0, in: metadata.parameters)
        guard !name.isEmpty else { return noParametersGroup }
        // A behaviour grouped by a name derived from a hidden cell (`&none`) belongs with the
        // behaviours that take nothing, not under an empty heading.
        return first.admittedDomains.isEmpty ? noParametersGroup : name
    }
}
