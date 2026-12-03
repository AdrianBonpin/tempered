import SwiftUI

/// The Combos route: the sparse slot pool, and the form that adds or edits one
/// combo — its chord picked on the keyboard's own Physical Layout, its binding
/// picked in the Behaviour Picker's vocabulary, and its three unvalidated settings
/// bounded before anything is written.
///
/// The view is deliberately thin. Every decision it displays — which slots the
/// keyboard holds, what a layer mask of zero means, whether the draft may be
/// written — belongs to `CombosModel`, `ComboDraft` and `ComboValidation`, which are
/// Foundation-only and unit-tested without a window. What is here is layout, and
/// accessibility identifiers on individual elements (a SwiftUI container's
/// identifier is inherited by its children and clobbers theirs).
///
/// ## What it reuses rather than forks
///
/// - `KeymapGeometry`/`KeymapViewport` for the position picker: the same
///   resolution-independent keycap geometry the Keymap canvas draws, so a combo's
///   chord is chosen on the keyboard the device reported, rotations and all.
/// - `BehaviourCatalog`/`BehaviourDraft`/`BehaviourParameterEditor` for the
///   binding: the same grouping, search, defaults and page-aware clamping the
///   Behaviour Picker uses. No behaviour id is named anywhere in this file.
/// - `BindingPhrase` for saying what a combo does, in the device's own words.
struct CombosView: View {
    let session: EditorSession

    @State private var model = CombosModel()
    @Environment(\.temperTheme) private var theme

