import Foundation

/// Every binding in one keymap, classified by **what pressing it puts on the wire**.
///
/// The Keyboard Test can only see HID usages, and a keymap is mostly not usages: a
/// layer key carries a layer, `&trans` carries nothing at all, `&out` carries a
/// number. So the one question the test asks of a binding — *does pressing this
/// produce a usage I can match?* — is answered here, once per document, from the
/// device's own behaviour descriptions (never from a table of ids, for the reason
/// `LayerSwitchKind` gives: a keyboard may number its behaviours differently).
///
/// The classification, and where each rule comes from:
///
/// | behaviour | how it is recognised | what pressing it does |
/// | --- | --- | --- |
/// | `&mo`, `&lt`, `&to` | `LayerSwitchKind`, by display name | opens a layer; no keycode |
/// | `&trans` | display name `Transparent` | nothing of its own (the layer below answers) |
/// | `&none` | display name `None` (also `KeymapDocument.noOpBehaviourIDs`) | nothing |
/// | `&kp`, `&mt`, `&sk`, … | declares a `.usage` parameter | every usage parameter it carries |
/// | anything else (`&out`, `&bt`, `&studio_unlock`) | declares no `.usage` | nothing observable |
///
/// A binding with **two** usage parameters — `&mt LGUI B` — produces both: holding it
/// presses the modifier, and tapping it sends the keycode. That is not a guess about
/// ZMK's hold-preferred logic; it is the two usages the keyboard can put on the wire
/// while that key is involved, and the glow is about usages, not about timing.
///
/// A layer key's marker is **not re-derived** here: `LayerSwitchIndex` (ticket 07) owns
/// that classification, and this index reads it, so a mark on the canvas and an
/// inferred layer in the test cannot disagree about which keys switch layers.
struct KeyTestBindingIndex: Equatable, Sendable {
    /// What one binding can put on the wire.
    enum Emission: Equatable, Sendable {
        /// The usages this binding produces. One for `&kp`, two for `&mt`.
        case usages([KeyTestUsage])

        /// A layer switch: no usages, but the marker's layer is what the inferred
        /// layer display turns on.
        case layerSwitch(LayerSwitchMarker)

        /// `&trans`: the binding emits nothing; the layer below answers for the key.
        case transparent

        /// `&none`: the key does nothing at all.
        case nothing

        /// A behaviour that emits no HID usage — `&out`, `&bt`, `&studio_unlock`, and
        /// anything else the client has no usage for.
        case opaque
    }

    /// One key of one layer, as the test reads it.
    struct Binding: Equatable, Sendable, Identifiable {
        /// The layer whose binding this is.
        let layerID: UInt32

        /// That layer's display name, so a sentence can name a layer without looking
        /// it up a second time.
        let layerName: String

        /// The key position in the Physical Layout.
        let position: Int

        /// The behaviour's display name as the device reported it: `Key Press`.
        let behaviourName: String

        /// The keycap's big line — what the binding is called on the canvas, so the
        /// surface's sentence and the keycap agree.
        let label: String

        /// What pressing the key puts on the wire.
        let emission: Emission

        /// `KEY 10` — the identity a sentence names.
        var id: String { "\(layerID).\(position)" }

        /// `Key 10 (KEY)` — how a list of glowing keys reads.
        var summary: String { "Key \(position) (\(layerName))" }

        /// The layer switch this binding is, when it is one.
        var layerSwitch: LayerSwitchMarker? {
            if case .layerSwitch(let marker) = emission { return marker }
            return nil
        }
    }

    /// Every binding of every layer, in the document's layer order and then position
    /// order — the order the surface lists them in.
    let bindings: [Binding]

    /// The keymap's layer-switch classification, read rather than repeated.
    private let switches: LayerSwitchIndex

    /// The document's layer ids, in its own order.
    let layerIDs: [UInt32]

    /// Every layer's display name by id — carried rather than re-derived from the
    /// bindings, because a layer with no key at all (a freshly created one) still has
    /// a name and still belongs in the strip.
    private let layerNamesByID: [UInt32: String]

