import SwiftUI

/// The Key Selector's **Keyboard** view: the catalogue drawn where a keymap owner
/// looks for a keycode, its place on a keyboard.
///
/// ## One catalogue, one write path
///
/// The board is a rendering of `KeySelectorModel` and of nothing else. Every key
/// names a catalogue *usage* (`KeySelectorKeyboardLayout`), the model answers what
/// that key is here — `drawnKeyState(for:)` — and a click hands the parameter write
/// the **option's** value, the same number the list's row for that keycode writes.
/// So the search, the device's spelling, the bounds, the current value, the undo and
/// the quick-assign auto-advance are all shared with the list, and the second mode
/// adds a shape rather than a second picker.
///
/// ## Disabled keys are drawn, not omitted
///
/// A keycode this parameter would refuse (a bare-speaking keyboard cannot hold F20 —
/// its `0x6F` is Brightness Up) is drawn **disabled, with the reason**, in its place
/// in the row. Omitting it would leave a hole in the board, and a hole reads as a
/// claim about the keyboard ("it has no F row") that is not the one being made. What
/// the user needs to know is "this keycode is not writable here", and a disabled
/// key that says so is that sentence.
///
/// ## Keyboard and VoiceOver
///
/// Every key is a button, so Tab-reachability, Space, and VoiceOver's "press" all
/// work through the platform's own button action; a disabled key is still announced
/// (with why). The sheet keeps the caret in the search field and the ↑/↓/Return keys,
/// and the cursor they move is drawn here as the accent ring — so "type a name,
/// press Return" finds a key on the board exactly as it does in the list. Nothing on
/// the screen says the geometry came from the keyboard: it is a reference layout, and
/// the note under the board says so (`keyselector.keyboard.note`).
///
/// ## The board fills the sheet it is in
///
/// The board is authored in key units (`KeySelectorKeyboardLayout`) and drawn **at the scale
/// that fills the room the sheet gives it** (`KeySelectorKeyboardMetrics`): the size it was
/// drawn at used to be a constant, so a 648-point board sat in a 900-point sheet with a band of
/// empty panel under it (the owner's note). Now every key, gap and spacing is one scale times
/// its design value, so the board grows as one drawing and no key changes shape relative to
/// another, and the sheet's height is derived from the board rather than a box the board had to
/// live inside (`KeySelectorGridMetrics.sheetSize(for:)`).
struct KeySelectorKeyboardView: View {
    /// The modal's model: the offering, the search, and the mode.
    let model: KeySelectorModel

    /// The parameter or binding a pick writes, as the keyboard names it (`Key Press`): a
    /// drawn key's hint says `Writes A to Key Press`, the same sentence a grid square's does.
    let parameterName: String

    /// The keycode the binding holds, drawn marked.
    let current: UInt32

    /// The key ↓/↑ has landed on, drawn ringed; `nil` before an arrow key.
    let cursor: UInt32?

    /// Where a pick goes: the same closure the list's rows call.
    let onPick: (UInt32) -> Void

    @Environment(\.temperTheme) private var theme

    /// The gap between the board and the note under it. The note is a caption, so it does not
    /// scale with the board — which is what `KeySelectorKeyboardMetrics.noteBand` reserves.
    private static let noteGap: Double = 8