    /// The modifier convention, injected at the window's root from the Settings
    /// pane: handed to the load and followed for a route that is already open.
    @Environment(\.modifierDisplay) private var modifierDisplay

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                loading
            case .failed(let message):
                failure(message)
            case .ready:
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Keyed on the session's readable generation, like the Keymap canvas and
        // the Behaviours route: `combos.get_combos` is a **secured** handler, so a
        // keyboard that was locked when this route appeared answered
        // `UNLOCK_REQUIRED`, and the unlock is what makes the re-read worth running.
        // SwiftUI re-runs a `.task` when its id changes — no observer, nothing to
        // unsubscribe.
        .task(id: session.documentGeneration) {
            guard let client = session.studioClient else { return }
            await model.load(
                using: client,
                behaviours: session.behaviourCatalog,
                modifierDisplay: modifierDisplay
            )
        }
        // The Settings pane's choice, applied to a route that is already loaded: the
        // document is re-rendered, never re-read.
        .onChange(of: modifierDisplay) { _, display in
            model.applyModifierDisplay(display)
        }
        // The session's behaviour catalogue lands after the handshake goes live, and
        // this route's own load may already have run: the entries the form offers and
        // the names it shows are what changes, not the pool.
        .task(id: session.behaviourGeneration) {
            guard let catalog = session.behaviourCatalog else { return }
            model.applyBehaviours(catalog)
        }
    }

    // MARK: - States

    private var loading: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Reading the combos and the Physical Layout…")
                .temperCaption()
                .accessibilityIdentifier("combos.loading")
        }
        .padding(24)
    }

    private func failure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The combos could not be read.")
                .temperBody()
            Text(message)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("combos.failed")
        }
        .padding(18)
        .frame(maxWidth: 520, alignment: .leading)
        .temperPanel()
        .padding(24)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let notice = model.notice {
                noticeCard(notice)
            }

            if model.draft != nil {
                ComboDraftPanel(model: model, client: session.studioClient)
                    // One identity per open form, so the text controls' local state
                    // is seeded afresh rather than carried between slots.
                    .id(model.editingIndex.map { "slot-\($0)" } ?? "new")
            }

            poolPanel
        }
    }

    private func noticeCard(_ notice: Notice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: notice.severity == .refusal ? "exclamationmark.triangle" : "checkmark.circle")
                .font(.system(size: TemperTypeScale.caption))
                .foregroundStyle(theme.color(notice.severity == .refusal ? .accentMuted : .textMuted))
                .accessibilityHidden(true)

            Text(notice.message)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("combos.notice")

            if let code = notice.code {
                Text(code)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("combos.notice.code")
            }

            Spacer(minLength: 8)

            Button("Dismiss") {
                model.dismissNotice()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .controlSize(.small)
            .accessibilityIdentifier("combos.notice.dismiss")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel(.input, fill: .surfaceRaised)
    }

    // MARK: - The pool

    /// The slots the keyboard holds, and the ones it does not.
    ///
    /// Occupancy and the occupied indices are both shown because they answer two
    /// different questions: how full the pool is, and *which* slots are taken. The
    /// list below is the occupied slots and nothing else — an absent index is an
    /// empty slot, and drawing a row for it would invent content the keyboard never
    /// sent.
    private var poolPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("SLOTS")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)

                Spacer(minLength: 8)

                Text(model.poolSummary)
                    .temperMicro()
                    .accessibilityIdentifier("combos.pool.occupancy")

                if model.write.isInFlight {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(model.write.label ?? "")
                            .temperMicro()
                            .foregroundStyle(theme.color(.textMuted))
                    }
                    .accessibilityIdentifier("combos.write.inflight")
                } else if !model.pool.isFull, model.draft == nil {
                    Button("New combo") {
                        model.beginAdd()
                    }
                    .buttonStyle(TemperSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(!model.canAdd)
                    .accessibilityIdentifier("combos.add")
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("indices")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))

                Text(model.poolIndices)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .accessibilityIdentifier("combos.pool.indices")

                Spacer(minLength: 8)

                Text("\(model.pool.maxKeysPerCombo) keys per combo")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("combos.pool.max-keys")
            }

            Text(
                "A slot's index is its identity: a combo is created in the lowest free slot, and every edit "
                    + "names the slot it lands in. Absent indices are empty slots, so they are not listed."
            )
            .temperCaption()
            .foregroundStyle(theme.color(.textMuted))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("combos.pool.note")

            if model.isEmpty {
                emptyCard
            } else if model.hasLoaded {
                ForEach(model.rows) { row in
                    rowView(row)
                }
            }

            if let refusal = model.addRefusal {
                Text(refusal)
                    .temperCaption()
                    .accessibilityIdentifier("combos.add.closed")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    /// The empty state: the keyboard has no combos, and here is the way to make one.
    ///
    /// It says the keyboard has none rather than showing a blank pane, and it offers
    /// the first combo — which is the whole of the criterion: emptiness explains
    /// itself.
    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This keyboard has no combos.")
                .temperBody()
                .accessibilityIdentifier("combos.empty")

            Text(
                "A combo fires one binding when a chord of keys is held together. "
                    + "This keyboard has \(model.pool.capacity) combo slots, and none of them holds one yet."
            )
            .temperCaption()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("combos.empty.note")

            Button("Add the first combo") {
                model.beginAdd()
            }
            .buttonStyle(TemperPrimaryButtonStyle())
            .disabled(!model.canAdd)
            .accessibilityIdentifier("combos.empty.add")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel(.input, fill: .surfaceRaised)
    }

    private func rowView(_ row: CombosModel.Row) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("slot \(row.index)")
                    .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                    .accessibilityIdentifier("combos.row.\(row.index).slot")

                Text(row.chord)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("combos.row.\(row.index).positions")

                Text(row.binding)
                    .temperBody()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("combos.row.\(row.index).binding")
                    // A row is one line tall beside its two buttons; the whole
                    // binding is the tooltip, and the element's value.
                    .help(row.binding)

                Spacer(minLength: 8)

                Button("Edit") {
                    model.beginEdit(row.index)
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(model.write.isInFlight || model.draft != nil)
                .accessibilityIdentifier("combos.row.\(row.index).edit")

                Button("Remove") {
                    guard let client = session.studioClient else { return }
                    Task { await model.remove(row.index, using: client) }
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .controlSize(.small)
                .disabled(model.write.isInFlight || model.draft != nil)
                .accessibilityIdentifier("combos.row.\(row.index).remove")
            }

            Text(row.settings)
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("combos.row.\(row.index).settings")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel(.input, fill: .surfaceRaised)
    }
}

