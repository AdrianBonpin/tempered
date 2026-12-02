import Foundation

/// The combo being edited: the chord's key positions, the binding, and the three
/// settings the firmware does not check — with the validation rules applied to
/// them and nothing written until they pass.
///
/// A draft rather than a `ComboValue` because an edit is allowed to be
/// *incomplete*: a new combo starts with no binding and no keys, which is a state
/// the wire cannot express and the user must be allowed to sit in while choosing.
/// So the draft holds a `BehaviourDraft?` and a possibly-invalid chord, and
/// `issues(in:)` is the one thing that says whether it may become a `ComboValue`.
///
/// Foundation only, like `BehaviourDraft` beside it: every rule here — how a
/// position toggles, what an all-layers mask means, when a bit is cleared — is
/// tested without a window, and the view only sends it clicks.
struct ComboDraft: Equatable, Sendable {
    /// What a position click did, so the view can say something truthful when it
    /// did nothing.
    enum ToggleOutcome: Equatable, Sendable {
        /// The position joined the chord.
        case added

        /// The position left the chord.
        case removed

        /// The chord is already as wide as the keyboard allows, so nothing changed.
        case atCapacity

        /// The position is not on this keyboard's layout, so nothing changed.
        case outsideLayout
    }

    /// The chord, as key **positions**, ascending. Ascending because the summary
    /// the form shows is then stable: two ways of choosing the same two keys read
    /// the same, and a list that reordered itself when a key was added would look
    /// like a different chord.
    private(set) var keyPositions: [Int]

    /// What the chord does, or `nil` until a behaviour is chosen — the state the
    /// Behaviour Picker's own `BehaviourDraft` cannot express, because it always
    /// starts from a behaviour.
    private(set) var binding: BehaviourDraft?

    /// `timeout_ms`, kept exactly as typed **even when it is out of range**: the
    /// refusal has to be able to name the number that caused it, and a setter that
    /// clamped would silently rewrite what the user asked for.
    private(set) var timeoutMs: Int32

    /// `require_prior_idle_ms`, on the same terms (−1 means disabled).
    private(set) var requirePriorIdleMs: Int32

    /// The layer mask; `0` means every layer.
    private(set) var layers: UInt32

    /// `slow_release`.
    private(set) var slowRelease: Bool

    /// A new combo, at the firmware's devicetree defaults (`ComboValue.standard`).
    init() {
        let standard = ComboValue.standard
        self.init(
            keyPositions: [],
            binding: nil,
            timeoutMs: standard.timeoutMs,
            requirePriorIdleMs: standard.requirePriorIdleMs,
            layers: standard.layers,
            slowRelease: standard.slowRelease
        )
    }

    init(
        keyPositions: [Int],
        binding: BehaviourDraft?,
        timeoutMs: Int32,
        requirePriorIdleMs: Int32,
        layers: UInt32,
        slowRelease: Bool
    ) {
        self.keyPositions = keyPositions.sorted()
        self.binding = binding
        self.timeoutMs = timeoutMs
        self.requirePriorIdleMs = requirePriorIdleMs
        self.layers = layers
        self.slowRelease = slowRelease
    }

    /// The draft for a combo the keyboard already holds.
    ///
    /// The binding is pre-filled **from its own parameters** — the same rule
    /// `BehaviourDraft` applies when a key's own behaviour is re-chosen — so opening
    /// a combo and saving it without touching anything writes the binding it started
    /// with, in the device's own spelling. A behaviour the keyboard no longer
    /// describes leaves the binding empty rather than inventing one: the combo then
    /// shows a refusal asking for a binding, which is true, instead of silently
    /// rewriting a binding nobody could describe.
    init(
        combo: ComboValue,
        metadata: [UInt32: BehaviourMetadata],
        layerIDs: [UInt32],
        usageEncoding: HIDUsageEncoding = .bare
    ) {
        self.init(
            keyPositions: combo.keyPositions,
            binding: combo.binding.behaviorID >= 0
                ? metadata[UInt32(combo.binding.behaviorID)].map {
                    BehaviourDraft(
                        metadata: $0,
                        layerIDs: layerIDs,
                        prefill: combo.binding,
                        usageEncoding: usageEncoding
                    )
                }
                : nil,
            timeoutMs: combo.timeoutMs,
            requirePriorIdleMs: combo.requirePriorIdleMs,
            layers: combo.layers,
            slowRelease: combo.slowRelease
        )
    }

    // MARK: - Reading the draft

    /// The combo this draft would write, or `nil` while no behaviour is chosen —
    /// because a combo with no binding is not something the protocol can carry
    /// (`combo_from_proto` answers `INVALID_BEHAVIOR` for it).
    var value: ComboValue? {
        guard let binding else { return nil }
        return ComboValue(
            keyPositions: keyPositions,
            binding: binding.binding,
            layers: layers,
            timeoutMs: timeoutMs,
            requirePriorIdleMs: requirePriorIdleMs,
            slowRelease: slowRelease
        )
    }

    /// The chord in the form's words: "0, 1", or "none yet".
    var positionSummary: String {
        keyPositions.isEmpty ? "none yet" : keyPositions.map(String.init).joined(separator: ", ")
    }

    /// How many more keys this chord may take before it hits the keyboard's limit.
    func remainingKeyCapacity(in bounds: ComboBounds) -> Int {
        max(bounds.maximumKeyCount - keyPositions.count, 0)
    }

    /// Whether a position is in the chord.
    func includes(_ position: Int) -> Bool {
        keyPositions.contains(position)
    }