    var body: some View {
        GeometryReader { proxy in
            // The room the board is fitted into is the sheet's less the note's band: the note is
            // one line of micro copy whatever the board's scale is.
            let room = CGSize(
                width: proxy.size.width,
                height: max(0, proxy.size.height - KeySelectorKeyboardMetrics.noteBand)
            )
            let scale = KeySelectorKeyboardMetrics.scale(fitting: room)
            let size = KeySelectorKeyboardMetrics.size(atScale: scale)

            VStack(alignment: .leading, spacing: Self.noteGap) {
                board(atScale: scale)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)

                note
            }
            // The block is exactly as wide as the board, so the note's sentence starts at the
            // board's left edge rather than at the sheet's — and the block is then centred in
            // whatever room is left, which at the sheet's own size is nothing at all.
            .frame(width: size.width, height: proxy.size.height, alignment: .topLeading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keyselector.keyboard")
        .accessibilityLabel(Text("Drawn keyboard"))
    }

    // MARK: - The board

    /// The board at `scale`: every key, gap and spacing is that scale times its design value, so
    /// the whole drawing grows together and no key changes shape relative to another.
    ///
    /// The labels do not scale with it. A keycap's label is type, and the app's type scale is the
    /// one every other surface is set in; the board is a picture of a keyboard, and its labels
    /// are the same size as the keycap's beside them in the grid.
    private func board(atScale scale: Double) -> some View {
        let unit = KeySelectorKeyboardMetrics.designUnit * scale
        let gap = KeySelectorKeyboardMetrics.designGap * scale

        return VStack(alignment: .leading, spacing: KeySelectorKeyboardMetrics.rowGap * scale) {
            row(KeySelectorKeyboardLayout.mediaStrip, unit: unit, gap: gap)

            HStack(alignment: .top, spacing: KeySelectorKeyboardMetrics.blockGap * scale) {
                ForEach(KeySelectorKeyboardLayout.blocks) { block in
                    VStack(alignment: .leading, spacing: gap) {
                        ForEach(block.rows) { row($0, unit: unit, gap: gap) }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(Text("\(block.title) keys"))
                }
            }
        }
    }

    // MARK: - Rows and keys

    private func row(_ row: KeySelectorKeyboardLayout.Row, unit: Double, gap: Double) -> some View {
        HStack(spacing: gap) {
            if row.leadingGap > 0 {
                Color.clear
                    .frame(width: row.leadingGap * unit, height: unit)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            ForEach(row.keys) { key in
                keycap(key, unit: unit, gap: gap)
            }
        }
    }

    /// One key: its catalogue spelling, live or disabled, marked when it is the
    /// binding's current keycode or the arrow cursor's.
    private func keycap(_ key: KeySelectorKeyboardLayout.Key, unit: Double, gap: Double) -> some View {
        let state = model.drawnKeyState(for: key)
        let width = max(key.width * unit + (key.width - 1) * gap, unit)
        let isFictional: Bool = {
            if case .fictional = state { return true }
            return false
        }()
        let isPickable: Bool = {
            if case .pickable = state { return true }
            return false
        }()
        let title: String = {
            switch state {
            case .fictional: ""
            case .pickable(let option): option.short
            case .unavailable(let entry, _): entry.short
            }
        }()
        let isCurrent = isCurrentKey(state)
        let isCursor = isCursorKey(state)

        return Button {
            guard case .pickable(let option) = state else { return }
            onPick(option.value)
        } label: {
            if isFictional {
                // A layout that named a usage the catalogue does not have draws no
                // key at all: a key the app cannot spell is not a key. A test pins
                // that the shipped layout has none of these.
                Color.clear
                    .frame(width: width, height: unit)
            } else {
                Text(title)
                    .temperTechnical(
                        size: TemperTypeScale.micro,
                        weight: isCurrent ? .semibold : .regular
                    )
                    .foregroundStyle(theme.color(isPickable ? .text : .textMuted))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: width, height: unit)
                    .background {
                        RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                            .fill(theme.color(isPickable ? .surfaceRaised : .surface))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                            .strokeBorder(
                                theme.color(
                                    isCursor ? .accent : (isCurrent ? .accentMuted : .border)
                                ),
                                style: StrokeStyle(
                                    lineWidth: isCursor || isCurrent ? 2 : TemperBorder.width,
                                    // A keycode this parameter will not take is drawn
                                    // dashed: "this key exists and is not available here"
                                    // is a different fact from "live key", and it reads
                                    // as one without dimming the label below legibility.
                                    dash: isPickable ? [] : [3, 2]
                                )
                            )
                    }
            }
        }
        .buttonStyle(.plain)
        .disabled(!isPickable)
        .allowsHitTesting(!isFictional)
        .accessibilityHidden(isFictional)
        .accessibilityIdentifier("keyselector.key.\(Self.hex(key.usage))")
        .accessibilityLabel(Text(accessibilityName(state)))
        .accessibilityValue(Text(accessibilityValue(state)))
        .accessibilityHint(Text(accessibilityHint(state)))
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .help(accessibilityHint(state))
    }

    /// What the key is called, in both spellings where they differ.
    private func accessibilityName(_ state: KeySelectorDrawnKeyState) -> String {
        switch state {
        case .fictional:
            ""
        case .pickable(let option):
            option.voiceOverName
        case .unavailable(let entry, _):
            entry.short == entry.plain ? entry.short : "\(entry.short), \(entry.plain)"
        }
    }

    /// Nothing extra for a live key — its name is the answer. A disabled key says so
    /// in one word here and why in the hint.
    private func accessibilityValue(_ state: KeySelectorDrawnKeyState) -> String {
        switch state {
        case .pickable, .fictional: ""
        case .unavailable: "Unavailable"
        }
    }

    /// What activating the key does, or why it will not.
    private func accessibilityHint(_ state: KeySelectorDrawnKeyState) -> String {
        switch state {
        case .fictional:
            ""
        case .pickable(let option):
            option.actionHint(parameter: parameterName)
        case .unavailable(_, .notAdmitted):
            "Unavailable — this parameter would not read this keycode back as itself"
        case .unavailable(_, .filteredOut):
            "Unavailable — the search does not match this key"
        }
    }

    private func isCurrentKey(_ state: KeySelectorDrawnKeyState) -> Bool {
        guard case .pickable(let option) = state else { return false }
        return option.value == current
    }

    private func isCursorKey(_ state: KeySelectorDrawnKeyState) -> Bool {
        guard case .pickable(let option) = state else { return false }
        return option.value == cursor
    }

    // MARK: - The authored-data note

    /// The one sentence that must sit beside the board: this geometry is authored
    /// for the selector, and it is not the keyboard's own. The rest of the app *is*
    /// firmware-authoritative about key positions, so silence here would let two
    /// different geometries be mistaken for one.
    private var note: some View {
        Text("Reference HID layout, authored for the Key Selector — not this keyboard's physical layout.")
            .temperMicro()
            .foregroundStyle(theme.color(.textMuted))
            .accessibilityIdentifier("keyselector.keyboard.note")
    }

    /// A usage's identifier spelling: `0x70004`, matching how the catalogue writes it.
    private static func hex(_ usage: UInt32) -> String {
        String(format: "0x%02X", usage)
    }
}

// MARK: - Previews

#Preview("Keyboard view") {
    KeySelectorKeyboardView(
        model: KeySelectorModel(
            editor: .hidUsage(keyboardMax: 0xE7, consumerMax: 0x29C),
            usageEncoding: .bare,
            mode: .keyboard
        ),
        parameterName: "Key Press",
        current: 0x04,
        cursor: nil,
        onPick: { _ in }
    )
    .padding()
    .temperTheme()
}