// MARK: - The form

/// The add/edit form: the chord, the binding, the three settings, and the refusals
/// standing between them and a write.
///
/// Its actions live in its header rather than below the controls, so Save and Cancel
/// stay reachable whatever the window's height: this pane is long by nature — a
/// keyboard canvas, a searchable behaviour list, three settings — and a primary
/// action that needs scrolling to find is one the user has to hunt for.
private struct ComboDraftPanel: View {
    let model: CombosModel

    /// The session's client, or `nil` when there is no live session — a route cannot
    /// be open without one, so in practice it is there; it is carried as an optional
    /// so this panel owns no assumption about the session. Writes are `await`ed on
    /// the client's own executor, so no view body performs protocol work.
    let client: StudioClient?

    @Environment(\.temperTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            TemperRule()

            positionsSection

            TemperRule()

            bindingSection

            TemperRule()

            settingsSection
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(model.draftTitle)
                .temperTitle()
                .accessibilityIdentifier("combos.draft.title")

            Spacer(minLength: 8)

            if !model.issues.isEmpty {
                Text(
                    model.issues.count == 1
                        ? "1 field needs attention"
                        : "\(model.issues.count) fields need attention"
                )
                .temperCaption()
                .accessibilityIdentifier("combos.editor.refusal")
            }

            Button("Save") {
                guard let client else { return }
                // The write starts from the view and is awaited by the model, which
                // validates first: nothing invalid ever reaches the client.
                Task { await model.save(using: client) }
            }
            .buttonStyle(TemperPrimaryButtonStyle())
            .disabled(!model.canSave)
            .accessibilityIdentifier("combos.editor.save")

            Button("Cancel") {
                model.cancelDraft()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .disabled(model.write.isInFlight)
            .accessibilityIdentifier("combos.editor.cancel")
        }
    }

    // MARK: Positions

