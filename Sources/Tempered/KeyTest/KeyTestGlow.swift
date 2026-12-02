import Foundation

/// One pressed usage, and every keycap that glows because of it.
///
/// The rule the spec fixes: *pressed usages glow every visible-layer key whose binding
/// produces them; when two keys share a binding both glow and the surface says why.*
/// So a glow is a **list** of hits, never a single one, and the sentence that says two
/// keys share it is part of the value rather than a view's afterthought.
///
/// Two keys sharing a binding is not an edge case on a layered keymap — the same
/// `&kp A` on `KEY` and on `NAV` is exactly the shape a layer-overlay keymap has — and
/// a surface that lit only the first would be claiming to know which layer is on,
/// which is the one thing the protocol cannot report. Both glow; the sentence names
/// them.
struct KeyTestGlow: Equatable, Sendable {
    /// The usage that was pressed.
    let usage: KeyTestUsage

    /// Every keycap that produces it, in the document's layer order and then position
    /// order. Never empty: a glow that hit nothing is `nil`, not an empty glow.
    let hits: [KeyTestBindingIndex.Binding]

    /// The convention the surfaces name a modifier in — the session's own
    /// (`KeymapDocument.modifierDisplay`), carried into the sentences so the glow and the
    /// keycap it lights cannot disagree about how `LGUI` is spelled.
    let display: ModifierDisplay

    /// A glow for one usage, in the session's modifier convention.
    ///
    /// `display` defaults so a test can build the ordinary case without repeating the app's
    /// default; every production caller (`resolve`) passes the document's own.
    init(usage: KeyTestUsage, hits: [KeyTestBindingIndex.Binding], display: ModifierDisplay = .appDefault) {
        self.usage = usage
        self.hits = hits
        self.display = display
    }

    /// The usage as a sentence calls it: `A`, `Volume Up`, `Unknown usage`.
    var usageName: String { usage.name(display) }

    /// Whether more than one key produces this usage — the ambiguity the surface
    /// states rather than hides.
    var isAmbiguous: Bool { hits.count > 1 }

    /// What the surface says about one glow, in one sentence.
    ///
    /// Two shapes, because two different things are being said: a single hit is a
    /// result ("A is Key 10"), and several hits are an honest limit ("A is three keys;
    /// which one is on depends on the layer, which the test cannot see").
    var sentence: String {
        switch hits.count {
        case 0:
            return "No key on this keymap produces \(usageName)."
        case 1:
            return "\(usageName) is \(hits[0].summary)."
        default:
            return "\(usageName) is \(Self.list(hits.map(\.summary))) — the test cannot tell which of them you pressed."
        }
    }

    /// The sentence that exists only when two keys share the binding: the ambiguity,
    /// stated. `nil` for the ordinary one-key case.
    var ambiguitySentence: String? {
        guard isAmbiguous else { return nil }
        return "\(usageName) is bound to \(hits.count) keys — \(Self.list(hits.map(\.summary))) — so both glow. "
            + "Which one is on depends on the layer your keyboard is on, which the Studio protocol cannot report."
    }

    /// What a VoiceOver user hears for this press: the names, then whether it is
    /// ambiguous.
    var accessibilityValue: String {
        var spoken = sentence
        if let technical = usage.technicalValue {
            spoken += " (\(technical))"
        }
        return spoken
    }

    /// Resolves one pressed usage against the keymap, or `nil` when no key produces it.
    ///
    /// `nil` is a real answer and the surface says it: a usage nothing binds is another
    /// keyboard's key, a mouse button, or a key whose binding is unobservable — never a
    /// reason to draw a blank canvas.
    static func resolve(
        _ usage: KeyTestUsage,
        in index: KeyTestBindingIndex,
        display: ModifierDisplay = .appDefault
    ) -> KeyTestGlow? {
        let hits = index.producing(usage)
        guard !hits.isEmpty else { return nil }
        return KeyTestGlow(usage: usage, hits: hits, display: display)
    }

    /// `a`, `a and b`, `a, b and c` — the shape the rest of the app's sentences use.
    private static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        guard items.count > 1 else { return last }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }
}
