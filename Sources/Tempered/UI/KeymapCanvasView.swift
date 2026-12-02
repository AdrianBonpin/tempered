import SwiftUI

/// The Keymap route: the layer strip, the canvas, and the line that says what is
/// on it.
///
/// This is the ticket-09 half of the detail pane. The Behaviour Picker (10), the
/// plain-English tooltips (11) and layer creation (12) drop into the same
/// screen; nothing here builds them, and nothing here assumes they exist. What
/// the canvas draws is a function of one `KeymapDocument` — the device's own
/// Physical Layout and keymap, read once — so a screenshot can be traced back to
/// what the keyboard said.
struct KeymapRouteView: View {
    let session: EditorSession

    @State private var model = KeymapModel()

    /// The removal confirm's subject, or `nil` when it is closed. A draft rather
    /// than a flag: the confirm has to name the layer and count what goes with it
    /// before the user says yes, and the draft is that naming.
    @State private var removalDraft: LayerRemovalDraft?

    /// The layer being renamed, or `nil` when the sheet is closed.
    @State private var renameDraft: LayerRenameDraft?

    @Environment(\.temperTheme) private var theme

    /// The modifier convention, injected at the window's root from the Settings
    /// pane. Read here only to hand to the model and to follow its changes.
    @Environment(\.modifierDisplay) private var modifierDisplay

    /// The namespace the canvas's two rotors and their targets are matched in —
    /// declared here, above both the canvas and the layer strip, because the layer
    /// rotor's entries name chips that belong to the strip while the rotor itself is
    /// declared on the canvas. One namespace for the window is what makes a row entry
    /// and a layer entry unambiguous, which is why the target ids are the two-case
    /// `KeymapRotorTarget` rather than bare numbers.
    @Namespace private var rotorNamespace

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                loading
            case .failed(let message):
                failure(message)
            case .ready(let document):
                if let layer = model.activeLayer {
                    loaded(document: document, layer: layer)
                } else {
                    empty(document)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One load per **readable** session, keyed on the session's own generation:
        // a route that appeared while the keyboard was locked got
        // `UNLOCK_REQUIRED` and is showing that failure, so the unlock has to
        // re-run this. SwiftUI re-runs a `.task` when its id changes, which is the
        // framework's own mechanism — no observer, no notification, nothing to
        // unsubscribe. A layer change, a zoom and a selection are still redraws of
        // what this already fetched — see `KeymapModel`.
        .task(id: session.documentGeneration) {
            guard let client = session.studioClient else { return }
            // The session's recognised profile is part of the load, not a second
            // step: it decides which Physical Layout is drawn and what a freshly
            // chosen behaviour starts with, and both belong to the one document the
            // canvas is a function of.
            await model.load(
                using: client,
                profile: session.deviceProfile,
                behaviours: session.behaviourCatalog,
                modifierDisplay: modifierDisplay
            )
        }
        // The Settings pane's choice, applied to a canvas that is already loaded: the
        // document is re-rendered from the keymap in hand, never re-read (the test
        // `testTheModifierConventionReachesTheCanvasAndCostsNoRequest` counts the
        // Frames to keep it that way).
        .onChange(of: modifierDisplay) { _, display in
            model.applyModifierDisplay(display)
        }
        // The behaviour metadata is the handshake's last read, and it lands after the
        // keymap above (`EditorSession.behaviourGeneration`): the canvas is already
        // drawn from the document, and this only puts the keyboard's own names on it.
        // A separate task, not a re-run of the load, because re-reading the keymap for a
        // catalogue would be a request the user did not ask for.
        .task(id: session.behaviourGeneration) {
            guard let catalog = session.behaviourCatalog else { return }
            model.applyBehaviours(catalog)
        }
        // **Discard Unsaved Changes** put the keyboard's RAM back to what its NVS
        // holds: the edits the undo history would replay no longer exist, so the
        // history is dropped (`KeymapModel.discardEdits`) rather than left able to
        // resurrect a change the user just discarded. The reload above is the other
        // half — the session bumps its generation when a discard lands — and the two
        // are different jobs: one forgets what the keyboard no longer holds, the
        // other redraws what it does.
        .onChange(of: session.unsavedChanges.discardGeneration) { _, _ in
            model.discardEdits()
        }
        // Removing a layer is a destructive verb, so it is behind a confirm that
        // names what it drops: which layer, and how many of its keys carry a
        // binding. The draft builds the sentence; this only shows it.
        .confirmationDialog(
            removalDraft?.title ?? "Remove this layer?",
            isPresented: removeConfirmation,
            titleVisibility: .visible
        ) {
            if let draft = removalDraft {
                Button(draft.confirmLabel, role: .destructive) {
                    guard let client = session.studioClient else { return }
                    Task { await model.removeLayer(draft, using: client) }
                }
                .accessibilityIdentifier("keymap.layers.remove.confirm")
            }
            Button("Cancel", role: .cancel) { removalDraft = nil }
        } message: {
            Text(removalDraft?.detail ?? "")
        }
        .sheet(item: $renameDraft) { draft in
            LayerRenameSheet(draft: draft) { renamed in
                guard let client = session.studioClient else { return }
                Task { await model.renameLayer(renamed, using: client) }
            }
        }
    }

    /// Whether the removal confirm is showing.
    private var removeConfirmation: Binding<Bool> {
        Binding(
            get: { removalDraft != nil },
            set: { isShowing in if !isShowing { removalDraft = nil } }
        )
    }