    private var positionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("KEY POSITIONS")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)

                Text(model.draftPositions)
                    .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                    .accessibilityIdentifier("combos.draft.positions")

                Spacer(minLength: 8)

                if let bounds = model.bounds {
                    Text("up to \(bounds.maximumKeyCount) keys")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                        .accessibilityIdentifier("combos.draft.positions.limit")
                }
            }

            Text("Choose the keys the chord holds. The keyboard's own Physical Layout is drawn here, at the key positions the combo stores.")
                .temperCaption()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)

            if let geometry = model.document?.geometry {
                ComboPositionPicker(
                    geometry: geometry,
                    layoutName: model.document?.layoutName ?? "",
                    selected: Set(model.draft?.keyPositions ?? []),
                    onToggle: { model.togglePosition($0) }
                )
            }

            if let note = model.positionNote {
                Text(note)
                    .temperCaption()
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityIdentifier("combos.draft.positions.note")
            }

            if let issue = model.issues.first(where: { $0.field == .keyPositions }) {
                Text(issue.message)
                    .temperCaption()
                    .foregroundStyle(theme.color(.accentMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("combos.field.keyPositions.issue")
            }
        }
    }

    // MARK: Binding

    private var bindingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("BINDING")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)

                Text(model.draftBinding)
                    .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                    .accessibilityIdentifier("combos.draft.binding")

                Spacer(minLength: 8)
            }

            if let issue = model.issues.first(where: { $0.field == .binding }) {
                Text(issue.message)
                    .temperCaption()
                    .foregroundStyle(theme.color(.accentMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("combos.field.binding.issue")
            }

            ComboBindingPicker(model: model)
        }
    }

    // MARK: Settings

    /// The three fields the firmware stores without checking, each with its own
    /// explanation of what the keyboard would have done with a nonsense value.
    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SETTINGS")
                .temperMicro()
                .foregroundStyle(theme.color(.accentMuted))
                .tracking(0.8)

            settingRow(
                label: "Chord window (ms)",
                field: .timeoutMs,
                hint: "\(ComboBounds.describe(ComboBounds.timeoutMsRange)), unchecked by the firmware"
            ) {
                ComboIntegerField(
                    identifier: "combos.field.timeoutMs",
                    value: model.draft?.timeoutMs ?? ComboValue.standard.timeoutMs
                ) { model.setTimeoutMs($0) }
            }

            settingRow(
                label: "Require prior idle (ms)",
                field: .requirePriorIdleMs,
                hint: "−1 disables it · \(ComboBounds.describe(ComboBounds.requirePriorIdleMsRange))"
            ) {
                ComboIntegerField(
                    identifier: "combos.field.requirePriorIdleMs",
                    value: model.draft?.requirePriorIdleMs ?? ComboValue.standard.requirePriorIdleMs
                ) { model.setRequirePriorIdleMs($0) }
            }

            layersRow

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Slow release")
                    .temperBody()
                    .frame(width: 170, alignment: .leading)

                Toggle("", isOn: slowReleaseBinding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityIdentifier("combos.field.slowRelease")

                Text("release the keys in reverse order instead of together")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }
        }
    }

    private func settingRow<Control: View>(
        label: String,
        field: ComboIssue.Field,
        hint: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label)
                    .temperBody()
                    .frame(width: 170, alignment: .leading)

                control()

                Text(hint)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }

            if let issue = model.issues.first(where: { $0.field == field }) {
                Text(issue.message)
                    .temperCaption()
                    .foregroundStyle(theme.color(.accentMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 180)
                    .accessibilityIdentifier("combos.field.\(field.rawValue).issue")
            }
        }
    }

    /// The layer mask: one switch for the wire's "every layer", and one chip per
    /// layer for the restricted case.
    ///
    /// Both halves matter. Zero is **all layers** and not "none", so it gets a
    /// switch of its own rather than being represented by no chip being lit; and a
    /// chip turns the mask into a restriction, with the last chip clearing back to
    /// zero because the protocol has no empty mask (`ComboDraft.toggleLayer`).
    private var layersRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Layers")
                    .temperBody()
                    .frame(width: 170, alignment: .leading)

                Toggle("Every layer", isOn: allLayersBinding)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("combos.field.allLayers")

                Text(model.draftLayers)
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("combos.field.layers")
            }

            HStack(spacing: 6) {
                ForEach(model.layerChoices) { choice in
                    Button(choice.name) {
                        model.toggleLayer(choice.id)
                    }
                    .buttonStyle(.plain)
                    .font(theme.font(
                        .technical,
                        size: TemperTypeScale.micro,
                        weight: choice.isIncluded ? .semibold : .regular
                    ))
                    .foregroundStyle(theme.color(choice.isIncluded ? .text : .textMuted))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background {
                        Capsule().fill(theme.color(choice.isIncluded ? .surfaceRaised : .surface))
                    }
                    .overlay {
                        Capsule().strokeBorder(
                            theme.color(choice.isIncluded ? .accent : .border),
                            lineWidth: TemperBorder.width
                        )
                    }
                    .accessibilityIdentifier("combos.field.layer.\(choice.id)")
                    .help("Restrict this combo to the \(choice.name) layer")
                }
            }
            .padding(.leading, 180)

            if let issue = model.issues.first(where: { $0.field == .layers }) {
                Text(issue.message)
                    .temperCaption()
                    .foregroundStyle(theme.color(.accentMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 180)
                    .accessibilityIdentifier("combos.field.layers.issue")
            }
        }
    }

    // MARK: Bindings

    private var allLayersBinding: Binding<Bool> {
        Binding(
            get: { model.draft?.usesAllLayers ?? true },
            set: { everyLayer in
                if everyLayer {
                    model.useAllLayers()
                } else if let first = model.layerChoices.first {
                    // Leaving "every layer" has to land somewhere: the keyboard's own
                    // first layer is the restriction a person means by turning the
                    // switch off with nothing else chosen.
                    model.toggleLayer(first.id)
                }
            }
        )
    }

    private var slowReleaseBinding: Binding<Bool> {
        Binding(
            get: { model.draft?.slowRelease ?? false },
            set: { model.setSlowRelease($0) }
        )
    }
}

