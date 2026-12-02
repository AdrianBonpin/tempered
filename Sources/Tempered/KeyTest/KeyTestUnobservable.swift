import Foundation

/// The keys on one layer that pressing them glow nothing — named, because a test that
/// silently showed nothing for them would be claiming they are dead keys.
///
/// This is criterion 5 of ticket 16 in a value: `&trans`, `&none` and layer-hold keys
/// are **unobservable**, and the surface says so in its own copy rather than leaving the
/// user to conclude the test is broken. Each one is unobservable for a different
/// reason, and the reasons are worth keeping apart because they are different promises:
///
/// | binding | why nothing glows |
/// | --- | --- |
/// | `&trans` | it emits nothing itself — the layer below answers for that key |
/// | `&none` | the key does nothing at all |
/// | `&mo` / `&lt` / `&to` | a layer is not a keycode: the key changes which layer is on, and the protocol never reports that |
///
/// The standing copy (`standing`) is shown beside the test always, not only when a
/// layer happens to carry one of these bindings: what the test can and cannot see is a
/// property of the approach, not of one keymap.
struct KeyTestUnobservable: Equatable, Sendable {
    /// Positions bound to `&trans`.
    let transparent: [Int]

    /// Positions bound to `&none`.
    let none: [Int]

    /// Positions bound to a layer switch — `&mo`, `&lt`, `&to`.
    let layerSwitchPositions: [Int]

    /// Whether this layer has no unobservable key at all.
    var isEmpty: Bool {
        transparent.isEmpty && none.isEmpty && layerSwitchPositions.isEmpty
    }

    /// Every unobservable position on the layer, in position order.
    var positions: [Int] {
        (transparent + none + layerSwitchPositions).sorted()
    }

    init(bindings: [KeyTestBindingIndex.Binding]) {
        var transparent: [Int] = []
        var none: [Int] = []
        var layerSwitches: [Int] = []
        for binding in bindings {
            switch binding.emission {
            case .transparent: transparent.append(binding.position)
            case .nothing: none.append(binding.position)
            case .layerSwitch: layerSwitches.append(binding.position)
            case .usages, .opaque: continue
            }
        }
        self.transparent = transparent
        self.none = none
        layerSwitchPositions = layerSwitches
    }

    /// What the surface says about **this layer's** unobservable keys, or `nil` when it
    /// has none — the standing copy below already explains the rule, so this is only
    /// ever the specific keys.
    var summary: String? {
        guard !isEmpty else { return nil }
        var parts: [String] = []
        if !transparent.isEmpty {
            parts.append("\(Self.keys(transparent)) \(transparent.count == 1 ? "is" : "are") transparent (&trans)")
        }
        if !none.isEmpty {
            parts.append("\(Self.keys(none)) \(none.count == 1 ? "does" : "do") nothing (&none)")
        }
        if !layerSwitchPositions.isEmpty {
            let keys = Self.keys(layerSwitchPositions)
            parts.append(
                "\(keys) \(layerSwitchPositions.count == 1 ? "switch" : "switch") layers — holding one changes which layer is on"
            )
        }
        return "\(parts.joined(separator: ", ")). None of them emit a keycode, so pressing them glows nothing."
    }

    /// The rule, in the surface's own words — always shown, whatever the keymap holds.
    ///
    /// It names the three bindings by their keymap spelling *and* says what the test
    /// can see, because the limit is the honest part: keystrokes are observed as HID
    /// usages, so anything that does not become a usage is invisible.
    static let standing = """
    The test sees the keystrokes your keyboard sends to this Mac, as HID usages. \
    Keys bound to &trans, &none and a layer key (&mo, &lt, &to) send no usage — they \
    pass the key through, do nothing, or change the layer — so pressing them glows \
    nothing. Their layers are shown by inference instead, from the keys you press.
    """

    /// What a VoiceOver user hears beside the test: the standing rule, and this layer's
    /// unobservable keys when it has any.
    func accessibilityValue(includeStanding: Bool = false) -> String {
        switch (includeStanding, summary) {
        case (true, let summary?): return Self.standing + " " + summary
        case (true, nil): return Self.standing
        case (false, let summary?): return summary
        case (false, nil): return ""
        }
    }

    /// `Key 4`, `Key 4 and Key 9`, `Key 4, Key 9 and Key 12`.
    private static func keys(_ positions: [Int]) -> String {
        let names = positions.map { "Key \($0)" }
        guard let last = names.last else { return "" }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