    // MARK: - States

    private var loading: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Reading the keymap and the Physical Layout…")
                .temperCaption()
                .accessibilityIdentifier("keymap.loading")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The keymap could not be read.")
                .temperBody()
            Text(message)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("keymap.failed")
        }
        .padding(18)
        .frame(maxWidth: 520, alignment: .leading)
        .temperPanel()
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// A device that answered with a keymap but no layers, or with a layout of no
    /// keys, is not an error — it is a keyboard with nothing to draw, and saying
    /// so is more useful than an empty pane that looks like a bug.
    private func empty(_ document: KeymapDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(document.layers.isEmpty ? "This keyboard reported no layers." : "This keyboard reported no keys.")
                .temperBody()
            Text("The canvas draws what the keyboard reports through keymap.get_keymap and keymap.get_physical_layouts. Nothing was reported, so nothing is drawn.")
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("keymap.empty")
        }
        .padding(18)
        .frame(maxWidth: 520, alignment: .leading)
        .temperPanel()
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loaded(document: KeymapDocument, layer: KeymapLayer) -> some View {
        VStack(spacing: 0) {
            KeymapLayerStrip(
                document: document,
                activeLayerID: layer.id,
                offer: model.creationOffer,
                isBusy: model.isWriting,
                rotorNamespace: rotorNamespace,
                onSelect: { model.select(layerID: $0) },
                onCreate: {
                    guard let client = session.studioClient else { return }
                    Task { await model.createLayer(using: client) }
                },
                onRemove: { removalDraft = model.removalDraft(for: layer.id) },
                onRename: { renameDraft = model.renameDraft(for: layer.id) }
            )
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            // A layer operation the keyboard refused, in its own words: the code
            // it answered with, then what that means. Shown where the offer was
            // made rather than in an alert, because it explains the control.
            if let failure = model.layerFailure {
                TemperRule()
                layerNotice(failure)
            }

            // The handshake's behaviour-metadata read, when it did not land: the
            // keycaps are saying `#id` and this is the sentence that says why. Session
            // state, not this model's — the read is one per session, and the Combos
            // route draws the same labels — and it clears by itself when an unlock lets
            // the re-read through.
            if let failure = session.behaviourCatalogFailure {
                TemperRule()
                catalogueNotice(failure)
            }

            TemperRule()

            KeymapCanvasView(
                document: document,
                layer: layer,
                selectedKey: model.selectedKey,
                rowOrder: model.rowOrder,
                advance: model.lastAdvance,
                rotorNamespace: rotorNamespace,
                onSelect: { model.select(key: $0) },
                onAssign: { model.beginAssign(at: $0) }
            )

            // The Behaviour Picker is the **bottom panel** of the IA — never a
            // flat keycode palette — and it exists only while a key is selected,
            // because it edits one key's binding.
            if let position = model.selectedKey {
                TemperRule()

                BehaviourPickerPanel(
                    session: session,
                    model: model,
                    document: document,
                    layer: layer,
                    position: position
                )
            }

            TemperRule()

            footer(document: document, layer: layer)
        }
    }

    /// A layer operation's refusal, with the protocol's own code in front of it.
    /// Why the keycaps are saying raw ids: the protocol's code, then what the missing
    /// metadata costs the screen. No Dismiss: the condition is the session's, and it
    /// ends when a read succeeds rather than when the user stops looking at it.
    private func catalogueNotice(_ failure: StudioError) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: TemperTypeScale.micro))
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityHidden(true)

            Text(failure.protocolCode ?? failure.refusalCode)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .accessibilityIdentifier("keymap.catalogue.notice.code")

            Text(failure.userFacing(.behaviourList))
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("keymap.catalogue.notice")

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    private func layerNotice(_ failure: LayerFailure) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: TemperTypeScale.micro))
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityHidden(true)

            Text(failure.protocolCode)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .accessibilityIdentifier("keymap.layers.notice.code")

            Text(failure.sentence)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("keymap.layers.notice")

            Spacer(minLength: 8)

            Button("Dismiss") { model.dismissLayerFailure() }
                .buttonStyle(.plain)
                .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .medium))
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("keymap.layers.notice.dismiss")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
    }

    private func footer(document: KeymapDocument, layer: KeymapLayer) -> some View {        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(document.layoutName)
                .temperTechnical(size: TemperTypeScale.micro)
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("keymap.layout-name")

            Text("·")
                .temperMicro()

            Text("\(document.geometry.keycaps.count) keys")
                .temperMicro()

            Text("·")
                .temperMicro()

            // The active layer, spelled out: this is the identifier the UI test
            // reads to prove a strip click actually changed what is drawn.
            Text(layer.displayName)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .accessibilityIdentifier("keymap.active-layer")

            Text("·")
                .temperMicro()

            Text("\(layer.bindings.count) bindings")
                .temperMicro()

            Spacer(minLength: 12)

            // A write in flight is a visible state, not an assumption (spec:
            // "in-flight writes are visibly in flight").
            if model.isWriting {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Writing…")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }
                .accessibilityIdentifier("keymap.write.inflight")
            }

            undoControls

            // "Select", not "click": the canvas is reachable by Tab, by VoiceOver's
            // Rows rotor and by each keycap's own actions, and a footer that told a
            // keyboard user to click was telling them the route was not for them.
            Text(model.selectedKeySummary ?? "Select a key to see its binding.")
                .temperMicro()
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier("keymap.selection")
                // The footer is one line wide by design; the tooltip carries the whole
                // sentence, and so does the element's own value.
                .help(model.selectedKeySummary ?? "Activate a key on the canvas to select it and open the Behaviour Picker.")

            // The same selection in plain English, beside the label rather than
            // inside it: a keycap has room for `LT CTL` and this sentence has
            // room to say what that means. Derived from the device's own
            // behaviour metadata (`BindingPhrase`), never from a table of ids.
            if let phrase = model.selectedPhrase {
                Text("·")
                    .temperMicro()

                Text(phrase)
                    .temperMicro()
                    .foregroundStyle(theme.color(.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("keymap.selection.phrase")
                    .help(phrase)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    /// ⌘Z and ⇧⌘Z, in the footer so they are reachable whenever the canvas is on
    /// screen — undo is a write of the prior binding, so it does not need the
    /// picker open, or even a selected key.
    private var undoControls: some View {
        HStack(spacing: 10) {
            Button("Undo") {
                guard let client = session.studioClient else { return }
                Task { await model.undo(using: client) }
            }
            .buttonStyle(.plain)
            .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .medium))
            .foregroundStyle(theme.color(model.canUndo ? .text : .textMuted))
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!model.canUndo)
            .accessibilityIdentifier("keymap.undo")
            .help("Write the previous binding back (⌘Z)")

            Button("Redo") {
                guard let client = session.studioClient else { return }
                Task { await model.redo(using: client) }
            }
            .buttonStyle(.plain)
            .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .medium))
            .foregroundStyle(theme.color(model.canRedo ? .text : .textMuted))
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!model.canRedo)
            .accessibilityIdentifier("keymap.redo")
            .help("Write the undone binding again (⇧⌘Z)")
        }
    }
}

