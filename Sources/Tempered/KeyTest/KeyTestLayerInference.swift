import Foundation

/// Which layer the test *shows*, and why. The answer when a key is pressed on a layer
/// the protocol cannot name.
///
/// There is no active-layer notification anywhere in ZMK Studio's protocol (ADR 0004):
/// the only notifications it carries are lock state and unsaved changes. So the layer
/// on screen has to be **inferred**, and the whole design follows from one honest
/// question: *which layer could have produced the usage I just saw?*
///
/// The rule, in full:
///
/// 1. If a key on the layer the person pinned produces one of the pressed usages, that
///    layer is shown and nothing is inferred — the press landed where they are looking.
/// 2. Otherwise, if exactly one other layer produces a pressed usage, that layer is
///    shown **and labelled inferred**, with the reason in words. A dual-role key can
///    even be named: `LayerSwitchIndex.heldOpenBy(layerID:)` (ticket 07) already knows
///    which keys hold a layer open, so the sentence says "Key 1 (&lt) holds NAV open"
///    instead of leaving "inferred" unexplained.
/// 3. Otherwise, if several other layers produce it, the pinned layer stays and the
///    surface names them all: choosing one would be a guess dressed as a reading.
/// 4. Otherwise nothing is pressed that any key produces, and the pinned layer is shown
///    with no inference at all.
///
/// The inference is **never** the wire protocol: nothing is asked of the keyboard for
/// it, and the keyboard could not answer if it were asked.
enum KeyTestLayerChoice {
    /// The layer to draw, and the sentence that justifies it.
    struct Resolution: Equatable, Sendable {
        /// The layer the canvas draws.
        let view: KeyTestLayerView

        /// Why the pinned layer could not be kept, when several layers would explain
        /// the press. `nil` whenever the answer is not ambiguous — including when it is
        /// a confident inference.
        let ambiguityNote: String?
    }

    /// Resolves the layer for the pressed usages.
    ///
    /// - Parameters:
    ///   - pressed: the usages currently down, in the order they were pressed.
    ///   - index: the keymap, classified.
    ///   - pinned: the layer the person chose to look at, or `nil` for the keymap's own
    ///     first layer.
    ///   - display: the modifier convention the explanatory sentence names a modifier in —
    ///     the session's own, because a sentence this surface composes is a surface like
    ///     any other (GLOSSARY: *Modifier display*).
    static func resolve(
        pressed: [KeyTestUsage],
        index: KeyTestBindingIndex,
        pinned: UInt32?,
        display: ModifierDisplay = .appDefault
    ) -> Resolution {
        let base = pinned ?? index.layerIDs.first ?? 0

        // 1. The layer already on screen answers for one of the presses.
        if pressed.contains(where: { !index.producing($0, onLayer: base).isEmpty }) {
            return Resolution(
                view: KeyTestLayerView(layerID: base, layerName: index.layerName(base), isInferred: false, reason: nil),
                ambiguityNote: nil
            )
        }

        guard !pressed.isEmpty else {
            return Resolution(
                view: KeyTestLayerView(layerID: base, layerName: index.layerName(base), isInferred: false, reason: nil),
                ambiguityNote: nil
            )
        }

        // 2 and 3. Which other layers would explain the presses, in press order.
        var explainingLayers: [UInt32] = []
        var firstHit: (usage: KeyTestUsage, layerID: UInt32)?
        for usage in pressed {
            let layers = index.layersProducing(usage).filter { $0 != base }
            guard !layers.isEmpty else { continue }
            if firstHit == nil { firstHit = (usage, layers[0]) }
            for layer in layers where !explainingLayers.contains(layer) {
                explainingLayers.append(layer)
            }
            // A press that one layer explains is enough of a reading to stop asking:
            // the first such press, in press order, is the one that just happened.
            break
        }

        guard let firstHit else {
            return Resolution(
                view: KeyTestLayerView(layerID: base, layerName: index.layerName(base), isInferred: false, reason: nil),
                ambiguityNote: nil
            )
        }

        let holders = index.heldOpenBy(layerID: firstHit.layerID)

        if explainingLayers.count == 1 {
            let layerID = firstHit.layerID
            let name = index.layerName(layerID)
            return Resolution(
                view: KeyTestLayerView(
                    layerID: layerID,
                    layerName: name,
                    isInferred: true,
                    reason: inferrenceReason(
                        usage: firstHit.usage,
                        layerName: name,
                        holders: holders,
                        display: display
                    ),
                    holders: holders
                ),
                ambiguityNote: nil
            )
        }

        let names = explainingLayers.map(index.layerName)
        var note = "\(firstHit.usage.name(display)) is bound on \(Self.list(names)), so more than one layer could be on. "
        note += "The test will not guess which one; pick a layer above to look at."
        return Resolution(
            view: KeyTestLayerView(layerID: base, layerName: index.layerName(base), isInferred: false, reason: nil),
            ambiguityNote: note
        )
    }

    /// The sentence that makes an inferred layer honest: which press forced it, and —
    /// when the keymap says so — which layer key holds it open.
    private static func inferrenceReason(
        usage: KeyTestUsage,
        layerName: String,
        holders: [LayerSwitchMarker],
        display: ModifierDisplay
    ) -> String {
        var sentence = "Showing \(layerName), inferred: \(usage.name(display)) is only bound on \(layerName), "
        sentence += "so your keyboard must be on it."
        if !holders.isEmpty {
            let named = holders.map { "Key \($0.position) (\($0.behaviourName))" }
            sentence += " \(Self.list(named)) holds it open."
        }
        sentence += " The Studio protocol cannot report the active layer, so this is an inference, not a reading."
        return sentence
    }

    /// `a`, `a and b`, `a, b and c`.
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// The layer the canvas draws, with the facts that justify it.
struct KeyTestLayerView: Equatable, Sendable {
    /// The layer's id on the wire — what the glow is filtered by.
    let layerID: UInt32

    /// The layer's display name: `NAV`.
    let layerName: String

    /// Whether the layer is on screen because of an inference rather than because the
    /// person pinned it. The surface labels this in words, always.
    let isInferred: Bool

    /// The inference in one sentence, or `nil` when nothing was inferred.
    let reason: String?

    /// The layer keys that hold this layer open, from `LayerSwitchIndex`.
    let holders: [LayerSwitchMarker]

    init(
        layerID: UInt32,
        layerName: String,
        isInferred: Bool,
        reason: String?,
        holders: [LayerSwitchMarker] = []
    ) {
        self.layerID = layerID
        self.layerName = layerName
        self.isInferred = isInferred
        self.reason = reason
        self.holders = holders
    }

    /// What any surface showing this layer calls it: `NAV — inferred`.
    ///
    /// The label is the guarantee, so it is a value rather than a view's string: an
    /// inferred layer must never be drawn as though it were a reading.
    var label: String {
        isInferred ? "\(layerName) — inferred" : layerName
    }

    /// What VoiceOver says about the layer, including that it is inferred.
    var accessibilityValue: String {
        guard isInferred else { return "Showing the \(layerName) layer." }
        return "Showing the \(layerName) layer, inferred. \(reason ?? "")"
    }
}
