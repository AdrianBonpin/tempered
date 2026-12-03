import Foundation
import SwiftProtobuf

/// The keymap as the canvas draws it, loaded once, with the protobuf runtime
/// left behind at the door.
///
/// Three reasons the wire types stop here rather than travelling into the views:
///
/// - **The canvas is a pure function of this document.** `KeymapCanvasView`
///   paints `KeymapDocument` and nothing else, so what a screenshot shows can be
///   traced back to one value that a unit test can construct by hand.
/// - **No per-frame RPC.** Every fact the canvas needs — the layers, the
///   bindings, the Physical Layout, the behaviours' display names — is read here,
///   once, when the route opens. Selecting a layer then redraws from memory;
///   zooming and selecting a key never touch the client at all.
/// - **Layers and keys are addressed by the device's own identity.** A layer is
///   its `id`, a key is its position index, and neither is a position in a list
///   that a reorder could invalidate silently.
struct KeymapDocument: Equatable, Sendable {
    /// Every layer the keyboard reported, in the order it reported them.
    let layers: [KeymapLayer]

    /// How many more layers the keyboard can hold — its **Reserved Layers**
    /// (`keymap.available_layers`). Ticket 12 owns offering creation; this is
    /// carried so the canvas's layer strip can be honest about the bound rather
    /// than imply an unlimited list.
    let availableLayers: Int

    /// The longest layer name the keyboard accepts (`keymap.max_layer_name_length`),
    /// in Unicode scalars. `set_layer_props` names are validated against it
    /// before they are sent, because the firmware does not bound them for us.
    let maxLayerNameLength: Int

    /// The active Physical Layout's `display-name`, as the device reports it.
    let layoutName: String

    /// The layout, in key units, as the canvas paints it.
    let geometry: KeymapGeometry

    /// Which Physical Layout `geometry` is, and who chose it — the keyboard's own
    /// answer, or the recognised profile's bundled copy where the two agree (and
    /// where the keyboard reported no layout at all). `.none` on a document that was
    /// not loaded through `KeymapLoader` — a hand-built one in a test — which is not
    /// a claim that nothing was drawn.
    var layoutChoice: PhysicalLayoutChoice = .none

    /// Every behaviour the device described, by local id. A binding whose id is
    /// missing here is one the device never answered for, and its keycap says so.
    let behaviours: [UInt32: BehaviourDescriptor]

    /// Which spelling a **modifier** takes on everything derived from this
    /// document — every keycap label, every spoken form, and the sentences the
    /// routes compose beside them (`ModifierDisplay`).
    ///
    /// Carried with the document on purpose: the value comes from the Settings
    /// pane, and a document that carried it would let a surface label a key by
    /// asking the document — so no surface can hold a second opinion. It is a
    /// rendering choice and nothing else: `usageEncoding` is the device's fact,
    /// this is the user's.
    let modifierDisplay: ModifierDisplay

