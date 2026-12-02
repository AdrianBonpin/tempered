import Foundation

/// Which keys switch layers, which layer each one opens, and which key holds the
/// layer on screen open — the facts ticket 07 draws and ticket 16 reuses.
///
/// A layer key is the one thing on a canvas that is easy to orphan: the key that
/// reaches a layer may live on a different layer from the one it opens (the Temper
/// holds FRG open from a key that only exists on FPS), so "why is this layer on
/// screen, and what puts it there?" is a question the keymap can answer and a
/// screenshot cannot. Everything below answers it as **data**, because two later
/// surfaces need the same answer:
///
/// | surface | what it takes from here |
/// | --- | --- |
/// | the canvas (ticket 07) | which keycaps are marked, and how the mark reads |
/// | the layer strip (ticket 07) | the "held open by …" note and the count of layer keys |
/// | the Keyboard Test (ticket 16) | which bindings are layer holds, so a held key's inferred layer reuses one derivation |
///
/// ## How a layer key is recognised
///
/// By the behaviour's **display name**, from `behaviors.get_behavior_details` —
/// never by a local id, for the reason `BindingPhrase` gives: a keyboard may
/// number its behaviours differently, and `&lt` is "Layer Tap" on every ZMK
/// keyboard that has one. Two facts have to agree before a binding is marked:
///
/// 1. the behaviour's display name is one of `LayerSwitchKind`'s, and
/// 2. its metadata declares a **layer** cell, whose value is the layer it opens.
///
/// The second is what keeps a device that invents a behaviour called "Layer Tap"
/// with a keycode parameter from being read as a layer switch.
///
/// The set is `&mo`, `&lt` and `&to` — the three the ticket names. `&tog` and `&sl`
/// are deliberately **not** in it: a toggle latches a layer on and off and a sticky
/// layer is pressed once and released by the next key, so neither is a key *held*
/// to hold a layer open, which is what the marker and the note are about.
///
/// ## Warn, never block
///
/// Nothing here gates an edit. A marked key is a key like any other:
/// `KeycapAction.offered` still offers it an assign, and the Behaviour Picker still
/// writes it. The mark is paint.
enum LayerSwitchKind: String, CaseIterable, Equatable, Sendable {
    /// `&mo` — the layer is on while the key is down.
    case momentary

    /// `&lt` — the layer is on while the key is held past the tapping term, and the
    /// key's keycode is sent when it is tapped.
    case layerTap

    /// `&to` — the layer stays until another `&to`. Nothing is held.
    case to

    /// The display name the device reports for this kind, which is also the name the
    /// keycap's small line carries.
    var behaviourName: String {
        switch self {
        case .momentary: "Momentary Layer"
        case .layerTap: "Layer Tap"
        case .to: "To Layer"
        }
    }

    /// Classifies a behaviour by the name its device reported.
    ///
    /// The whole name, compared without regard to case or surrounding space: a
    /// display name that merely contains "layer" is a different behaviour.
    init?(behaviourDisplayName: String) {
        let name = behaviourDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let match = Self.allCases.first(where: { $0.behaviourName.lowercased() == name }) else {
            return nil
        }
        self = match
    }

    /// Whether the layer is on screen *because a key is being held* — the fact the
    /// "held open by …" note and the Keyboard Test's inferred layer both turn on.
    var holdsLayerOpen: Bool {
        switch self {
        case .momentary, .layerTap: true
        case .to: false
        }
    }

    /// What holding the key does, as the tail of a keycap's value line: `holds CTL
    /// open while held`.
    func spokenNote(opensLayer layer: String) -> String {
        switch self {
        case .momentary, .layerTap:
            "holds \(layer) open while held"
        case .to:
            "switches to \(layer) until another layer key"
        }
    }
}

/// One layer-switch binding, as the marker that is drawn for it.
struct LayerSwitchMarker: Equatable, Sendable {
    /// The layer whose binding this is — where the key lives, and therefore where
    /// the mark is painted.
    let layerID: UInt32

    /// The key position in the Physical Layout, which is also the index into every
    /// layer's bindings.
    let position: Int

    /// The behaviour's local id, kept so a screenshot can be traced to the wire.
    let behaviourID: UInt32

    /// The display name the device reported: `Layer Tap`.
    let behaviourName: String

    /// What holding this key does with the layer it names.
    let kind: LayerSwitchKind

    /// The layer this binding opens.
    let opensLayerID: UInt32

    /// That layer's display name, when the document has the layer. `nil` is a
    /// binding that names a layer the keymap does not carry, which `opensLayerLabel`
    /// names by its id rather than hiding.
    let opensLayerName: String?

    /// The layer as the marker says it: the display name, or `Layer 9`.
    var opensLayerLabel: String { opensLayerName ?? "Layer \(opensLayerID)" }

    /// Whether this key holds its layer open, which is what makes the layer it opens
    /// show a "held open by …" note.
    var holdsLayerOpen: Bool { kind.holdsLayerOpen }

    /// What a VoiceOver user hears added to the binding, and what the strip's note
    /// is built from: `holds CTL open while held`.
    var spokenNote: String { kind.spokenNote(opensLayer: opensLayerLabel) }

    /// One marker named in a list of them: `Key 30 (Layer Tap)`.
    var summary: String { "Key \(position) (\(behaviourName))" }

    /// One marker named for the strip's tooltip, with where it goes:
    /// `Key 30 (Layer Tap → CTL)`.
    var routingSummary: String { "Key \(position) (\(behaviourName) → \(opensLayerLabel))" }
}