/// The layer strip: one chip per layer, by the **display name** the keyboard
/// reports.
///
/// A layer is selected by its `layer_id`, not by its position in the list — a
/// keymap can be reordered, and an index would then mean a different layer. The
/// chips are mono type, because layer indices and names are one of the three
/// places the design language gives the technical face.
///
/// Ticket 12 extends it rather than replacing it: the chips still list and select
/// by `layer_id`, and the strip gains the three controls that manage layers within
/// the keyboard's reported bounds — create, remove and rename. What it may offer is
/// not decided here: `LayerCreationOffer` derives the create control's availability
/// from the headroom the keyboard reported, and `LayerRemovalDraft` says what a
/// removal would drop. The strip only shows those values.
private struct KeymapLayerStrip: View {
    @Environment(\.temperTheme) private var theme

    let document: KeymapDocument
    let activeLayerID: UInt32?
    let offer: LayerCreationOffer
    let isBusy: Bool

    /// The namespace the canvas's layer rotor matches its entries in: each chip is the
    /// rotor target for its layer's `layer_id`, so "Layers" in VoiceOver's rotor chooser
    /// moves the cursor onto the chip a person would otherwise have to Tab to.
    let rotorNamespace: Namespace.ID

    let onSelect: (UInt32) -> Void
    let onCreate: () -> Void
    let onRemove: () -> Void
    let onRename: () -> Void

    /// Whether the layer on screen is one the keyboard will let go.
    ///
    /// The first layer is the base layer: every keymap has one and
    /// `keymap.remove_layer` refuses index 0, so no remove is offered for it.
    private var canRemoveActiveLayer: Bool {
        guard let activeLayerID, let index = document.index(ofLayer: activeLayerID) else { return false }
        return index > 0
    }

    private var activeLayerName: String? { activeLayerID.flatMap(document.layer(id:))?.displayName }