    /// Layer display names by id — the same table a keycap uses to name a layer
    /// parameter, and the one the layer strip lists.
    var layerNames: [UInt32: String] {
        Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0.displayName) })
    }

    /// How this keyboard spells a HID usage in a binding parameter — the bare id
    /// (the Synthetic Temper, `&kp Q` = `0x14`) or `page << 16 | id` (real ZMK
    /// firmware, `&kp Q` = `0x70014`).
    ///
    /// **A fact read from the device, not a version check** (ADR 0002): the keymap
    /// is the evidence. Any parameter the device itself declared as a HID usage
    /// whose value names a page settles it, because an id the metadata can bound
    /// (at most `consumerMax`, 0x29C) has nothing in its upper bits — so the page
    /// prefix cannot be anything else. A keymap with no usage parameter to learn
    /// from reads as `bare`, which is the spelling the metadata's bounds are
    /// written in and the one the Synthetic Device uses.
    var usageEncoding: HIDUsageEncoding {
        for layer in layers {
            for binding in layer.bindings {
                guard binding.behaviorID >= 0,
                      let descriptor = behaviours[UInt32(binding.behaviorID)]
                else { continue }

                let parameters = [binding.param1, binding.param2]
                let kinds = descriptor.parameterKinds
                for index in kinds.indices where parameters.indices.contains(index) {
                    if kinds[index] == .usage, HIDUsage.isPaged(parameters[index]) {
                        return .pagePrefixed
                    }
                }
            }
        }
        return .bare
    }

    /// The layer with this id, or `nil` when the keymap does not have it (a
    /// select that raced a layer removal, for instance).
    func layer(id: UInt32) -> KeymapLayer? {
        layers.first { $0.id == id }
    }

    /// The layer's position in the reported keymap — the index
    /// `keymap.remove_layer` and `keymap.move_layer` take, and the one a removal
    /// draft has to quote.
    func index(ofLayer layerID: UInt32) -> Int? {
        layers.firstIndex { $0.id == layerID }
    }

    /// The behaviours the keyboard described as *a key that does nothing* — the
    /// `&none` a freshly created layer carries on every key.
    ///
    /// The protocol reports one fact that identifies it: the display name the
    /// device chose. A device that never described its behaviours yields an empty
    /// set, and a removal draft then counts every key position rather than
    /// under-reporting what goes with the layer — over-reporting is the honest
    /// direction for a destructive confirm.
    var noOpBehaviourIDs: Set<UInt32> {
        Set(behaviours.filter { $0.value.displayName.lowercased() == "none" }.keys)
    }

    /// How many of `layer`'s keys carry a binding that does something: a
    /// behaviour the device knows, other than `&none`.
    func boundKeyCount(in layer: KeymapLayer) -> Int {
        let noOp = noOpBehaviourIDs
        return layer.bindings.count { binding in
            binding.behaviorID >= 0 && !noOp.contains(UInt32(binding.behaviorID))
        }
    }

    /// What key `position` of `layer` should say.
    func label(forKey position: Int, in layer: KeymapLayer) -> KeycapLabel {
        guard position >= 0, position < layer.bindings.count else {
            return KeycapLabel(
                primary: "—",
                secondary: nil,
                spokenBinding: "no binding on this layer",
                accessibility: "Key \(position), no binding on this layer"
            )
        }
        return BindingLabel.keycap(
            for: layer.bindings[position],
            position: position,
            behaviours: behaviours,
            layerNames: layerNames,
            display: modifierDisplay
        )
    }

    /// The same document with its behaviour descriptions filled in — what the
    /// canvas switches to when the (slower) metadata round finishes.
    func replacingBehaviours(_ behaviours: [UInt32: BehaviourDescriptor]) -> KeymapDocument {
        KeymapDocument(
            layers: layers,
            availableLayers: availableLayers,
            maxLayerNameLength: maxLayerNameLength,
            layoutName: layoutName,
            geometry: geometry,
            layoutChoice: layoutChoice,
            behaviours: behaviours,
            modifierDisplay: modifierDisplay
        )
    }

    /// The same document with one binding replaced — what an accepted write does
    /// to the canvas.
    ///
    /// The layer is addressed by its `layer_id` and the key by its position, the
    /// two identities the wire uses; anything the document does not have is
    /// returned unchanged rather than invented, so a write that raced a layer
    /// removal cannot paint a binding onto a layer that is gone. The behaviours
    /// and geometry are carried through untouched: a binding write changes a
    /// binding, and nothing else about the keyboard.
    func replacingBinding(
        _ binding: BindingValue,
        at position: Int,
        inLayer layerID: UInt32
    ) -> KeymapDocument {
        let updated = layers.map { layer -> KeymapLayer in
            guard layer.id == layerID, layer.bindings.indices.contains(position) else { return layer }
            var bindings = layer.bindings
            bindings[position] = binding
            return KeymapLayer(id: layer.id, name: layer.name, bindings: bindings)
        }
        return KeymapDocument(
            layers: updated,
            availableLayers: availableLayers,
            maxLayerNameLength: maxLayerNameLength,
            layoutName: layoutName,
            geometry: geometry,
            behaviours: behaviours,
            modifierDisplay: modifierDisplay
        )
    }

    // MARK: - Layers
    //
    // A created, removed or renamed layer changes what the keyboard reports —
    // `available_layers` included: claiming a Reserved Layer decrements it and
    // freeing one increments it. These three methods are the whole of that
    // arithmetic, so the strip, the model and the tests cannot disagree about it.

    /// The same document with `layer` added to the end, and one Reserved Layer
    /// fewer free — which is what `keymap.add_layer` did on the keyboard.
    ///
    /// A layer id the document already has is returned unchanged: a reply that
    /// raced a re-read must not list one layer twice.
    func appending(_ layer: KeymapLayer) -> KeymapDocument {
        guard self.layer(id: layer.id) == nil else { return self }
        return KeymapDocument(
            layers: layers + [layer],
            availableLayers: max(0, availableLayers - 1),
            maxLayerNameLength: maxLayerNameLength,
            layoutName: layoutName,
            geometry: geometry,
            behaviours: behaviours,
            modifierDisplay: modifierDisplay
        )
    }

    /// The same document without `layerID`, and one Reserved Layer free again.
    ///
    /// The base layer is never dropped, and an unknown id changes nothing: the
    /// document is the keyboard's answer, and this only mirrors a removal the
    /// keyboard accepted.
    func removingLayer(id layerID: UInt32) -> KeymapDocument {
        guard let index = index(ofLayer: layerID), index > 0 else { return self }
        var kept = layers
        kept.remove(at: index)
        return KeymapDocument(
            layers: kept,
            availableLayers: availableLayers + 1,
            maxLayerNameLength: maxLayerNameLength,
            layoutName: layoutName,
            geometry: geometry,
            behaviours: behaviours,
            modifierDisplay: modifierDisplay
        )
    }

    /// The same document rendered in another modifier convention — what the
    /// Settings pane's change does to a canvas that is already on screen.
    ///
    /// A copy, not a reload: the device said nothing new, and re-reading a keymap
    /// to rename a modifier would be a request the user did not ask for.
    func withModifierDisplay(_ display: ModifierDisplay) -> KeymapDocument {
        guard display != modifierDisplay else { return self }
        return KeymapDocument(
            layers: layers,
            availableLayers: availableLayers,
            maxLayerNameLength: maxLayerNameLength,
            layoutName: layoutName,
            geometry: geometry,
            layoutChoice: layoutChoice,
            behaviours: behaviours,
            modifierDisplay: display
        )
    }

    /// The same document with `layerID`'s display name replaced — what an accepted
    /// `keymap.set_layer_props` does to the strip.
    func renaming(layerID: UInt32, to name: String) -> KeymapDocument {
        guard layer(id: layerID) != nil else { return self }
        let renamed = layers.map { layer -> KeymapLayer in
            guard layer.id == layerID else { return layer }
            return KeymapLayer(id: layer.id, name: name, bindings: layer.bindings)
        }
        return KeymapDocument(
            layers: renamed,
            availableLayers: availableLayers,
            maxLayerNameLength: maxLayerNameLength,
            layoutName: layoutName,
            geometry: geometry,
            layoutChoice: layoutChoice,
            behaviours: behaviours,
            modifierDisplay: modifierDisplay
        )
    }
}

