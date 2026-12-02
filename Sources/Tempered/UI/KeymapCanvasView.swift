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
            await model.load(using: client, profile: session.deviceProfile)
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

            TemperRule()

            KeymapCanvasView(
                document: document,
                layer: layer,
                selectedKey: model.selectedKey,
                onSelect: { model.select(key: $0) }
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

            Text(model.selectedKeySummary ?? "Click a key to select it.")
                .temperMicro()
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityIdentifier("keymap.selection")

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

    var body: some View {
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
    }

    /// The mechanism behind the headroom, in plain words — the tooltip that says
    /// why a keyboard can grow layers at all.
    private var reservedLayerHelp: String {
        let reserved = document.layers.isEmpty ? 0 : max(0, document.availableLayers)
        guard reserved > 0 else {
            return "Every Reserved Layer this keyboard declares is in use, so no further layer can be created. Removing a layer frees its slot."
        }
        return "\(reserved) of this keyboard's Reserved Layers are still free. A Reserved Layer is an empty layer its keymap declares so that layers can be created at runtime; creating one claims the lowest free slot."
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
        }
        .buttonStyle(.plain)
        .animation(TemperMotion.curve(), value: isActive)
        .accessibilityIdentifier("keymap.layer.\(layer.id)")
        .accessibilityLabel(Text(layer.displayName))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .help("Show the \(layer.displayName) layer")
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
    let onSelect: (Int?) -> Void

    @State private var zoom: Double = KeymapZoom.fit

    /// Points between the layout's edge and the canvas's, at the fit scale.
    private static let margin: Double = 18

    var body: some View {
        GeometryReader { proxy in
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
                        KeycapView(
                            keycap: keycap,
                            viewport: framing.viewport,
                            label: document.label(forKey: keycap.position, in: layer),
                            isSelected: keycap.position == selectedKey,
                            onSelect: { onSelect(keycap.position) }
                        )
                    }
                }
                .frame(width: framing.drawSize.width, height: framing.drawSize.height, alignment: .topLeading)
                .contentShape(Rectangle())
                // Clicking the canvas away from a key clears the selection, as a
                // desktop canvas should.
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
    }
}

/// One keycap: the shape, its two lines of label, and the selection.
///
/// The keycap is a button so it can be selected, and one accessibility element so
/// a screen reader hears "Key 31, Q, Key Press" rather than two fragments. The
/// rotation is applied with the pivot `KeycapGeometry` derived from the declared
/// `(rx, ry)` — expressed as an anchor, which is the only way SwiftUI's
/// `rotationEffect` turns a view about a point that is not its centre.
private struct KeycapView: View {
    @Environment(\.temperTheme) private var theme

    let keycap: KeycapGeometry
    let viewport: KeymapViewport
    let label: KeycapLabel
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        let rect = viewport.rect(keycap.rect)

        Button(action: onSelect) {
            VStack(spacing: max(1, rect.height * 0.02)) {
                if let secondary = label.secondary {
                    Text(secondary)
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
                        theme.color(isSelected ? .accent : .border),
                        lineWidth: isSelected ? 2 : TemperBorder.width
                    )
            }
        }
        .buttonStyle(.plain)
        .rotationEffect(
            .degrees(keycap.rotationDegrees),
            anchor: UnitPoint(x: keycap.rotationAnchor.x, y: keycap.rotationAnchor.y)
        )
        .position(x: rect.midX, y: rect.midY)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("keymap.key.\(keycap.position)")
        .accessibilityLabel(Text(label.accessibility))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .help(label.accessibility)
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