/// Every layer-switch binding in one keymap, indexed the two ways the surfaces ask.
///
/// Built from a loaded `KeymapDocument`, so it is a pure function of what the
/// keyboard reported: a binding write re-derives it (the canvas builds it from the
/// document it is handed), and nothing is cached between documents.
struct LayerSwitchIndex: Equatable, Sendable {
    /// Markers by the layer they live on, in position order.
    private let markersByLayer: [UInt32: [LayerSwitchMarker]]

    /// The layer order of the document that built this index, so `allMarkers` reads
    /// the way the strip lists layers.
    private let layerOrder: [UInt32]

    /// Classifies every binding of every layer.
    init(_ document: KeymapDocument) {
        var byLayer: [UInt32: [LayerSwitchMarker]] = [:]
        for layer in document.layers {
            var found: [LayerSwitchMarker] = []
            for (position, binding) in layer.bindings.enumerated() {
                guard let marker = Self.marker(
                    for: binding,
                    position: position,
                    onLayer: layer.id,
                    behaviours: document.behaviours,
                    layerNames: document.layerNames
                ) else { continue }
                found.append(marker)
            }
            byLayer[layer.id] = found
        }
        markersByLayer = byLayer
        layerOrder = document.layers.map(\.id)
    }

    /// One binding, classified — or `nil` when it is not a layer switch.
    private static func marker(
        for binding: BindingValue,
        position: Int,
        onLayer layerID: UInt32,
        behaviours: [UInt32: BehaviourDescriptor],
        layerNames: [UInt32: String]
    ) -> LayerSwitchMarker? {
        guard binding.behaviorID >= 0,
              let descriptor = behaviours[UInt32(binding.behaviorID)],
              let kind = LayerSwitchKind(behaviourDisplayName: descriptor.displayName),
              let cell = descriptor.parameterKinds.firstIndex(of: .layer)
        else { return nil }

        let opensLayerID = cell == 0 ? binding.param1 : binding.param2
        return LayerSwitchMarker(
            layerID: layerID,
            position: position,
            behaviourID: UInt32(binding.behaviorID),
            behaviourName: descriptor.displayName,
            kind: kind,
            opensLayerID: opensLayerID,
            opensLayerName: layerNames[opensLayerID]
        )
    }

    /// Whether this keymap has no layer-switch binding at all.
    var isEmpty: Bool { markersByLayer.values.allSatisfy(\.isEmpty) }

    /// Every marker, in the document's layer order and then position order.
    var allMarkers: [LayerSwitchMarker] {
        layerOrder.flatMap { markersByLayer[$0] ?? [] }
    }

    /// The markers on one layer, in position order.
    func markers(onLayer layerID: UInt32) -> [LayerSwitchMarker] {
        markersByLayer[layerID] ?? []
    }

    /// The marker for one key of one layer, or `nil` when that binding does not
    /// switch layers.
    func marker(onLayer layerID: UInt32, at position: Int) -> LayerSwitchMarker? {
        markers(onLayer: layerID).first { $0.position == position }
    }

    /// The keys that hold `layerID` open, wherever they live.
    ///
    /// Every layer is walked: the Temper holds FRG open from a key that only exists
    /// on FPS, so a derivation that read the visible layer alone would find nothing.
    /// `&to` is excluded — it does not hold anything.
    func heldOpenBy(layerID: UInt32) -> [LayerSwitchMarker] {
        allMarkers.filter { $0.opensLayerID == layerID && $0.holdsLayerOpen }
    }

    /// The layer strip's sentence while viewing a layer a key holds open:
    /// `Held open by Key 30 (Layer Tap)`. `nil` when nothing holds it.
    func heldOpenSummary(layerID: UInt32) -> String? {
        let holders = heldOpenBy(layerID: layerID)
        guard !holders.isEmpty else { return nil }
        return "Held open by \(Self.list(holders.map(\.summary)))"
    }

    /// The sentence behind that note: which key, which layer, and that the mark never
    /// blocks an edit.
    func heldOpenDetail(layerID: UInt32) -> String? {
        let holders = heldOpenBy(layerID: layerID)
        guard !holders.isEmpty else { return nil }
        let layer = holders[0].opensLayerLabel
        return """
        \(Self.list(holders.map(\.summary))) holds \(layer) open, so this layer is on screen because \
        that key is held. The mark on a layer key is a warning, not a block: nothing stops you rebinding it.
        """
    }

    /// What the layer strip says about the marks on the layer being drawn:
    /// `4 layer keys`. `nil` on a layer whose keys switch no layers.
    func summary(onLayer layerID: UInt32) -> String? {
        let count = markers(onLayer: layerID).count
        guard count > 0 else { return nil }
        return count == 1 ? "1 layer key" : "\(count) layer keys"
    }

    /// The tooltip behind that count: which keys, and which layer each one opens.
    func summaryHelp(onLayer layerID: UInt32) -> String? {
        let markers = markers(onLayer: layerID)
        guard !markers.isEmpty else { return nil }
        return """
        Keys on this layer that switch layers, marked on the canvas: \
        \(markers.map(\.routingSummary).joined(separator: ", ")). \
        A marked key warns that it opens another layer; it can still be rebound like any other.
        """
    }

    /// `a`, `a and b`, `a, b and c` — the same shape the rest of the app's sentences
    /// use for a list of two or more things.
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
}

extension KeymapDocument {
    /// Every layer-switch binding in this keymap, classified — see
    /// `LayerSwitchIndex`. Derived from the document each time it is asked for, so a
    /// binding write cannot leave a stale mark behind.
    var layerSwitches: LayerSwitchIndex { LayerSwitchIndex(self) }
}