    /// The layer-switch marks of the keymap on screen: which keys are layer keys, and
    /// which keys hold the layer being viewed open.
    ///
    /// Derived from the document the strip was handed, so a binding write that turns a
    /// key into (or out of) a layer key updates the strip in the same redraw as the
    /// canvas — there is no second copy to fall out of date.
    private var switches: LayerSwitchIndex { document.layerSwitches }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(document.layers) { layer in
                            chip(for: layer)
                        }
                    }
                    .padding(.vertical, 1)
                }

                Spacer(minLength: 8)

                // What the marks on the canvas mean, counted for the layer being
                // drawn. Beside the headroom, because both are facts about this
                // keyboard's layers rather than about one key.
                if let layerID = activeLayerID,
                   let summary = switches.summary(onLayer: layerID) {
                    Text(summary)
                        .temperMicro()
                        .foregroundStyle(theme.color(.accentMuted))
                        .help(switches.summaryHelp(onLayer: layerID) ?? summary)
                        .accessibilityIdentifier("keymap.layers.markers")
                }

                // The keyboard's layer headroom, in the keyboard's own number: the
                // Reserved Layers it can still claim.
                Text("\(document.availableLayers) free")
                    .temperMicro()
                    .help(reservedLayerHelp)
                    .accessibilityIdentifier("keymap.layers.available")

                createControl
                removeControl
                renameControl
            }

            // "Held open by …": why the layer on screen is on screen. A note rather
            // than a control, because there is nothing to do about it — the key that
            // holds this layer open is a key like any other, and the sentence says so
            // in its tooltip so nobody reads the mark as a lock.
            if let layerID = activeLayerID, let note = switches.heldOpenSummary(layerID: layerID) {
                heldOpenNote(note, layerID: layerID)
            }
        }
    }

    /// The strip's "held open by …" line.
    private func heldOpenNote(_ note: String, layerID: UInt32) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "hand.point.up.left")
                .font(.system(size: TemperTypeScale.micro))
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityHidden(true)

            Text(note)
                .temperMicro()
                .foregroundStyle(theme.color(.text))
                .accessibilityIdentifier("keymap.layers.held-open")
                .help(switches.heldOpenDetail(layerID: layerID) ?? "")

            Spacer(minLength: 0)
        }
    }

    /// The mechanism behind the headroom, in plain words — the tooltip that says
    /// why a keyboard can grow layers at all.
    private var reservedLayerHelp: String {
        let reserved = document.layers.isEmpty ? 0 : max(0, document.availableLayers)
        guard reserved > 0 else {
            return "Every Reserved Layer this keyboard declares is in use, so no further layer can be created. Removing a layer frees its slot."
        }
        return "\(reserved) of this keyboard's Reserved Layers are still free. A Reserved Layer is a layer its keymap declares, holding no bindings, so that layers can be created at runtime; creating one claims the lowest free slot."
    }

    // MARK: - Create

    /// "+ Layer": offered only while the keyboard reports room.
    ///
    /// Disabled rather than hidden at zero headroom, with the reason in its
    /// tooltip: a control that vanished would leave the user guessing whether
    /// Tempered can create layers at all. The help text is where the Reserved Layer
    /// mechanism is explained.
    private var createControl: some View {
        Button(action: onCreate) {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                Text("Layer")
                    .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .medium))
            }
            .foregroundStyle(theme.color(offer.isOffered ? .text : .textMuted))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                Capsule().fill(theme.color(.surface))
            }
            .overlay {
                Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
        }
        .buttonStyle(.plain)
        .disabled(!offer.isOffered || isBusy)
        .help(offer.help)
        .accessibilityIdentifier("keymap.layers.create")
        .accessibilityLabel(Text("Add a layer"))
    }

    // MARK: - Remove

    /// The remove affordance for the layer on screen. It opens the confirm; this
    /// control never removes anything itself.
    private var removeControl: some View {
        Button(action: onRemove) {
            Image(systemName: "trash")
                .font(.system(size: TemperTypeScale.micro, weight: .medium))
                .foregroundStyle(theme.color(canRemoveActiveLayer ? .text : .textMuted))
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canRemoveActiveLayer || isBusy)
        .help(removeHelp)
        .accessibilityIdentifier("keymap.layers.remove")
        .accessibilityLabel(Text("Remove the \(activeLayerName ?? "selected") layer"))
    }

    private var removeHelp: String {
        guard let activeLayerName else { return "Remove the layer on screen" }
        guard canRemoveActiveLayer else {
            return "The base layer cannot be removed: it is the keymap's first layer, and the keyboard will not let it go."
        }
        return "Remove the \(activeLayerName) layer, and the bindings on it. You will be asked to confirm."
    }

    // MARK: - Rename

    private var renameControl: some View {
        Button(action: onRename) {
            Image(systemName: "pencil")
                .font(.system(size: TemperTypeScale.micro, weight: .medium))
                .foregroundStyle(theme.color(activeLayerID == nil ? .textMuted : .text))
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(activeLayerID == nil || isBusy)
        .help(
            "Rename the \(activeLayerName ?? "selected") layer. This keyboard accepts up to \(document.maxLayerNameLength) characters."
        )
        .accessibilityIdentifier("keymap.layers.rename")
        .accessibilityLabel(Text("Rename the \(activeLayerName ?? "selected") layer"))
    }

    private func chip(for layer: KeymapLayer) -> some View {
        let isActive = layer.id == activeLayerID
        return Button {
            onSelect(layer.id)
        } label: {
            Text(layer.displayName)
                .font(theme.font(.technical, size: TemperTypeScale.micro, weight: isActive ? .semibold : .regular))
                .foregroundStyle(theme.color(isActive ? .text : .textMuted))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background {
                    Capsule().fill(isActive ? theme.color(.surfaceRaised) : theme.color(.surface))
                }
                .overlay {
                    Capsule().strokeBorder(
                        theme.color(isActive ? .accent : .border),
                        lineWidth: TemperBorder.width
                    )
                }
                // A layer name can be as long as the keyboard allows and the capsule
                // has one line's room: it shrinks before it clips, and the full name is
                // the chip's label and its tooltip.
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .buttonStyle(.plain)
        .animation(TemperMotion.curve(), value: isActive)
        .accessibilityIdentifier("keymap.layer.\(layer.id)")
        .accessibilityLabel(Text(layer.displayName))
        .accessibilityValue(Text(chipValue(for: layer, isActive: isActive)))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityRotorEntry(id: KeymapRotorTarget.layer(layer.id), in: rotorNamespace)
        // The chip draws an abbreviation-sized name inside a capsule. A long display
        // name has nowhere to go but the tooltip (and the accessibility label above,
        // which always carries the whole thing).
        .help(chipHelp(for: layer))
    }

    /// What a chip says about its layer beyond its name: whether it is current, and —
    /// the ticket's "inside the layer strip's summary copy" — whether a key holds it
    /// open. A screen reader hears the same sentence the strip draws as its note.
    private func chipValue(for layer: KeymapLayer, isActive: Bool) -> String {
        let current = isActive ? "Current layer" : "Not the current layer"
        guard let note = switches.heldOpenSummary(layerID: layer.id) else { return current }
        return "\(current). \(note)."
    }

    /// The chip's tooltip: what activating it shows, and what the mark on the keys that
    /// hold it open means.
    private func chipHelp(for layer: KeymapLayer) -> String {
        let base = "Show the \(layer.displayName) layer"
        guard let detail = switches.heldOpenDetail(layerID: layer.id) else { return base }
        return "\(base). \(detail)"
    }
}

/// The canvas itself: every keycap of the device's Physical Layout, drawn where
/// the layout says, rotated about the origin the layout declares.
///
/// Nothing here computes geometry. `KeycapGeometry` carries the rect and the
/// pivot, `KeymapViewport` carries the one scale-and-translate that maps key
/// units onto points, and this view paints the result — which is what makes the
/// unit tests of those two types statements about the picture.
///
/// Zoom is explicit (-, +, Fit) *and* a pinch, because a canvas that only answers
/// a trackpad gesture is not discoverable. Both go through `KeymapZoom`, so the
/// steps are the same and the read-out cannot disagree with the scale.
private struct KeymapCanvasView: View {
    @Environment(\.temperTheme) private var theme

    let document: KeymapDocument
    let layer: KeymapLayer
    let selectedKey: Int?

    /// The order the keys are walked in — the same value quick-assign advances by, so
    /// the rotors, the "Next key" action and an assign cannot disagree about the
    /// keyboard's shape.
    let rowOrder: KeymapRowOrder

    /// The last quick-assign step, if any: the canvas announces it and, at the end of a
    /// walk, takes VoiceOver's focus back onto the key that was written.
    let advance: KeymapAdvance?

    /// Where the two rotors' entries and targets are matched.
    let rotorNamespace: Namespace.ID

    let onSelect: (Int?) -> Void
    let onAssign: (Int) -> Void

    @State private var zoom: Double = KeymapZoom.fit

    /// Which keycap VoiceOver's cursor is on.
    ///
    /// Written in exactly two places, both of them a **deliberate move of the user's
    /// attention**: the "Previous key"/"Next key" actions, and the end of a
    /// quick-assign walk (where the picker closes underneath the user). It is never
    /// written on a plain selection, and never while a walk continues — see
    /// `KeymapAdvance.focusKeyPosition` for why focus stays in the picker there.
    @AccessibilityFocusState private var focusedKey: Int?

    /// Points between the layout's edge and the canvas's, at the fit scale.
    private static let margin: Double = 18

    /// The rotors for the layer on screen: one entry per row of `rowOrder`, one per
    /// layer the keyboard reported.
    private var rotors: KeymapRotors {
        KeymapRotors(rowOrder: rowOrder, layers: document.layers, activeLayerID: layer.id)
    }

    /// What the canvas says about itself: what is on it, and how to move around it
    /// without a pointer.
    ///
    /// Takes the marks rather than deriving them: the body already classified the
    /// document once, and the hint is read from the same value the keycaps were drawn
    /// from.
    private func canvasHint(_ switches: LayerSwitchIndex) -> String {
        let keys = document.geometry.keycaps.count
        let rows = rowOrder.rows.count
        let hint = "\(keys) keys in \(rows) rows. "
            + "The \(KeymapRotors.rowsRotorName) rotor walks the keyboard a row at a time, "
            + "and \(KeymapRotors.layersRotorName) moves to a layer. "
            + "Each key is a button that selects it and opens the Behaviour Picker."
        // Where a VoiceOver user finds out that some keys wear a badge at all, since a
        // badge is paint and a hint is the only place a canvas can say what its marks
        // mean. The count is the marks on the layer on screen, not the whole keymap.
        let marked = switches.markers(onLayer: layer.id).count
        guard marked > 0 else { return hint }
        let subject = marked == 1 ? "1 key on this layer is a layer key" : "\(marked) keys on this layer are layer keys"
        return hint + " " + subject + ", marked with a layers badge; each one's value says which layer it opens."
    }

    var body: some View {
        // One classification per render, for the whole canvas: every keycap asks it
        // whether it carries a mark, and re-deriving the keymap's layer keys 36 times
        // would be 36 times the work for the same answer.
        let switches = document.layerSwitches

        return GeometryReader { proxy in
            let framing = KeymapCanvasFraming.framing(
                content: document.geometry.contentBounds,
                in: proxy.size,
                padding: Self.margin,
                zoom: zoom
            )

            // A scroll view rather than a clip: zoomed past fit the layout is
            // bigger than the pane, and a key you cannot reach is a key you
            // cannot click. At or below fit the content is centred and there is
            // nothing to scroll.
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    theme.color(.canvas)

                    ForEach(document.geometry.keycaps) { keycap in
                        let label = document.label(forKey: keycap.position, in: layer)
                        let marker = switches.marker(onLayer: layer.id, at: keycap.position)
                        KeycapView(
                            keycap: keycap,
                            drawing: framing.viewport.drawing(of: keycap),
                            label: label,
                            accessibility: KeycapAccessibility(
                                position: keycap.position,
                                binding: label.spokenBinding,
                                isSelected: keycap.position == selectedKey,
                                rowOrder: rowOrder,
                                marker: marker
                            ),
                            marker: marker,
                            isSelected: keycap.position == selectedKey,
                            rowTarget: rotors.rowTarget(containing: keycap.position)?.id,
                            rotorNamespace: rotorNamespace,
                            focusedKey: $focusedKey,
                            onSelect: { onSelect(keycap.position) },
                            onAction: { perform($0, at: keycap.position) }
                        )
                    }
                }
                .frame(width: framing.drawSize.width, height: framing.drawSize.height, alignment: .topLeading)
                .contentShape(Rectangle())
                // Clicking the canvas away from a key clears the selection, as a
                // desktop canvas should. It is a pointer **convenience, not the only
                // path**: the Behaviour Picker's Done button and each keycap's "Clear
                // selection" action do the same thing from the keyboard and from
                // VoiceOver's rotor, so no flow needs this gesture.
                .onTapGesture { onSelect(nil) }
                // A pinch is the same operation as the buttons, not a second one.
                .simultaneousGesture(
                    MagnifyGesture()
                        .onEnded { value in
                            zoom = KeymapZoom.clamped(zoom * value.magnification)
                        }
                )
            }
            .animation(TemperMotion.curve(), value: zoom)
            .animation(TemperMotion.curve(), value: layer.id)
            .overlay(alignment: .bottomTrailing) {
                KeymapZoomControls(zoom: $zoom)
                    .padding(12)
            }
        }
        // Reflow is free: a new window size means a new `proxy.size`, which means
        // a new fit. There is no stored scale to fall out of date.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        // Encodes the layer in the tree, so a test can assert that a strip click
        // changed what is drawn without looking at pixels.
        .accessibilityIdentifier("keymap.canvas.layer.\(layer.id)")
        .accessibilityLabel(Text("Keymap canvas, \(document.layoutName), \(layer.displayName) layer"))
        // Where a VoiceOver user finds out that the canvas has rotors at all — a
        // rotor nobody knows about is a rotor nobody uses.
        .accessibilityHint(Text(canvasHint(switches)))
        // The two rotors. Rows come from `KeymapRowOrder`, whose rows are also the
        // order quick-assign walks, so what a rotor calls row 2 and what an assign
        // advances into are the same keys by construction.
        .accessibilityRotor(KeymapRotors.rowsRotorName) {
            ForEach(rotors.rows) { (entry: KeymapRotors.RowEntry) in
                AccessibilityRotorEntry(Text(entry.label), id: entry.id, in: rotorNamespace)
            }
        }
        .accessibilityRotor(KeymapRotors.layersRotorName) {
            ForEach(rotors.layers) { (entry: KeymapRotors.LayerEntry) in
                AccessibilityRotorEntry(Text(entry.label), id: entry.id, in: rotorNamespace)
            }
        }
        // A quick-assign step, said out loud. Focus follows the step where the target
        // element survives it, and is put deliberately back on the canvas where it
        // does not: the end of the walk closes the picker, and leaving VoiceOver's
        // cursor on a view that has just gone is the "jump to nowhere" this ticket is
        // about.
        .onChange(of: advance) { _, step in
            guard let step else { return }
            if let position = step.focusKeyPosition {
                focusedKey = position
            }
            AccessibilityNotification.Announcement(step.announcement(rowOrder: rowOrder)).post()
        }
    }

    /// One of a keycap's custom actions, performed on its behalf.
    ///
    /// The two walks move the selection *and* the focus, because the user asked to
    /// move; selecting is the only thing a mouse-free "choose this key" gesture needs
    /// to do.
    private func perform(_ action: KeycapAction, at position: Int) {
        switch action {
        case .select:
            onSelect(position)
        case .assignBehaviour:
            onAssign(position)
        case .previousKey:
            guard let previous = rowOrder.position(before: position) else { return }
            onSelect(previous)
            focusedKey = previous
        case .nextKey:
            guard let next = rowOrder.position(after: position) else { return }
            onSelect(next)
            focusedKey = next
        case .clearSelection:
            onSelect(nil)
        }
    }
}