/// One layer of the keymap: its identity, its display name and one binding per
/// key position.
struct KeymapLayer: Identifiable, Equatable, Sendable {
    /// The layer's `layer_id` on the wire — stable across reorders, which is why
    /// the canvas selects by this and not by index.
    let id: UInt32

    /// The `display-name` the device reports. Empty for a layer created at
    /// runtime that has not been named yet, which is what `displayName` covers.
    let name: String

    /// One binding per key position, in the Physical Layout's order.
    let bindings: [BindingValue]

    /// What the layer strip lists. An unnamed layer is still a layer, so it is
    /// shown as one rather than as an empty chip.
    var displayName: String {
        name.isEmpty ? "Layer \(id)" : name
    }
}

/// One **Binding** — a behaviour plus up to two parameters — as a plain value.
///
/// The glossary's distinction is the reason this is not a "keycode": `&kp` is a
/// behaviour whose parameter happens to be a keycode, and `&mt` is a different
/// behaviour with two. Nothing here flattens the two.
struct BindingValue: Equatable, Sendable {
    /// The behaviour's `local_id`, `sint32` on the wire because the firmware's
    /// local-id table is signed.
    var behaviorID: Int32

    var param1: UInt32

    var param2: UInt32
}

// MARK: - Wire mapping

extension KeymapLayer {
    /// One layer as the wire carries it: an identity, a name, and one binding per
    /// key position. The single mapping from `keymap.Layer`, used both by a load
    /// and by the reply to `keymap.add_layer`, so a layer read back and a layer
    /// just created are the same value here.
    init(_ proto: Zmk_Keymap_Layer) {
        self.init(
            id: proto.id,
            name: proto.name,
            bindings: proto.bindings.map(BindingValue.init)
        )
    }
}