    /// Classifies every binding of `document`.
    init(_ document: KeymapDocument) {
        switches = LayerSwitchIndex(document)
        layerIDs = document.layers.map(\.id)
        layerNamesByID = document.layerNames

        var classified: [Binding] = []
        for layer in document.layers {
            for (position, binding) in layer.bindings.enumerated() {
                classified.append(
                    Self.binding(
                        binding,
                        position: position,
                        on: layer,
                        document: document,
                        marker: switches.marker(onLayer: layer.id, at: position)
                    )
                )
            }
        }
        bindings = classified
    }

    /// One binding, classified.
    private static func binding(
        _ binding: BindingValue,
        position: Int,
        on layer: KeymapLayer,
        document: KeymapDocument,
        marker: LayerSwitchMarker?
    ) -> Binding {
        let descriptor = binding.behaviorID >= 0
            ? document.behaviours[UInt32(binding.behaviorID)]
            : nil
        let label = document.label(forKey: position, in: layer).primary

        func make(_ emission: Emission) -> Binding {
            Binding(
                layerID: layer.id,
                layerName: layer.displayName,
                position: position,
                behaviourName: descriptor?.displayName ?? "#\(binding.behaviorID)",
                label: label,
                emission: emission
            )
        }

        // A layer switch first: its layer parameter is not a keycode, and the
        // canonical classification already exists (ticket 07).
        if let marker { return make(.layerSwitch(marker)) }

        switch descriptor?.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "transparent": return make(.transparent)
        case "none": return make(.nothing)
        default: break
        }

        guard let descriptor else { return make(.opaque) }
        let parameters = [binding.param1, binding.param2]
        var usages: [KeyTestUsage] = []
        for index in descriptor.parameterKinds.indices where parameters.indices.contains(index) {
            guard descriptor.parameterKinds[index] == .usage else { continue }
            guard let usage = KeyTestUsage(keymapValue: parameters[index]) else { continue }
            if !usages.contains(usage) { usages.append(usage) }
            // A modifier-wrapped keycode puts the modifiers on the wire as usages of
            // their own (ZMK's `APPLY_MODS`), so the shift a `&kp LS(1)` presses is a
            // usage this binding produces — and a modifier key on the canvas glows for
            // it, which is a fact the test can show rather than hide.
            for modifier in KeyTestUsage.modifiers(ofKeymapValue: parameters[index]) where !usages.contains(modifier) {
                usages.append(modifier)
            }
        }
        return make(usages.isEmpty ? .opaque : .usages(usages))
    }

    /// The bindings on one layer, in position order.
    func onLayer(_ layerID: UInt32) -> [Binding] {
        bindings.filter { $0.layerID == layerID }
    }

    /// The bindings on one layer that produce `usage`, in position order.
    func producing(_ usage: KeyTestUsage, onLayer layerID: UInt32) -> [Binding] {
        bindings.filter { binding in
            guard binding.layerID == layerID, case .usages(let usages) = binding.emission else { return false }
            return usages.contains(usage)
        }
    }

    /// Every binding in the whole keymap that produces `usage` — the glow is a fact
    /// about the keymap, because which layer is on is exactly what the test cannot
    /// see.
    func producing(_ usage: KeyTestUsage) -> [Binding] {
        bindings.filter { binding in
            guard case .usages(let usages) = binding.emission else { return false }
            return usages.contains(usage)
        }
    }

    /// The layers that produce `usage`, in the document's order.
    func layersProducing(_ usage: KeyTestUsage) -> [UInt32] {
        layerIDs.filter { layerID in !producing(usage, onLayer: layerID).isEmpty }
    }

    /// A layer's display name, or `Layer 9` for an id the document does not carry.
    func layerName(_ layerID: UInt32) -> String {
        layerNamesByID[layerID] ?? "Layer \(layerID)"
    }

    /// The keys that hold `layerID` open, wherever they live — ticket 07's derivation,
    /// read rather than repeated.
    func heldOpenBy(layerID: UInt32) -> [LayerSwitchMarker] {
        switches.heldOpenBy(layerID: layerID)
    }

    /// The things on one layer that pressing them glow nothing, named.
    func unobservable(onLayer layerID: UInt32) -> KeyTestUnobservable {
        KeyTestUnobservable(bindings: onLayer(layerID))
    }
}

extension KeymapDocument {
    /// This keymap's bindings, classified for the Keyboard Test. Derived from the
    /// document each time it is asked for, so a rebind cannot leave a stale glow rule
    /// behind.
    var keyTestBindings: KeyTestBindingIndex { KeyTestBindingIndex(self) }
}