/// One keycap: the shape, its two lines of label, the selection, and its voice.
///
/// The keycap is a button so it can be selected, and one accessibility element so a
/// screen reader hears one key rather than two fragments. What it says is
/// `KeycapAccessibility`'s: identity in the **label**, the binding in the
/// **value**, what activating it does in the **hint**, and select / assign / walk /
/// clear in the **Actions rotor** — four attributes holding four different facts,
/// which is the difference between a canvas a VoiceOver user can edit and a canvas
/// whose every key is named after the binding it happened to hold.
///
/// The rotation is applied with the pivot the firmware declared — expressed as an
/// anchor on the *drawn* frame, which is the only way SwiftUI's `rotationEffect`
/// turns a view about a point that is not its centre. The frame is the drawn one
/// (inside the rendering inset), so the anchor is `KeycapDrawing`'s, recomputed from
/// the declared `(rx, ry)` in points rather than reused from `KeycapGeometry`.
private struct KeycapView: View {
    @Environment(\.temperTheme) private var theme

    let keycap: KeycapGeometry

    /// The keycap as the canvas paints it: the declared rect pulled in by the
    /// rendering inset, with the declared pivot already re-expressed for the smaller
    /// frame. The view does no geometry of its own — see `KeymapViewport.drawing(of:)`.
    let drawing: KeycapDrawing