extension BindingValue {
    /// The same binding as the protocol carries it.
    var proto: Zmk_Keymap_BehaviorBinding {
        .with {
            $0.behaviorID = behaviorID
            $0.param1 = param1
            $0.param2 = param2
        }
    }

    init(_ proto: Zmk_Keymap_BehaviorBinding) {
        self.init(
            behaviorID: proto.behaviorID,
            param1: proto.param1,
            param2: proto.param2
        )
    }
}

extension KeyPhysicalAttributes {
    /// One key's declared geometry, as the wire carries it.
    init(_ proto: Zmk_Keymap_KeyPhysicalAttrs) {
        self.init(
            width: proto.width,
            height: proto.height,
            x: proto.x,
            y: proto.y,
            r: proto.r,
            rx: proto.rx,
            ry: proto.ry
        )
    }
}

extension PhysicalLayoutShape {
    /// One Physical Layout as the wire carries it.
    ///
    /// The name and the keys, and nothing else: a layout is what the canvas paints,
    /// so those two are the whole of what a profile comparison needs.
    init(_ proto: Zmk_Keymap_PhysicalLayout) {
        self.init(name: proto.name, keys: proto.keys.map(KeyPhysicalAttributes.init))
    }
}

extension BehaviourDescriptor {
    /// The label's facts, taken from the picker's description of the same
    /// behaviour.
    ///
    /// The parameter kinds are `BehaviourMetadata`'s, summarised: the picker reads
    /// the same metadata at full resolution, and deriving the label's one-word
    /// kinds from it (rather than from a second pass over the protos) is what keeps
    /// a keycap and the picker from disagreeing about what a parameter is.
    ///
    /// The alternatives travel with them, unresolved. A keycap holds one binding and
    /// needs the shape that admits *it*, which only the metadata can answer — so the
    /// sets go to the label and the resolution stays the keyboard's own
    /// (`parameterKinds(matching:)`).
    init(_ metadata: BehaviourMetadata) {
        self.init(
            id: metadata.id,
            displayName: metadata.displayName,
            parameterKinds: metadata.parameterKinds,
            parameterSets: metadata.parameterSets
        )
    }
}

// MARK: - Loading

