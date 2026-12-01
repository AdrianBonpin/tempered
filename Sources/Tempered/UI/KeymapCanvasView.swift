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
            await model.load(using: client)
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
                onSelect: { model.select(layerID: $0) }
            )
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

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

    private func footer(document: KeymapDocument, layer: KeymapLayer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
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
private struct KeymapLayerStrip: View {
    @Environment(\.temperTheme) private var theme

    let document: KeymapDocument
    let activeLayerID: UInt32?
    let onSelect: (UInt32) -> Void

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
            // Reserved Layers it can still claim. Read-only here — ticket 12 is
            // what offers creation.
            Text("\(document.availableLayers) free")
                .temperMicro()
                .help("This keyboard can still create \(document.availableLayers) layers: its Reserved Layers.")
                .accessibilityIdentifier("keymap.layers.available")
        }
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

#Preview {
    KeymapRouteView(session: EditorSession())
        .temperTheme()
        .frame(width: 900, height: 560)
}