    let label: KeycapLabel
    let accessibility: KeycapAccessibility

    /// The layer-switch mark this key carries, when it is a layer key: drawn as a
    /// badge in its corner, and already spoken in `accessibility.value`.
    let marker: LayerSwitchMarker?

    let isSelected: Bool

    /// The row rotor entry this key is the target of, when it is the first key of its
    /// row; `nil` for every other key.
    let rowTarget: KeymapRotorTarget?

    let rotorNamespace: Namespace.ID
    let focusedKey: AccessibilityFocusState<Int?>.Binding
    let onSelect: () -> Void
    let onAction: (KeycapAction) -> Void

    var body: some View {
        if let rowTarget {
            keycapBody.accessibilityRotorEntry(id: rowTarget, in: rotorNamespace)
        } else {
            keycapBody
        }
    }

    private var keycapBody: some View {
        let rect = drawing.rect

        return Button(action: onSelect) {
            VStack(spacing: max(1, rect.height * 0.02)) {
                if let micro = label.microCopy {
                    Text(micro)
                        .font(theme.font(.technical, size: secondarySize(rect)))
                        .foregroundStyle(theme.color(isSelected ? .accentMuted : .textMuted))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }

                // Two lines, not one: a behaviour with no parameters says its
                // whole display name ("STUDIO UNLOCK"), and a single truncated
                // line would say "STUDIO UN…" instead of what the key does.
                Text(label.primary)
                    .font(theme.font(.technical, size: primarySize(rect), weight: .medium))
                    .foregroundStyle(theme.color(.text))
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, rect.width * 0.08)
            .frame(width: rect.width, height: rect.height)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                    .fill(theme.color(isSelected ? .surfaceRaised : .surface))
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                    .strokeBorder(
                        // Selection is a component boundary, so WCAG 1.4.11 asks for
                        // 3:1 against what the ring sits on. The ring is on the
                        // *selected* fill (`surfaceRaised`), where `accent` is 2.88:1
                        // in dark and `accentMuted` is 5.86:1 (7.78:1 on the canvas
                        // outside it). In light the two are the same value — the
                        // light palette's `accentMuted` *is* `accent` — so this
                        // changes the dark ring alone and the light ring not at all
                        // (4.70:1 either way). A thicker stroke would not have
                        // helped: 2 px of 2.88:1 blue is still 2.88:1 blue, and the
                        // selected keycap already doubles the hairline. See
                        // docs/tickets/tempered-native-client/22-accessibility-deep-pass.md.
                        theme.color(isSelected ? .accentMuted : .border),
                        lineWidth: isSelected ? 2 : TemperBorder.width
                    )
            }
            // The layer-switch mark: a badge in the keycap's top-trailing corner, on
            // every layer whose binding is a `&mo`/`&lt`/`&to`. Presentational — the
            // key is still a plain button with the same actions — and spoken through
            // the element's value, so VoiceOver hears exactly this mark. Decorative
            // here, hence hidden: the keycap is one element and this is a child of it.
            .overlay(alignment: .topTrailing) {
                if marker != nil {
                    markerBadge(in: rect)
                }
            }
        }
        .buttonStyle(.plain)
        .rotationEffect(
            .degrees(drawing.rotationDegrees),
            anchor: UnitPoint(x: drawing.rotationAnchor.x, y: drawing.rotationAnchor.y)
        )
        .position(x: rect.midX, y: rect.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("keymap.key.\(keycap.position)")
        .accessibilityLabel(Text(accessibility.label))
        .accessibilityValue(Text(accessibility.value))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityFocused(focusedKey, equals: keycap.position)
        // The Actions rotor: the same verbs a pointer user gets from the picker, in
        // the order `KeycapAction.offered` says they are available. Each entry is a
        // real `Button`, which is how SwiftUI publishes a custom accessibility action.
        .accessibilityActions {
            Button(KeycapAction.select.rawValue) { onAction(.select) }
            Button(KeycapAction.assignBehaviour.rawValue) { onAction(.assignBehaviour) }
            if accessibility.actions.contains(.previousKey) {
                Button(KeycapAction.previousKey.rawValue) { onAction(.previousKey) }
            }
            if accessibility.actions.contains(.nextKey) {
                Button(KeycapAction.nextKey.rawValue) { onAction(.nextKey) }
            }
            if accessibility.actions.contains(.clearSelection) {
                Button(KeycapAction.clearSelection.rawValue) { onAction(.clearSelection) }
            }
        }
        // One attribute, one sentence: macOS publishes a tooltip and an accessibility
        // hint into the **same** `AXHelp`, so the hint is also what a pointer user
        // reads on hover, and there is no `.help` here to disagree with it. What the
        // keycap draws is the binding itself, and its overflow strategies are the
        // shrink-to-fit it is drawn at, the zoom controls, and the value above.
        .accessibilityHint(Text(accessibility.hint))
        .accessibilityAction { onSelect() }
    }

