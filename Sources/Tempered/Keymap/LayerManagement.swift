import Foundation

/// Everything the layer strip needs to decided **what it may offer**, as plain
/// values derived from what the keyboard reported.
///
/// Layers are creatable at runtime only because a keymap declares **Reserved
/// Layers** — layer slots with no bindings, kept so Studio can claim them later
/// (glossary: *Reserved Layer*). `keymap.get_keymap` reports how many are still
/// free as `available_layers`, and that number is the whole bound: creating a
/// layer claims one, removing a layer frees it again. Nothing here guesses at a
/// firmware version or a compiled-in maximum (ADR 0002) — the headroom the device
/// sent is the bound.
///
/// The types in this file are Foundation-only and free of protocol types on
/// purpose: `LayerManagementTests` pins the arithmetic, and the view is left
/// thin enough that a screenshot can be traced back to one of these values.

// MARK: - The keyboard's bounds

/// The two limits a keyboard reports about its layers, in the client's terms.
struct LayerLimits: Equatable, Sendable {
    /// `keymap.available_layers`: how many **Reserved Layers** the keyboard can
    /// still turn into layers. Zero means creation must not be offered at all.
    let headroom: Int

    /// `keymap.max_layer_name_length`: the longest `set_layer_props` name the
    /// keyboard accepts, in Unicode scalars (which is how the firmware counts —
    /// `CONFIG_ZMK_KEYMAP_LAYER_NAME_MAX_LEN`).
    let maxNameLength: Int

    init(headroom: Int, maxNameLength: Int) {
        self.headroom = headroom
        self.maxNameLength = maxNameLength
    }

    /// The same limits, as the canvas's document carries them.
    init(_ document: KeymapDocument) {
        self.init(
            headroom: document.availableLayers,
            maxNameLength: document.maxLayerNameLength
        )
    }
}

// MARK: - Creating

/// Whether the strip may offer "new layer", and — when it may not — why.
///
/// This is the ticket-12 requirement "no offer the device must refuse": the
/// offer is a function of the reported headroom alone, so a keyboard with no
/// Reserved Layer left never gets a clickable create control, and a keyboard
/// with room gets one.
enum LayerCreationOffer: Equatable, Sendable {
    /// Creation may be offered; the keyboard has this many Reserved Layers free.
    case offered(headroom: Int)

    /// Every Reserved Layer is in use, so the keyboard would answer
    /// `ADD_LAYER_ERR_NO_SPACE`. Creation is not offered.
    case atCapacity

    /// No keymap has been read, so nothing about this keyboard's limits is known
    /// yet. Creation is not offered.
    case unknown

    init(limits: LayerLimits?) {
        guard let limits else {
            self = .unknown
            return
        }
        self = limits.headroom > 0 ? .offered(headroom: limits.headroom) : .atCapacity
    }

    /// Whether the create control should be clickable.
    var isOffered: Bool {
        if case .offered = self { return true }
        return false
    }

    /// The tooltip behind the create control — where the Reserved Layer
    /// mechanism is explained in plain words, because it is the reason the
    /// control exists at all.
    var help: String {
        switch self {
        case .offered(let headroom):
            let layers = headroom == 1 ? "1 Reserved Layer" : "\(headroom) Reserved Layers"
            return """
            Add a layer. It claims one of this keyboard's Reserved Layers — empty layer slots its \
            keymap declares so layers can be created at runtime. \(layers) left.
            """
        case .atCapacity:
            return """
            This keyboard's Reserved Layers are all in use, so it cannot create another layer. \
            Remove a layer to free its Reserved Layer slot.
            """
        case .unknown:
            return "Layer creation is offered once the keymap has been read."
        }
    }

    /// The sentence a refusal is explained with, when a create is attempted
    /// anyway. `nil` while creation is offered.
    var refusal: String? {
        switch self {
        case .offered: nil
        case .atCapacity:
            """
            This keyboard reports no free Reserved Layer, so Tempered did not ask it to create a \
            layer. Remove a layer to free one.
            """
        case .unknown:
            "The keymap has not been read, so Tempered cannot tell whether this keyboard can create a layer."
        }
    }
}

// MARK: - Removing

/// What a removal would drop, spelled out before it happens.
///
/// A destructive verb needs a strong confirm, and a confirm that says "are you
/// sure?" names nothing (AGENTS.md: *Discard names what it drops*). This draft is
/// the naming: which layer, and how many of its keys actually carry a binding.
struct LayerRemovalDraft: Equatable, Sendable {
    /// The layer's own `layer_id` — the identity the wire uses and the strip
    /// selects by.
    let layerID: UInt32

    /// The layer's position in the reported keymap, which is what
    /// `keymap.remove_layer` takes. Read from the document at the moment the
    /// confirm opens and re-checked against the document before the write.
    let index: Int

    /// The layer's display name, as the strip lists it.
    let layerName: String

    /// How many of the layer's keys carry a binding that does something — that
    /// is, a behaviour other than `&none`. This is what a removal drops.
    let bindingCount: Int