/// Reads everything the canvas draws, once.
///
/// Three reads and one round of behaviour metadata. The order matters for the
/// user, not for correctness: the layout and the keymap come first so a canvas
/// can be drawn while the (slower, N-request) behaviour descriptions are still
/// arriving — a device with many behaviours must not leave the canvas blank
/// while it enumerates them.
enum KeymapLoader {
    /// Loads the canvas's document from a live session: the geometry and keymap
    /// first, then the behaviour descriptions.
    ///
    /// `KeymapModel` calls the two halves itself so the canvas can appear before
    /// the metadata round finishes; this is the same sequence in one call, for
    /// tests and for anything that wants the finished document.
    /// `modifierDisplay` is the Settings pane's convention (`ModifierDisplay`),
    /// carried into the document so every label derived from it agrees; it defaults
    /// to the app's own, which is what a surface that has no opinion should show.
    static func load(
        using client: StudioClient,
        profile: DeviceProfile? = nil,
        modifierDisplay: ModifierDisplay = .appDefault
    ) async throws -> KeymapDocument {
        let document = try await loadKeymap(
            using: client,
            profile: profile,
            modifierDisplay: modifierDisplay
        )
        return document.replacingBehaviours(await describeBehaviours(using: client))
    }

    /// The two reads the canvas cannot do without: the Physical Layouts and the
    /// keymap.
    ///
    /// Throws for either — without a keymap there is nothing to draw. A device that
    /// reports no layout is not an error: a recognised keyboard's profile is the
    /// known-good fallback for the geometry (`PhysicalLayoutChoice`), and a device
    /// with no profile draws nothing, which the canvas says out loud.
    ///
    /// `profile` is the session's recognised profile, and it decides which Physical
    /// Layout is drawn — see `PhysicalLayoutChoice.choose` for the tie-break between
    /// what the keyboard reports and what Tempered bundles.
    static func loadKeymap(
        using client: StudioClient,
        profile: DeviceProfile? = nil,
        modifierDisplay: ModifierDisplay = .appDefault
    ) async throws -> KeymapDocument {
        let layouts = try await client.getPhysicalLayouts()
        let keymap = try await client.getKeymap()

        let choice = PhysicalLayoutChoice.choose(
            activeIndex: layouts.activeLayoutIndex,
            reported: layouts.layouts.map(PhysicalLayoutShape.init),
            bundled: profile?.bundledLayout
        )
        let layout = drawnLayout(choice, reported: layouts, profile: profile)
        let geometry = layout.geometry
        let layers = keymap.layers.map(KeymapLayer.init)

        return KeymapDocument(
            layers: layers,
            availableLayers: Int(keymap.availableLayers),
            maxLayerNameLength: Int(keymap.maxLayerNameLength),
            layoutName: layout.name,
            geometry: geometry,
            layoutChoice: choice,
            behaviours: [:],
            modifierDisplay: modifierDisplay
        )
    }

    /// The layout the canvas is handed, as `choice` decided it.
    ///
    /// A `.bundled` choice draws the profile's own copy rather than the keyboard's
    /// byte-identical one: identical is what the choice proved, and the copy is the
    /// geometry this app generated from the firmware and checks for staleness, so
    /// the canvas stays a function of a layout a test can construct. A keyboard that
    /// reported no layout at all is the third case: the bundled copy is the whole
    /// drawing.
    private static func drawnLayout(
        _ choice: PhysicalLayoutChoice,
        reported layouts: Zmk_Keymap_PhysicalLayouts,
        profile: DeviceProfile?
    ) -> (name: String, geometry: KeymapGeometry) {
        func reportedLayout(at index: Int) -> (name: String, geometry: KeymapGeometry) {
            guard layouts.layouts.indices.contains(index) else { return ("", .empty) }
            let layout = layouts.layouts[index]
            return (
                layout.name,
                KeymapGeometry(keys: layout.keys.map(KeyPhysicalAttributes.init))
            )
        }

        switch choice {
        case .reported(let index):
            return reportedLayout(at: index)
        case .bundled(let index):
            // No profile in hand is a caller that passed a choice without one; the
            // keyboard's own answer is then the honest fallback rather than a
            // geometry invented on the spot.
            guard let bundled = profile?.bundledLayout else {
                return index.map(reportedLayout(at:)) ?? ("", .empty)
            }
            return (bundled.name, bundled.geometry)
        case .none:
            return ("", .empty)
        }
    }