    /// The mark a layer key carries: the layers glyph, tinted the accent and sized to
    /// the key it sits on, so it survives zoom the same way the keycap does.
    ///
    /// The badge is a flag, not a sentence: which layer the key opens is said in words
    /// in the element's value (`holds CTL open while held`), where there is room for
    /// them, and the badge is what makes a sighted user look for that sentence.
    private func markerBadge(in rect: CGRect) -> some View {
        let side = max(6, min(11, min(rect.width, rect.height) * 0.2))
        return Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: side * 0.8, weight: .semibold))
            .foregroundStyle(theme.color(isSelected ? .text : .accentMuted))
            .frame(width: side, height: side)
            .padding(side * 0.28)
            // Decorative: the keycap publishes one element with `.ignore`d children, and
            // the mark is already in that element's value. Hiding it keeps it out of the
            // accessibility tree rather than announcing a second, nameless element.
            .accessibilityHidden(true)
    }

    /// The corner radius follows the keycap, so a zoomed-out canvas does not draw
    /// pill-shaped keys and a zoomed-in one does not draw squares.
    private func cornerRadius(_ rect: CGRect) -> Double {
        min(TemperRadius.md + 2, min(rect.width, rect.height) * 0.16)
    }

    /// Type that fits inside the keycap it is drawn on.
    ///
    /// Proportional to the key, floored at 7 pt: below the 10 pt `micro` token,
    /// because a keycap that is itself 22 pt tall cannot hold 10 pt type — and
    /// capped at the `body` token so a zoomed-in canvas does not turn labels into
    /// headlines. The monospaced face is what keeps the floor legible.
    private func primarySize(_ rect: CGRect) -> Double {
        min(max(rect.height * 0.3, 7), TemperTypeScale.body)
    }

    private func secondarySize(_ rect: CGRect) -> Double {
        min(max(rect.height * 0.21, 6), TemperTypeScale.micro)
    }
}