    /// Whether the mask restricts this combo to `layerID`. `false` while the mask
    /// is zero, because zero is not a restriction — it is every layer.
    func restrictsTo(_ layerID: UInt32) -> Bool {
        layers != 0 && layers & ComboBounds.mask(ofLayer: layerID) != 0
    }

    /// Whether the layer mask is the wire's "every layer".
    var usesAllLayers: Bool { layers == 0 }

    /// The mask in the form's words.
    func layersSummary(layerNames: [UInt32: String]) -> String {
        guard !usesAllLayers else { return "every layer" }
        let named = ComboValidation
            .maskableBits(of: layers)
            .map { layerNames[$0] ?? "Layer \($0)" }
        return named.isEmpty ? "every layer" : named.joined(separator: ", ")
    }

    // MARK: - Editing the chord

    /// Adds a position to the chord or removes it — what clicking a keycap on the
    /// position picker does.
    ///
    /// The limits are checked here rather than by disabling a button, because a
    /// disabled keycap is hard to tell from one that is already chosen; the outcome
    /// lets the form say which of the two happened.
    mutating func toggle(_ position: Int, within bounds: ComboBounds) -> ToggleOutcome {
        guard position >= 0, position < bounds.keyPositionCount else { return .outsideLayout }
        if keyPositions.contains(position) {
            keyPositions.removeAll { $0 == position }
            return .removed
        }
        guard keyPositions.count < bounds.maximumKeyCount else { return .atCapacity }
        keyPositions.append(position)
        keyPositions.sort()
        return .added
    }

    /// Removes one position, wherever it is. The same operation as toggling a
    /// chosen keycap, for the form's "remove" affordance.
    mutating func remove(_ position: Int) {
        keyPositions.removeAll { $0 == position }
    }

    // MARK: - Editing the binding

    /// Chooses a behaviour, with the metadata's own defaults pre-filled.
    ///
    /// Re-choosing the behaviour the draft already carries keeps its parameters
    /// (`BehaviourDraft`'s pre-fill rule), so a tuned chord is not reset by a second
    /// click on the same row.
    mutating func choose(
        _ metadata: BehaviourMetadata,
        layerIDs: [UInt32],
        usageEncoding: HIDUsageEncoding = .bare
    ) {
        binding = BehaviourDraft(
            metadata: metadata,
            layerIDs: layerIDs,
            prefill: binding?.binding,
            usageEncoding: usageEncoding
        )
    }

    /// Changes one binding parameter, clamped by the behaviour's own editor — the
    /// firmware does not range-check a binding cell either.
    mutating func setParameter(at index: Int, to value: UInt32) {
        binding?.setParameter(at: index, to: value)
    }

    // MARK: - Editing the settings

    /// Sets the chord window. Stored as given, even outside its rails: the refusal
    /// names the number, and a clamp would hide what was typed.
    mutating func setTimeoutMs(_ value: Int32) {
        timeoutMs = value
    }

    /// Sets require-prior-idle, −1 included.
    mutating func setRequirePriorIdleMs(_ value: Int32) {
        requirePriorIdleMs = value
    }

    /// Sets slow release.
    mutating func setSlowRelease(_ enabled: Bool) {
        slowRelease = enabled
    }

    /// Removes the mask entirely: **every layer** — the wire's zero, and the state
    /// a new combo starts in.
    mutating func useAllLayers() {
        layers = 0
    }

    /// Restricts or un-restricts one layer, with the three rules the mask needs to
    /// stay meanable:
    ///
    /// - Choosing a layer while the mask is zero (every layer) **restricts** the
    ///   combo to that layer. Zero can only be left one way, and "I want this chord
    ///   only on NAV" is what the click means.
    /// - Choosing a layer already in the mask removes it from the mask.
    /// - Removing the last layer leaves zero again — every layer — because the
    ///   protocol has no empty mask and a combo that fires nowhere is not a thing
    ///   that exists. The form says so, so this is a visible rule and not a
    ///   surprise.
    mutating func toggleLayer(_ layerID: UInt32) {
        let bit = ComboBounds.mask(ofLayer: layerID)
        guard bit != 0 else { return }
        if layers == 0 {
            layers = bit
            return
        }
        layers ^= bit
    }

    // MARK: - Validation

    /// Everything that stands between this draft and a write, in field order.
    ///
    /// The binding is checked here rather than in `ComboValidation`, because "no
    /// behaviour chosen yet" is a state only a draft can be in — a `ComboValue`
    /// always has one.
    func issues(in bounds: ComboBounds) -> [ComboIssue] {
        let provisional = ComboValue(
            keyPositions: keyPositions,
            binding: binding?.binding ?? ComboValue.standard.binding,
            layers: layers,
            timeoutMs: timeoutMs,
            requirePriorIdleMs: requirePriorIdleMs,
            slowRelease: slowRelease
        )

        var issues = ComboValidation.chordIssues(in: provisional, bounds: bounds)
        if binding == nil {
            issues.append(
                ComboIssue(
                    field: .binding,
                    message: "Choose what the combo does: a combo with no binding has nothing to fire."
                )
            )
        }
        issues += ComboValidation.timingIssues(in: provisional)
        issues += ComboValidation.layerIssues(in: provisional, bounds: bounds)
        return issues
    }

    /// Whether the draft may be written as it stands.
    func isValid(in bounds: ComboBounds) -> Bool {
        issues(in: bounds).isEmpty
    }
}

// MARK: - Mask arithmetic

extension ComboValidation {
    /// The layer ids set in `mask`, ascending. Used for the form's summary and by
    /// the tests that pin "0 means every layer" (which is not the bits of zero).
    static func maskableBits(of mask: UInt32) -> [UInt32] {
        (0..<32).filter { mask & (UInt32(1) << UInt32($0)) != 0 }
    }
}
