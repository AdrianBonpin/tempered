import SwiftUI

/// The **Keyboard Test**: the canvas, lit by the keys a person actually presses.
///
/// The surface is a status card and a canvas, and the card is never blank. Whatever is
/// happening — checking consent, needing it, refused, no HID interface, two candidates,
/// seized, failed, observing — the headline and the paragraph say which, because a test
/// that shows nothing is indistinguishable from a test that is broken.
///
/// The keymap is drawn whenever it has been read, **even when nothing is being observed**: it
/// is then unlit — no glow, no inferred layer, no "held open by" claim — and the card says
/// why. Only a keymap that could not be read at all (a locked session's refused read) leaves
/// the pane without one, because then there is genuinely nothing to draw.
///
/// Three limits are stated on the surface itself rather than left to be discovered
/// (ADR 0004: the honest degraded state, not a silent claim):
///
/// - the layer on screen is **inferred** from the presses, and labelled so — the protocol
///   carries no active-layer notification;
/// - `&trans`, `&none` and layer keys emit nothing a HID observer can see, named in the
///   footer with what each one does;
/// - two keys that share a binding both glow, and the shared-binding sentence says why.
///
/// It is drawn only where a session offers it (`KeyboardTestOffer`): absent in Demo Mode,
/// and offered over a cable and over Bluetooth — where the scoping it can prove differs, so
/// the card says how sure it is, which is why nothing here asks whether the session is a demo.
struct KeyboardTestView: View {
    let session: EditorSession
    @Environment(\.temperTheme) private var theme

    /// The Settings pane's modifier convention, read from the window's root like every other
    /// surface that names a modifier: the keycaps this test lights and the sentences that say
    /// what was pressed must spell `⌘` (or `⊞`, or `LGUI`) the way the rest of the app does.
    @Environment(\.modifierDisplay) private var modifierDisplay

    @State private var model = KeyboardTestModel()

    /// The narrowest this route is measured at. Below it the card's and the footer's
    /// sentences wrap so hard that the column's *minimum* height runs into thousands of
    /// points — and `NavigationSplitView` takes its detail column's minimum height as gospel,
    /// so a measurement at a hundred points wide inflates the window exactly as an unbounded
    /// height does. 360 is where the copy still reads a phrase to a line, and a keyboard
    /// canvas narrower than that is not worth drawing.
    private static let minimumWidth: Double = 360