/// The zoom controls: the two steps, the current scale, and the way back to fit.
private struct KeymapZoomControls: View {
    @Environment(\.temperTheme) private var theme
    @Binding var zoom: Double

    var body: some View {
        HStack(spacing: 2) {
            stepButton(
                symbol: "minus",
                identifier: "keymap.zoom.out",
                help: "Zoom out"
            ) {
                zoom = KeymapZoom.stepped(zoom, inwards: false)
            }

            Text(KeymapZoom.readout(zoom))
                .temperTechnical(size: TemperTypeScale.micro)
                .foregroundStyle(theme.color(.textMuted))
                .frame(minWidth: 34)
                .accessibilityIdentifier("keymap.zoom.readout")

            stepButton(
                symbol: "plus",
                identifier: "keymap.zoom.in",
                help: "Zoom in"
            ) {
                zoom = KeymapZoom.stepped(zoom, inwards: true)
            }

            Text("·")
                .temperMicro()

            Button("Fit") {
                zoom = KeymapZoom.fit
            }
            .buttonStyle(.plain)
            .font(theme.font(.technical, size: TemperTypeScale.micro, weight: .medium))
            .foregroundStyle(theme.color(.textMuted))
            .help("Fit the whole layout in the window")
            .accessibilityIdentifier("keymap.zoom.reset")
            .accessibilityLabel(Text("Fit the whole layout in the window"))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            Capsule().fill(theme.color(.surface))
        }
        .overlay {
            Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
        }
    }

    private func stepButton(
        symbol: String,
        identifier: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                .foregroundStyle(theme.color(.text))
                .frame(width: 18, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text(help))
        .help(help)
    }
}

/// The rename sheet: one field, the keyboard's limit, and the two buttons.
///
/// The field is bound through `LayerRenameDraft.limited(_:to:)`, so the name cannot
/// exceed what `keymap.set_layer_props` accepts — typing more simply keeps nothing.
/// That is the client's validation, not the firmware's: the keyboard answers
/// `SET_LAYER_PROPS_RESP_ERR_GENERIC` for an over-long name, and AGENTS.md is clear
/// that nothing invalid reaches the wire.
private struct LayerRenameSheet: View {
    @Environment(\.temperTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    let draft: LayerRenameDraft
    let onCommit: (LayerRenameDraft) -> Void

    @State private var text: String

    init(draft: LayerRenameDraft, onCommit: @escaping (LayerRenameDraft) -> Void) {
        self.draft = draft
        self.onCommit = onCommit
        _text = State(initialValue: draft.text)
    }

    /// The field's text, clamped on every keystroke.
    private var limited: Binding<String> {
        Binding(
            get: { text },
            set: { text = LayerRenameDraft.limited($0, to: draft.maxNameLength) }
        )
    }

    private var characterCount: Int { text.unicodeScalars.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename layer")
                .temperBody()

            TextField("Layer name", text: limited)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
                .accessibilityIdentifier("keymap.layers.rename.text")

            HStack(spacing: 8) {
                Text("\(characterCount)/\(draft.maxNameLength)")
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("keymap.layers.rename.count")

                Text(draft.limitNote)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("keymap.layers.rename.limit")
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("keymap.layers.rename.cancel")

                Button("Rename") {
                    var committed = draft
                    committed.setText(text)
                    onCommit(committed)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.isEmpty)
                .accessibilityIdentifier("keymap.layers.rename.commit")
            }
        }
        .padding(18)
        .frame(width: 340, alignment: .leading)
    }
}

/// The removal sheet's draft is its own identity, for `.sheet(item:)`.
extension LayerRenameDraft: Identifiable {
    /// The layer being renamed. Two drafts for one layer are the same sheet.
    public var id: UInt32 { layerID }
}

#Preview {
    KeymapRouteView(session: EditorSession())
        .temperTheme()
        .frame(width: 900, height: 560)
}