    /// Every behaviour the device lists, described — the drawing half of
    /// `loadBehaviourCatalog`, for a caller that has already reported a failure to
    /// read the metadata and only needs the labels it does have.
    ///
    /// So a failed read here is drawn as "no descriptions", not reported again: the
    /// typed failure belongs to the session (`behaviourCatalogFailure`), and this call
    /// is only ever asked what the canvas can still show.
    ///
    /// Two requests per behaviour (`list_all_behaviors`, then one
    /// `get_behavior_details` each) — the protocol has no batch form — so this is the
    /// one part of a load that is proportional to the device. It runs once per
    /// session, in the handshake, and never per frame or per layer.
    static func describeBehaviours(
        using client: StudioClient
    ) async -> [UInt32: BehaviourDescriptor] {
        let catalog = try? await loadBehaviourCatalog(using: client)
        return catalog?.descriptors ?? [:]
    }

    /// Every behaviour the device lists, at the resolution the Behaviour Picker
    /// needs: display names **and** the parameter metadata its editors are
    /// generated from.
    ///
    /// A session pays for the behaviour list **once**: `EditorSession` reads it as the
    /// last step of the connect sequence and publishes it, so the canvas, the Behaviour
    /// Picker and the Combos route share one round of requests rather than asking
    /// again, and the keycap labels' descriptors are derived from the same metadata.
    ///
    /// Throws when nothing could be described, and the caller must show it: an empty
    /// catalogue is not "this keyboard has no behaviours", it is "nothing here can be
    /// named", and a silent empty one leaves every keycap saying `#id` with no
    /// explanation (`EditorSession.behaviourCatalogFailure`).
    ///
    /// ## Why the all-refused case is a failure, and a partial one is not
    ///
    /// A refusal of one `get_behavior_details` is tolerated: each description is
    /// independent and the ids that answered are worth drawing (that id keeps its
    /// `#id` label). The reason the tolerance is honest there is that **the list
    /// proves the keyboard describes itself** — some ids answered, so the missing ones
    /// are a per-behaviour fact, not a statement about the keyboard's state.
    ///
    /// When *no* id answers, that reasoning is gone and the shape is diagnostic: the
    /// two behaviours tags are gated differently on real firmware. `list_all_behaviors`
    /// is one of exactly three **unsecured** tags (`SyntheticDeviceState.isSecured`, read
    /// from `app/src/studio/rpc.c`), while `get_behavior_details` is secured. So "the
    /// list answered, every description was refused" is the signature of a **locked**
    /// keyboard — the one device state that answers the list and refuses every
    /// description — and reporting it as success is what left a real locked-then-unlocked
    /// Temper with an empty picker and nothing on screen saying why. Throwing here is
    /// also what makes the unlock path the retry: `EditorSession` re-reads after an
    /// unlock only when `behaviourCatalogFailure` is set.
    ///
    /// The boundary, in one place: a list that named behaviours **and** not one of them
    /// described is a failure; anything else is a catalogue. A device that lists no
    /// behaviours at all really has none, and is not a failure (the loop never asks).
    /// The refusal reported is the first one the keyboard gave — on a locked keyboard
    /// that is its own `UNLOCK_REQUIRED`, which is the sentence the canvas shows.
    static func loadBehaviourCatalog(
        using client: StudioClient
    ) async throws -> BehaviourCatalog {
        let ids = try await client.listAllBehaviors()

        var metadata: [UInt32: BehaviourMetadata] = [:]
        var refusal: StudioError?
        for id in ids {
            do {
                metadata[id] = BehaviourMetadata(try await client.getBehaviorDetails(id: id))
            } catch {
                // The client only throws `StudioError`; anything else is still not a
                // description, and is remembered as such rather than dropped.
                refusal = refusal ?? (error as? StudioError) ?? .unexpectedResponse
            }
        }

        if !ids.isEmpty && metadata.isEmpty {
            throw refusal ?? .unexpectedResponse
        }
        return BehaviourCatalog(metadata: metadata)
    }
}