    /// How many key positions the layer has, for the sentence's context.
    let keyCount: Int

    init(layerID: UInt32, index: Int, layerName: String, bindingCount: Int, keyCount: Int) {
        self.layerID = layerID
        self.index = index
        self.layerName = layerName
        self.bindingCount = bindingCount
        self.keyCount = keyCount
    }

    /// The draft for one layer of a loaded document.
    init(layer: KeymapLayer, index: Int, in document: KeymapDocument) {
        self.init(
            layerID: layer.id,
            index: index,
            layerName: layer.displayName,
            bindingCount: document.boundKeyCount(in: layer),
            keyCount: layer.bindings.count
        )
    }

    /// The keymap's first layer is the base layer: every keyboard has one and the
    /// firmware refuses to remove it.
    var isBaseLayer: Bool { index == 0 }

    /// Whether the confirm should offer the removal at all.
    var canRemove: Bool { !isBaseLayer }

    /// Why the base layer is not offered for removal.
    var refusal: String? {
        guard isBaseLayer else { return nil }
        return "The base layer is the keymap's first layer, and the keyboard will not remove it."
    }

    /// The confirm's title: the verb and the layer it is aimed at.
    var title: String { "Remove \(layerName)?" }

    /// What goes with it, in the user's terms.
    var detail: String {
        if bindingCount == 0 {
            return """
            Nothing is bound on \(layerName), so nothing is lost, and its Reserved Layer slot \
            becomes free for another layer.
            """
        }
        let keys = keyCount == 1 ? "1 key" : "\(keyCount) keys"
        let carry = bindingCount == 1 ? "carries" : "carry"
        let goes = bindingCount == 1 ? "it goes" : "they go"
        return """
        \(bindingCount) of its \(keys) \(carry) a binding, and \(goes) with the layer. Its \
        Reserved Layer slot becomes free for another layer.
        """
    }

    /// The destructive button's title. Named rather than a bare "OK", and distinct
    /// from the strip's own remove control so a test — and a screen reader — can
    /// tell the confirm's button from the affordance that opened it.
    var confirmLabel: String { "Remove layer" }
}

// MARK: - Renaming

/// A name being typed for a layer, kept inside the keyboard's limit.
///
/// The firmware compares the name's Unicode-scalar count against
/// `CONFIG_ZMK_KEYMAP_LAYER_NAME_MAX_LEN` and answers
/// `SET_LAYER_PROPS_RESP_ERR_GENERIC` when it is longer. The client owns that
/// bound (AGENTS.md: *validate before writing*), so a draft cannot hold a name the
/// keyboard would refuse: every way in goes through `limited(_:to:)`.
struct LayerRenameDraft: Equatable, Sendable {
    /// The layer being renamed.
    let layerID: UInt32

    /// The keyboard's limit, from `keymap.max_layer_name_length`.
    let maxNameLength: Int

    /// The name as it would be sent. Never longer than `maxNameLength`, whatever
    /// was typed.
    private(set) var text: String

    init(layerID: UInt32, maxNameLength: Int, name: String) {
        let limit = max(0, maxNameLength)
        self.layerID = layerID
        self.maxNameLength = limit
        self.text = Self.limited(name, to: limit)
    }

    /// The longest prefix of `name` whose Unicode-scalar count fits `limit`.
    ///
    /// Counted in scalars because that is what the firmware counts, and cut on
    /// `Character` boundaries so a name is never split mid-grapheme: a limit can
    /// still fall inside a multi-scalar grapheme, in which case that grapheme is
    /// dropped rather than mangled.
    static func limited(_ name: String, to limit: Int) -> String {
        guard limit > 0 else { return "" }
        var scalars = 0
        var kept = ""
        for character in name {
            let count = character.unicodeScalars.count
            guard scalars + count <= limit else { break }
            scalars += count
            kept.append(character)
        }
        return kept
    }

    /// Replaces the draft's text, clamped to the limit.
    mutating func setText(_ value: String) {
        text = Self.limited(value, to: maxNameLength)
    }

    /// How many characters are in the name now.
    var length: Int { text.unicodeScalars.count }

    /// Whether the name is at the keyboard's limit — the point at which typing
    /// more keeps nothing.
    var isAtLimit: Bool { length >= maxNameLength }

    /// Whether there is a name to write. An empty name is the keyboard's own
    /// "unnamed" (a created layer starts that way), so committing one is not an
    /// edit.
    var canCommit: Bool { !text.isEmpty }

    /// The name as the wire will carry it.
    var wireName: String { Self.limited(text, to: maxNameLength) }

    /// The limit, in the keyboard's own number.
    var limitNote: String {
        maxNameLength == 1
            ? "This keyboard accepts names of 1 character."
            : "This keyboard accepts names of up to \(maxNameLength) characters."
    }

    /// The read-out beside the field: how much of the limit is used.
    var countNote: String { "\(length)/\(maxNameLength)" }
}

// MARK: - Refusals