    var body: some View {
        let presentation = model.presentation

        // The pane's height is the split view's to give, and `BoundedHeight` is the box that
        // says so: nothing in the column below has to know that an unbounded proposal exists.
        return BoundedHeight(minimumWidth: Self.minimumWidth) {
            VStack(alignment: .leading, spacing: 0) {
                statusCard(presentation)

                TemperRule()

                // The keymap is drawn whenever it was read — even while nothing is being
                // watched, unlit, with the card above saying why. A canvas-less pane under a
                // card that explains its own absence is the thing this surface must not be.
                if let document = model.loadedDocument,
                   let canvas = presentation.canvas,
                   let layer = document.layer(id: canvas.layer.layerID) {
                    layerStrip(canvas: canvas)

                    TemperRule()

                    keymapCanvas(document: document, layer: layer, canvas: canvas)
                } else {
                    Spacer(minLength: 0)
                }

                TemperRule()

                footer(canvas: presentation.canvas)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(theme.color(.canvas))
        // Opening the surface is the one thing that may ask for Input Monitoring — not
        // the app's launch, not the session's start (spec: consent-first HID).
        .onAppear { model.open(offer: session.keyboardTestOffer) }
        // Closing it stops the observation: nothing is watched while the person edits
        // something else.
        .onDisappear { model.close() }
        // One read of the keymap per readable session, keyed on the session's own
        // generation so an unlock re-runs it (the keymap is a secured handler).
        .task(id: session.documentGeneration) {
            guard let client = session.studioClient else { return }
            await model.loadKeymap(using: client, modifierDisplay: modifierDisplay)
        }
        // The convention changing under an open test: the document is re-rendered from the
        // keymap in hand, never re-read (the canvas's own rule, and no Frame is spent).
        .onChange(of: modifierDisplay) { _, display in
            model.applyModifierDisplay(display)
        }
        // A press, said out loud. Keyed on a token so a HID report that repeats while a
        // key is held announces once.
        .onChange(of: model.announcementToken) { _, _ in
            guard !model.announcement.isEmpty else { return }
            AccessibilityNotification.Announcement(model.announcement).post()
        }
    }

    // MARK: - The status card

    private func statusCard(_ presentation: KeyTestPresentation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol(for: presentation.stage))
                    .font(.system(size: TemperTypeScale.body))
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityHidden(true)

                Text(presentation.headline)
                    .temperBody()
                    .foregroundStyle(theme.color(.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.headline")

                Spacer(minLength: 8)

                if let code = presentation.code {
                    Text(code)
                        .temperTechnical(size: TemperTypeScale.micro)
                        .foregroundStyle(theme.color(.textMuted))
                        .accessibilityIdentifier("keytest.code")
                }

                stageBadge(presentation)
            }

            Text(presentation.detail)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("keytest.detail")

            if let action = presentation.action {
                actionButton(action)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        // The whole card is one stop for VoiceOver: the state, then the paragraph, then
        // (when there is one) the button, which stays its own element.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(presentation.accessibilityIdentifier)
        .accessibilityLabel(Text(presentation.headline))
        .accessibilityValue(Text(presentation.detail))
    }

    /// The one button a consent state offers. Requesting is the prompt; refusing earlier
    /// leaves System Settings, which is opened by URL so the pane is a click away.
    private func actionButton(_ action: KeyTestAction) -> some View {
        Button {
            switch action {
            case .requestConsent: model.requestConsent()
            case .openSettings:
                if let url = model.settingsURL() { NSWorkspace.shared.open(url) }
            }
        } label: {
            Text(action.label)
        }
        .buttonStyle(TemperPrimaryButtonStyle())
        .accessibilityIdentifier("keytest.action")
        .padding(.top, 2)
    }

    /// One word for which stage is on screen, so a screenshot says it without reading.
    private func stageBadge(_ presentation: KeyTestPresentation) -> some View {
        Text(badge(for: presentation.stage))
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay {
                Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
            }
            .accessibilityHidden(true)
    }

    private func badge(for stage: KeyTestPresentation.Stage) -> String {
        switch stage {
        case .observing: "Watching"
        case .checkingConsent, .needsConsent: "Permission"
        case .scoping: "Finding it"
        case .cannotIdentifyPort, .noHIDInterface, .noBluetoothHIDNode: "No device"
        case .needsConfirmation: "Confirm"
        case .seized: "Seized"
        case .notPermitted, .captureFailed: "Stopped"
        }
    }

    private func symbol(for stage: KeyTestPresentation.Stage) -> String {
        switch stage {
        case .observing: "waveform.path.ecg"
        case .checkingConsent, .needsConsent, .notPermitted: "hand.raised"
        case .scoping: "magnifyingglass"
        case .cannotIdentifyPort, .noHIDInterface: "questionmark.circle"
        case .noBluetoothHIDNode: "keyboard.badge.ellipsis"
        case .needsConfirmation: "keyboard"
        case .seized: "exclamationmark.triangle"
        case .captureFailed: "xmark.octagon"
        }
    }

    // MARK: - The layer strip

    /// The layers, with the drawn one marked — and the word **inferred** where the layer is
    /// an inference rather than a choice. Pinning a layer is what a person does when the
    /// inference is not what they wanted to look at.
    private func layerStrip(canvas: KeyTestCanvas) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(canvas.layers) { chip in
                    layerChip(chip)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("keytest.layers")
        // The inference, in words, beside the strip that says "inferred" in a badge: a
        // badge alone would leave the *reason* unsaid.
        .overlay(alignment: .trailing) {
            if let reason = canvas.layer.reason {
                Text("Layer shown by inference")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.trailing, 24)
                    .help(reason)
                    .accessibilityHidden(true)
            }
        }
    }

    /// One layer chip. Pinning a layer is what a person does when the inference is not the
    /// layer they wanted to look at; tapping the drawn, non-inferred layer returns to the
    /// keymap's own first layer.
    private func layerChip(_ chip: KeyTestObservation.LayerChip) -> some View {
        let isShown = chip.isDrawn
        let fill = theme.color(isShown ? .surfaceRaised : .surface)
        let border = theme.color(isShown ? .accentMuted : .border)
        let width = isShown ? 2.0 : TemperBorder.width
        let shape = RoundedRectangle(cornerRadius: TemperRadius.md, style: .continuous)

        return Button {
            model.pin(layerID: isShown && !chip.isInferred ? nil : chip.layerID)
        } label: {
            HStack(spacing: 4) {
                Text(chip.name)
                    .temperCaption()
                    .foregroundStyle(theme.color(isShown ? .text : .textMuted))

                if chip.isInferred {
                    Text("inferred")
                        .temperMicro()
                        .foregroundStyle(theme.color(.accentMuted))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background { shape.fill(fill) }
            .overlay { shape.strokeBorder(border, lineWidth: width) }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("keytest.layer.\(chip.layerID)")
        .accessibilityLabel(Text(chip.name))
        .accessibilityValue(Text(chipLabelValue(chip)))
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .help("Show the \(chip.name) layer")
    }

    private func chipLabelValue(_ chip: KeyTestObservation.LayerChip) -> String {
        if chip.isInferred { return "inferred, shown" }
        return chip.isDrawn ? "shown" : ""
    }

    // MARK: - The canvas

    private func keymapCanvas(
        document: KeymapDocument,
        layer: KeymapLayer,
        canvas: KeyTestCanvas
    ) -> some View {
        let glowing = Set(canvas.glowingPositions)
        let unobservable = canvas.unobservable

        return GeometryReader { proxy in
            let framing = KeymapCanvasFraming.framing(
                content: document.geometry.contentBounds,
                in: proxy.size,
                padding: 18,
                zoom: KeymapZoom.fit
            )

            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    theme.color(.canvas)

                    ForEach(document.geometry.keycaps) { keycap in
                        let label = document.label(forKey: keycap.position, in: layer)
                        TestKeycapView(
                            position: keycap.position,
                            drawing: framing.viewport.drawing(of: keycap),
                            label: label,
                            isGlowing: glowing.contains(keycap.position),
                            glowCount: canvas.glows.count { glow in
                                glow.hits.contains { $0.layerID == layer.id && $0.position == keycap.position }
                            },
                            isUnobservable: unobservable.positions.contains(keycap.position)
                        )
                    }
                }
                .frame(width: framing.drawSize.width, height: framing.drawSize.height, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keytest.canvas.layer.\(layer.id)")
        .accessibilityLabel(Text("Keyboard Test canvas, \(document.layoutName), \(canvas.layer.label) layer"))
        // What a VoiceOver user hears for the whole canvas: the layer (saying inferred),
        // every glow, and what is unobservable — or that nothing is being watched, so the
        // absence of a glow is never read as a keymap with nothing bound. The keycaps below
        // carry their own binding and whether they are lit, so the two readings agree.
        .accessibilityValue(Text(canvas.accessibilityValue))
    }

    // MARK: - The footer: the limits, stated

    private func footer(canvas: KeyTestCanvas?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let canvas {
                if let ambiguityNote = canvas.ambiguityNote {
                    Text(ambiguityNote)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("keytest.ambiguity")
                }

                ForEach(canvas.ambiguityNotes, id: \.self) { note in
                    Text(note)
                        .temperCaption()
                        .foregroundStyle(theme.color(.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("keytest.shared-binding")
                }
            }

            Text(KeyTestUnobservable.standing)
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("keytest.unobservable.standing")

            if let summary = canvas?.unobservable.summary {
                Text(summary)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.unobservable.keys")
            }

            if let failure = model.keymapFailure {
                Text(failure)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("keytest.keymap.failed")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
    }
}

/// One keycap of the test: the binding it holds, and whether it is lit.
///
/// A keycap here is not a control — the test is a read-out, not an editor — so it is one
/// accessibility element with a label (its position), a value (its binding, and that it is
/// lit) and no actions. The glow is paint *and* the value, because a lit keycap that only
/// changed colour would be invisible to a screen reader.
private struct TestKeycapView: View {
    @Environment(\.temperTheme) private var theme

    let position: Int
    let drawing: KeycapDrawing
    let label: KeycapLabel
    let isGlowing: Bool

    /// How many of the pressed usages this key produces. A key that produces more than one
    /// (a `&mt`'s modifier and its keycode) is still one glow, so this is only used to
    /// keep the accessibility sentence honest.
    let glowCount: Int

    /// Whether pressing this key emits nothing the test can see (`&trans`, `&none`, a layer
    /// key). Marked with a dim dot rather than left looking like a key that failed to light.
    let isUnobservable: Bool

    var body: some View {
        let rect = drawing.rect

        return VStack(spacing: max(1, rect.height * 0.02)) {
            if let micro = label.microCopy {
                Text(micro)
                    .font(theme.font(.technical, size: secondarySize(rect)))
                    .foregroundStyle(theme.color(.textMuted))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }

            Text(label.primary)
                .font(theme.font(.technical, size: primarySize(rect), weight: isGlowing ? .semibold : .medium))
                .foregroundStyle(theme.color(isGlowing ? .onAccent : .text))
                .lineLimit(2)
                .minimumScaleFactor(0.4)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, rect.width * 0.08)
        .frame(width: rect.width, height: rect.height)
        .background {
            RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                .fill(theme.color(isGlowing ? .accent : .surface))
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                .strokeBorder(
                    theme.color(isGlowing ? .accentMuted : .border),
                    lineWidth: isGlowing ? 2 : TemperBorder.width
                )
        }
        // The glow, over the fill: a ring rather than a shadow so it survives a light
        // appearance and any canvas colour, and does not move the key.
        .overlay {
            if isGlowing {
                RoundedRectangle(cornerRadius: cornerRadius(rect), style: .continuous)
                    .strokeBorder(theme.color(.accentMuted).opacity(0.55), lineWidth: 3)
                    .blur(radius: 3)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isUnobservable {
                Circle()
                    .fill(theme.color(.textMuted).opacity(0.45))
                    .frame(width: max(4, min(7, rect.height * 0.09)))
                    .padding(max(2, rect.height * 0.07))
                    .accessibilityHidden(true)
            }
        }
        .rotationEffect(
            .degrees(drawing.rotationDegrees),
            anchor: UnitPoint(x: drawing.rotationAnchor.x, y: drawing.rotationAnchor.y)
        )
        .position(x: rect.midX, y: rect.midY)
        .animation(TemperMotion.curve(), value: isGlowing)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("keytest.key.\(position)")
        .accessibilityLabel(Text("Key \(position)"))
        .accessibilityValue(Text(accessibleValue))
    }

    /// The key's binding, then its state. Written as one sentence because a keycap has one
    /// value slot, and "which key, what it is bound to, is it lit" is one answer.
    private var accessibleValue: String {
        var parts = [label.spokenBinding]
        if isGlowing {
            parts.append("lit up now")
        }
        if isUnobservable {
            parts.append("emits nothing the test can see")
        }
        return parts.joined(separator: ", ")
    }

    private func cornerRadius(_ rect: CGRect) -> Double {
        min(TemperRadius.md + 2, min(rect.width, rect.height) * 0.16)
    }

    private func primarySize(_ rect: CGRect) -> Double {
        min(max(rect.height * 0.3, 7), TemperTypeScale.body)
    }

    private func secondarySize(_ rect: CGRect) -> Double {
        min(max(rect.height * 0.21, 6), TemperTypeScale.micro)
    }
}

#Preview {
    KeyboardTestView(session: EditorSession())
        .temperTheme()
        .frame(width: 900, height: 620)
}