// MARK: - Position picker

/// The chord's key positions, picked on the keyboard's own Physical Layout.
///
/// Not a text field of numbers: a combo's chord is a shape on a keyboard, and the
/// geometry is already here — the same `KeymapGeometry`/`KeymapViewport` the Keymap
/// canvas draws, so every keycap sits where the firmware declared it, rotations
/// included, and the position a click toggles is the index the combo stores.
///
/// No zoom and no layers: this is a picker, not the canvas. It fits the layout into
/// its own height, and every keycap is a toggle.
private struct ComboPositionPicker: View {
    let geometry: KeymapGeometry
    let layoutName: String
    let selected: Set<Int>
    let onToggle: (Int) -> Void

    @Environment(\.temperTheme) private var theme

    /// Points between the layout's edge and the picker's, so the outline of the
    /// keyboard is not flush against the panel.
    private static let margin: Double = 10

    /// The picker's height. Fixed, because the form below it is longer than the
    /// window and a canvas that grew with the window would push the settings out of
    /// reach.
    private static let height: Double = 168

    var body: some View {
        GeometryReader { proxy in
            let viewport = KeymapViewport.fit(
                content: geometry.contentBounds,
                in: proxy.size,
                padding: Self.margin,
                zoom: KeymapZoom.fit
            )

            ZStack(alignment: .topLeading) {
                ForEach(geometry.keycaps) { keycap in
                    keycapButton(keycap, viewport: viewport)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .frame(height: Self.height)
        .background {
            RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                .fill(theme.color(.canvas))
        }
        .overlay {
            RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                .strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("combos.positions.canvas")
        .accessibilityLabel(Text("Key positions, \(layoutName)"))
    }

    private func keycapButton(_ keycap: KeycapGeometry, viewport: KeymapViewport) -> some View {
        let rect = viewport.rect(keycap.rect)
        let isSelected = selected.contains(keycap.position)

        return Button {
            onToggle(keycap.position)
        } label: {
            Text("\(keycap.position)")
                .font(theme.font(
                    .technical,
                    size: min(max(rect.height * 0.32, 7), TemperTypeScale.caption),
                    weight: isSelected ? .semibold : .regular
                ))
                .foregroundStyle(theme.color(isSelected ? .text : .textMuted))
                .frame(width: rect.width, height: rect.height)
                .background {
                    RoundedRectangle(cornerRadius: min(TemperRadius.md + 2, rect.height * 0.2), style: .continuous)
                        .fill(theme.color(isSelected ? .surfaceRaised : .surface))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: min(TemperRadius.md + 2, rect.height * 0.2), style: .continuous)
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
        .accessibilityIdentifier("combos.position.\(keycap.position)")
        .accessibilityLabel(Text("Key \(keycap.position)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .help(isSelected ? "Remove key \(keycap.position) from the chord" : "Add key \(keycap.position) to the chord")
    }
}

// MARK: - Binding picker

/// The binding: the Behaviour Picker's list, grouped and searchable exactly as the
/// keymap's picker is, plus the parameter controls generated from whichever
/// behaviour is chosen.
///
/// The list and the grouping are `BehaviourCatalog`'s — the device's own names,
/// grouped by the device's own name for a behaviour's first parameter, with no
/// behaviour id named here. The parameters are `BehaviourDraft`'s, clamped by
/// `BehaviourParameterEditor`, so a combo cannot carry a binding cell the keyboard
/// would refuse.
private struct ComboBindingPicker: View {
    let model: CombosModel

    @State private var query = ""
    @Environment(\.temperTheme) private var theme

    /// The window's modifier convention, for the option list below.
    @Environment(\.modifierDisplay) private var modifierDisplay

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                list
                    .frame(width: 260)

                TemperRule(axis: .vertical)

                parameters
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField("Search behaviours", text: $query)
                .comboInputStyle()
                .controlSize(.small)
                .accessibilityIdentifier("combos.draft.search")
                .accessibilityLabel(Text("Search behaviours by name"))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if groups.isEmpty {
                        Text(emptyMessage)
                            .temperMicro()
                            .foregroundStyle(theme.color(.textMuted))
                            .padding(.vertical, 5)
                            .accessibilityIdentifier("combos.draft.no-match")
                    }

                    ForEach(groups) { group in
                        Text(group.title)
                            .temperMicro()
                            .tracking(0.6)
                            .foregroundStyle(theme.color(.textMuted))
                            .padding(.top, 5)

                        ForEach(group.entries) { entry in
                            Button {
                                model.choose(behaviourID: entry.id)
                            } label: {
                                HStack(spacing: 6) {
                                    Text(entry.displayName)
                                        .temperCaption()
                                        .foregroundStyle(theme.color(.text))
                                        .lineLimit(1)

                                    Spacer(minLength: 4)

                                    if isChosen(entry) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: TemperTypeScale.micro, weight: .semibold))
                                            .foregroundStyle(theme.color(.accent))
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                                .background {
                                    RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                                        .fill(theme.color(.surfaceRaised))
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
                                        .strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("combos.draft.behaviour.\(entry.id)")
                            .accessibilityLabel(Text(entry.displayName))
                            .help("Make the combo fire \(entry.displayName)")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 132)
        }
    }

    private func isChosen(_ entry: BehaviourCatalog.Entry) -> Bool {
        model.draft?.binding?.metadata.id == entry.id
    }

    private var groups: [BehaviourCatalog.Group] {
        model.catalog?.groups(matching: query) ?? []
    }

    private var emptyMessage: String {
        model.catalog == nil
            ? "The keyboard has not described its behaviours yet."
            : "No behaviour matches “\(query)”."
    }

    /// The chosen behaviour's parameters, from the metadata the keyboard reported.
    @ViewBuilder
    private var parameters: some View {
        if let draft = model.draft?.binding, !draft.visibleParameters.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(draft.visibleParameters) { parameter in
                    parameterControl(
                        name: parameterName(draft, index: parameter.index),
                        behaviourName: draft.metadata.displayName,
                        parameter: parameter,
                        usageEncoding: draft.usageEncoding
                    )
                }
            }
        } else if model.draft?.binding != nil {
            Text("This behaviour takes no parameters.")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("combos.draft.parameters.none")
        } else {
            Text("Choose a behaviour and its parameters appear here, generated from the keyboard's own metadata.")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("combos.draft.parameters.none")
        }
    }

    private func parameterName(_ draft: BehaviourDraft, index: Int) -> String {
        let name = draft.metadata.parameters.indices.contains(index)
            ? draft.metadata.parameters[index].name
            : ""
        return name.isEmpty ? "Value \(index + 1)" : name
    }

    @ViewBuilder
    private func parameterControl(
        name: String,
        behaviourName: String,
        parameter: VisibleParameter,
        usageEncoding: HIDUsageEncoding
    ) -> some View {
        switch parameter.editor {
        case .hidden:
            EmptyView()

        case let .range(minimum, maximum):
            let lower = Int(minimum)
            let upper = Int(max(minimum, maximum))
            HStack(spacing: 8) {
                Text(name)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 80, alignment: .leading)

                Stepper(
                    value: rangeBinding(index: parameter.index, value: parameter.value),
                    in: lower...max(lower, upper)
                ) {
                    Text("\(parameter.value)")
                        .temperTechnical(size: TemperTypeScale.caption, weight: .medium)
                        .foregroundStyle(theme.color(.text))
                }
                .accessibilityIdentifier("combos.draft.parameter.\(parameter.index)")
                .accessibilityLabel(Text(name))

                Text("\(lower)…\(upper)")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }

        case .layer:
            // A layer keeps its menu: it is a list of the names the keymap reported, not a
            // closed set of commands, and a square reading `NAV` explains nothing a menu row
            // does not (`BehaviourChoiceLayout`).
            let options = parameter.editor.options(
                layerIDs: model.document?.layers.map(\.id) ?? [],
                layerNames: model.document?.layerNames ?? [:],
                usageEncoding: usageEncoding,
                modifierDisplay: model.document?.modifierDisplay ?? modifierDisplay
            )
            HStack(spacing: 8) {
                Text(name)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 80, alignment: .leading)

                Picker(name, selection: optionBinding(index: parameter.index, value: parameter.value)) {
                    ForEach(options) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 220)
                .accessibilityIdentifier("combos.draft.parameter.\(parameter.index)")
                .accessibilityLabel(Text(name))

                Spacer(minLength: 0)
            }

        case .enumeration:
            // A closed set of fixed values: a menu for a short one, the Key Selector's
            // squares for a long one — the same control the Behaviour Picker uses, writing
            // through this route's `setParameter` so the pick joins the form's Save.
            if let choice = parameter.editor.choice(behaviourName: behaviourName, parameterName: name) {
                BehaviourChoiceControl(
                    name: name,
                    identifier: "combos.draft.parameter.\(parameter.index)",
                    choice: choice,
                    value: parameter.value,
                    labelWidth: 80
                ) { picked in
                    model.setParameter(at: parameter.index, to: picked)
                }
            }

        case .hidUsage:
            // The combo's keycode is chosen in the same Key Selector the editor's is:
            // one catalogue, one modal, one write path — here the draft's
            // `setParameter`, so the pick joins the form's Save rather than
            // bypassing it.
            KeycodeParameterControl(
                name: name,
                identifier: "combos.draft.parameter.\(parameter.index)",
                value: parameter.value,
                editor: parameter.editor,
                usageEncoding: usageEncoding,
                modifierDisplay: model.document?.modifierDisplay ?? modifierDisplay,
                labelWidth: 80
            ) { picked in
                model.setParameter(at: parameter.index, to: picked)
            }
        }
    }

    private func rangeBinding(index: Int, value: UInt32) -> Binding<Int> {
        Binding(
            get: { Int(value) },
            set: { model.setParameter(at: index, to: UInt32(clamping: $0)) }
        )
    }

    private func optionBinding(index: Int, value: UInt32) -> Binding<UInt32> {
        Binding(
            get: { value },
            set: { model.setParameter(at: index, to: $0) }
        )
    }
}

// MARK: - Numeric field

/// A whole-number field, seeded from the draft and reporting every parseable value
/// it is given — **including** one outside the field's rails.
///
/// That is the point: the refusal has to be able to name the number that was typed,
/// so the field does not clamp and does not police. `ComboValidation` decides, and
/// the form shows its sentence under the control.
private struct ComboIntegerField: View {
    let identifier: String
    let value: Int32
    let onChange: (Int32) -> Void

    @State private var text: String

    init(identifier: String, value: Int32, onChange: @escaping (Int32) -> Void) {
        self.identifier = identifier
        self.value = value
        self.onChange = onChange
        _text = State(initialValue: "\(value)")
    }

    var body: some View {
        TextField("", text: $text)
            .comboInputStyle()
            .frame(width: 90)
            .accessibilityIdentifier(identifier)
            .onChange(of: text) { _, newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespaces)
                guard let number = Int32(trimmed) else { return }
                onChange(number)
            }
    }
}

// MARK: - Input styling

/// The input shape the Behaviours route uses — `surfaceRaised`, the input radius, the
/// one 1px border — repeated here because that modifier is file-private to its own
/// view. Same tokens, same picture.
private struct ComboInputModifier: ViewModifier {
    @Environment(\.temperTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: theme.radius(.input), style: .continuous)
        content
            .textFieldStyle(.plain)
            .font(theme.font(.interface, size: TemperTypeScale.body))
            .foregroundStyle(theme.color(.text))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background { shape.fill(theme.color(.surfaceRaised)) }
            .overlay { shape.strokeBorder(theme.color(.border), lineWidth: TemperBorder.width) }
    }
}

private extension View {
    func comboInputStyle() -> some View {
        modifier(ComboInputModifier())
    }
}

#Preview {
    CombosView(session: EditorSession())
        .temperTheme()
        .frame(width: 760, height: 720)
}