/// A layer operation the keyboard (or the client, on the keyboard's behalf)
/// refused, with **the protocol's own code** kept rather than a paraphrase.
///
/// One case per code the protos define for the three layer writes, so a refusal
/// names exactly what came back — `ADD_LAYER_ERR_NO_SPACE` is not the same thing
/// as `ADD_LAYER_ERR_GENERIC`, and a user reading the notice, or a bug report
/// quoting it, can tell. Two cases are the client's own refusals, and say so: they
/// carry the code the keyboard would have answered, and their sentences begin by
/// saying Tempered did not ask.
enum LayerFailure: Equatable, Sendable {
    /// `available_layers` was zero: the create was not sent at all.
    case noReservedLayer

    /// `ADD_LAYER_ERR_NO_SPACE` — the keyboard has no space for another layer.
    case addLayerNoSpace

    /// `ADD_LAYER_ERR_GENERIC`.
    case addLayerGeneric

    /// The keymap's first layer: the remove was not sent at all.
    case baseLayer

    /// `REMOVE_LAYER_ERR_INVALID_INDEX` — no layer at that position any more.
    case removeLayerInvalidIndex

    /// `REMOVE_LAYER_ERR_GENERIC`.
    case removeLayerGeneric

    /// `SET_LAYER_PROPS_RESP_ERR_GENERIC`.
    case setLayerPropsGeneric

    /// `SET_LAYER_PROPS_RESP_ERR_INVALID_ID`.
    case setLayerPropsInvalidID

    /// A result code this client has no name for — a newer firmware's.
    case unrecognised(code: Int)

    /// The request never got an answer: a locked keyboard, a dead link, a
    /// timeout, or the transport's own refusal.
    case refused(StudioError)

    /// The code that came back, as the protos spell it. For the two client-side
    /// refusals it is the code the keyboard answers for the same request.
    var protocolCode: String {
        switch self {
        case .noReservedLayer: "ADD_LAYER_ERR_NO_SPACE"
        case .addLayerNoSpace: "ADD_LAYER_ERR_NO_SPACE"
        case .addLayerGeneric: "ADD_LAYER_ERR_GENERIC"
        case .baseLayer: "REMOVE_LAYER_ERR_INVALID_INDEX"
        case .removeLayerInvalidIndex: "REMOVE_LAYER_ERR_INVALID_INDEX"
        case .removeLayerGeneric: "REMOVE_LAYER_ERR_GENERIC"
        case .setLayerPropsGeneric: "SET_LAYER_PROPS_RESP_ERR_GENERIC"
        case .setLayerPropsInvalidID: "SET_LAYER_PROPS_RESP_ERR_INVALID_ID"
        case .unrecognised(let code): "UNRECOGNISED(\(code))"
        case .refused(let error):
            switch error {
            case .unlockRequired: "UNLOCK_REQUIRED"
            case .rpcNotFound: "RPC_NOT_FOUND"
            case .generic: "GENERIC"
            case .messageDecodeFailed: "MSG_DECODE_FAILED"
            case .messageEncodeFailed: "MSG_ENCODE_FAILED"
            case .unrecognisedErrorCondition(let code): "UNRECOGNISED(\(code))"
            case .requestTooLarge: "REQUEST TOO LARGE"
            case .timedOut: "TIMEOUT"
            case .transportClosed: "LINK CLOSED"
            case .unexpectedResponse: "UNEXPECTED RESPONSE"
            }
        }
    }

    /// What happened, in the user's terms, with the code kept in view.
    var sentence: String {
        switch self {
        case .noReservedLayer:
            """
            This keyboard reports no free Reserved Layer, so Tempered did not ask it to create a \
            layer. Remove a layer to free one.
            """
        case .addLayerNoSpace:
            """
            The keyboard has no space for another layer: it answered ADD_LAYER_ERR_NO_SPACE. \
            Remove a layer to free a Reserved Layer.
            """
        case .addLayerGeneric:
            "The keyboard could not create the layer and answered ADD_LAYER_ERR_GENERIC."
        case .baseLayer:
            "The base layer is the keymap's first layer, and the keyboard will not remove it."
        case .removeLayerInvalidIndex:
            """
            The keyboard has no layer at that position any more, and answered \
            REMOVE_LAYER_ERR_INVALID_INDEX. The keymap has changed since it was read.
            """
        case .removeLayerGeneric:
            "The keyboard could not remove the layer and answered REMOVE_LAYER_ERR_GENERIC."
        case .setLayerPropsGeneric:
            """
            The keyboard refused the layer name and answered SET_LAYER_PROPS_RESP_ERR_GENERIC.
            """
        case .setLayerPropsInvalidID:
            """
            The keyboard has no such layer any more, and answered \
            SET_LAYER_PROPS_RESP_ERR_INVALID_ID.
            """
        case .unrecognised(let code):
            "The keyboard answered a layer result Tempered has no name for (\(code))."
        case .refused(let error):
            EditorSession.describe(error)
        }
    }
}
