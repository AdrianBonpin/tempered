import SwiftUI

/// The Behaviour Picker: the bottom panel where a key's behaviour and its
/// parameters are chosen.
///
/// It is deliberately not a flat keycode palette (glossary: *Behaviour Picker*,
/// _Avoid_: "keycode palette"). It lists the behaviours the **keyboard itself
/// described**, grouped by the thing each one asks for first, filtered by a
/// search, and its parameter controls are generated from the same metadata — int
/// ranges, closed sets of values, layer ids by display name, HID usages by name.
/// There is no per-behaviour code anywhere in this view: it renders
/// `BehaviourCatalog` and `BehaviourDraft`, both Foundation-only types that
/// `BehaviourParameterEditorTests` and `BehaviourCatalogTests` pin.
///
/// ## The flow this view implements
///
/// - **Click a behaviour → it is written immediately and the selection advances**
///   (`KeymapModel.assign`). That is Quick-assign: one click per key, with the
///   parameters pre-filled from the metadata so the binding the keyboard receives
///   is already valid.
/// - **Change a parameter → it is written immediately, without advancing.** The
///   panel's parameter area is the selected key's *current* binding, so after an
///   assign the key it wrote can be re-selected and tuned, and every change is its
///   own undo step.
/// - **⌘Z / ⇧⌘Z** live in the canvas footer, where they are always reachable —
///   undo is a write of the prior binding, not a local revert.
///
/// Nothing here performs RPC work in a view body: each control starts a `Task`
/// that `await`s the actor, and `isWriting` is what the header shows while it is
/// on the wire. The panel is a pure function of the model's published state.
struct BehaviourPickerPanel: View {
    let session: EditorSession
    let model: KeymapModel
    let document: KeymapDocument
    let layer: KeymapLayer
    let position: Int

    @State private var query = ""
    @Environment(\.temperTheme) private var theme

    /// VoiceOver's cursor on the search field.
    ///
    /// Set when the canvas's **"Assign a behaviour"** action asked for it
    /// (`KeymapModel.pickerFocusRequest`): the gesture that starts an assign has to
    /// land the user where the choices are, or it is a gesture that opens a panel
    /// somewhere else. A plain selection never sets it.
    @AccessibilityFocusState private var isSearchFocused: Bool

    /// The focus request this panel has already honoured, so a request made while the
    /// panel was off screen is honoured on the appearance that follows it, and one
    /// made twice is honoured twice rather than absorbed by a stale `true`.
    @State private var honouredFocusRequest = 0

    /// The panel's height, fixed: an editor whose picker grew with its list would
    /// squeeze the canvas out of the window's minimum height. The list scrolls
    /// inside this, so every behaviour stays reachable.
    private static let panelHeight: Double = 196

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            HStack(alignment: .top, spacing: 14) {
                behaviourList
                    .frame(width: 300)

                TemperRule(axis: .vertical)

                parameterArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .frame(height: Self.panelHeight)
        .background(theme.color(.surface))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("picker")
        .accessibilityLabel(Text("Behaviour Picker"))
        .onAppear { honourFocusRequest() }
        .onChange(of: model.pickerFocusRequest) { _, _ in honourFocusRequest() }
    }

    /// Takes VoiceOver's focus to the search field if, and only if, a request is
    /// outstanding.
    private func honourFocusRequest() {
        guard model.pickerFocusRequest != honouredFocusRequest else { return }
        honouredFocusRequest = model.pickerFocusRequest
        isSearchFocused = true
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("BEHAVIOUR PICKER")
                .temperMicro()
                .tracking(0.8)
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityIdentifier("picker.title")

            Text(keySummary)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .foregroundStyle(theme.color(.text))
                .accessibilityIdentifier("picker.key")

            Text("currently")
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))

            Text(currentLabel)
                .temperTechnical(size: TemperTypeScale.micro, weight: .medium)
                .foregroundStyle(theme.color(.textMuted))
                .accessibilityIdentifier("picker.current")

            // What that binding means in plain English — the sentence
            // `BindingPhrase` derives from this behaviour's own metadata, so the
            // panel that edits a binding also reads it back. Here rather than
            // beside the parameter name below, which already says the
            // behaviour's display name.
            if let phrase = model.selectedPhrase {
                Text("·")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))

                Text(phrase)
                    .temperMicro()
                    .foregroundStyle(theme.color(.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("picker.phrase")
                    .help(phrase)
            }

            Spacer(minLength: 8)

            if model.isWriting {
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Writing…")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }
                .accessibilityIdentifier("picker.write.inflight")
            } else if let failure = model.writeFailure {
                // A refusal is the one sentence in this header a user must not lose,
                // so it wraps to two lines before it truncates, and the tooltip carries
                // the whole of it.
                Text(failure)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("picker.write.failure")
                    .help(failure)
            }

            Button("Done") {
                model.select(key: nil)
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .controlSize(.small)
            .disabled(model.isWriting)
            .accessibilityIdentifier("picker.close")
            .accessibilityLabel(Text("Close the Behaviour Picker"))
            .help("Close the picker (the keyboard keeps everything already written)")
        }
    }

    /// The selected key, named the way the canvas names it.
    private var keySummary: String {
        switch model.rowOrder.row(containing: position) {
        case let row?: "Key \(position) · row \(row + 1) of \(model.rowOrder.rows.count)"
        case nil: "Key \(position)"
        }
    }

    private var currentLabel: String {
        document.label(forKey: position, in: layer).primary
    }

    // MARK: - The list

    @ViewBuilder
    private var behaviourList: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Search behaviours", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .tint(theme.color(.accent))
                .accessibilityIdentifier("picker.search")
                .accessibilityLabel(Text("Search behaviours by name"))
                .accessibilityFocused($isSearchFocused)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if groups.isEmpty {
                        Text(noMatchMessage)
                            .temperMicro()
                            .foregroundStyle(theme.color(.textMuted))
                            .padding(.vertical, 6)
                            .accessibilityIdentifier("picker.no-match")
                    }

                    ForEach(groups) { group in
                        Text(group.title)
                            .temperMicro()
                            .tracking(0.6)
                            .foregroundStyle(theme.color(.textMuted))
                            .padding(.top, 6)
                            .padding(.bottom, 1)
                            .accessibilityIdentifier("picker.group.\(group.title)")

                        ForEach(group.entries) { entry in
                            behaviourRow(entry)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var groups: [BehaviourCatalog.Group] {
        model.catalog?.groups(matching: query) ?? []
    }

    private var noMatchMessage: String {
        if model.catalog == nil {
            return "The keyboard has not described its behaviours yet."
        }
        return "No behaviour matches “\(query)”."
    }

    private func behaviourRow(_ entry: BehaviourCatalog.Entry) -> some View {
        Button {
            assign(entry)
        } label: {
            HStack(spacing: 6) {
                Text(entry.displayName)
                    .temperCaption()
                    .foregroundStyle(theme.color(.text))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !parameterSummary(entry).isEmpty {
                    Text(parameterSummary(entry))
                        .temperTechnical(size: TemperTypeScale.micro)
                        .foregroundStyle(theme.color(.textMuted))
                        .lineLimit(1)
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
        .accessibilityIdentifier("picker.behaviour.\(entry.id)")
        .accessibilityLabel(Text(entry.displayName))
        // What the row needs beyond its name — the parameter cells it will ask for —
        // rides in the tooltip and the hint: the row is one line tall, and the list
        // must stay scannable.
        .accessibilityHint(Text("Binds \(entry.displayName) to the selected key, then moves to the next key."))
        .help(behaviourTip(entry))
    }

    /// How many cells the behaviour takes, in the keyboard's own names, so a row
    /// says why it needs a parameter rather than just its name.
    private func parameterSummary(_ entry: BehaviourCatalog.Entry) -> String {
        entry.metadata.parameters
            .map { $0.name }
            .filter { !$0.isEmpty }
            .joined(separator: " + ")
    }

    /// The row's tooltip: the whole assignment, including the parameter summary the
    /// row can only truncate.
    private func behaviourTip(_ entry: BehaviourCatalog.Entry) -> String {
        let summary = parameterSummary(entry)
        guard !summary.isEmpty else { return "Bind \(entry.displayName) to this key" }
        return "Bind \(entry.displayName) to this key (parameters: \(summary))"
    }

    // MARK: - Parameters

    @ViewBuilder
    private var parameterArea: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("PARAMETERS")
                    .temperMicro()
                    .tracking(0.8)
                    .foregroundStyle(theme.color(.textMuted))

                if let behaviour = model.selectedBehaviour {
                    Text(behaviour.displayName)
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                        .accessibilityIdentifier("picker.parameters.behaviour")
                }
            }

            if let draft = model.selectedDraft, !draft.visibleParameters.isEmpty {
                ForEach(draft.visibleParameters) { parameter in
                    parameterControl(
                        name: parameterName(draft, index: parameter.index),
                        behaviourName: draft.metadata.displayName,
                        index: parameter.index,
                        editor: parameter.editor,
                        value: parameter.value,
                        usageEncoding: draft.usageEncoding
                    )
                }
            } else if model.selectedBehaviour != nil {
                Text("\(currentLabel) takes no parameters.")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("picker.parameters.none")
            } else {
                Text(
                    """
                    This key's behaviour is not one the keyboard described, so there is \
                    nothing to generate a control from. Choosing a behaviour below \
                    replaces it.
                    """
                )
                .temperMicro()
                .foregroundStyle(theme.color(.textMuted))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("picker.parameters.unknown")
            }

            Spacer(minLength: 0)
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
        index: Int,
        editor: BehaviourParameterEditor,
        value: UInt32,
        usageEncoding: HIDUsageEncoding
    ) -> some View {
        switch editor {
        case .hidden:
            EmptyView()

        case let .range(minimum, maximum):
            let lower = Int(minimum)
            let upper = Int(max(minimum, maximum))
            HStack(spacing: 8) {
                Text(name)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 88, alignment: .leading)

                Stepper(
                    value: intBinding(index: index, value: value),
                    in: lower...max(lower, upper)
                ) {
                    Text("\(value)")
                        .temperTechnical(size: TemperTypeScale.caption, weight: .medium)
                        .foregroundStyle(theme.color(.text))
                }
                .accessibilityIdentifier("picker.parameter.\(index)")
                .accessibilityLabel(Text(name))

                Text("\(lower)…\(upper)")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
            }

        case .layer:
            // A layer is a list of the names the keymap reported, not a closed set of
            // commands: it keeps its menu whatever its length, because a square that says
            // `NAV` explains nothing a menu row does not (`BehaviourChoiceLayout`).
            let options = editor.options(
                layerIDs: document.layers.map(\.id),
                layerNames: document.layerNames,
                usageEncoding: usageEncoding,
                modifierDisplay: document.modifierDisplay
            )
            HStack(spacing: 8) {
                Text(name)
                    .temperCaption()
                    .foregroundStyle(theme.color(.textMuted))
                    .frame(width: 88, alignment: .leading)

                Picker(name, selection: uintBinding(index: index, value: value)) {
                    ForEach(options) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .tint(theme.color(.accent))
                .frame(maxWidth: 220)
                .accessibilityIdentifier("picker.parameter.\(index)")
                .accessibilityLabel(Text(name))

                Spacer(minLength: 0)
            }

        case .enumeration:
            // A closed set of fixed values: a menu for a short one, and the Key Selector's
            // squares for a long one (`BehaviourChoiceLayout`). The pick comes back through
            // `writeParameter`, so it is the same immediate, undoable write, with no
            // auto-advance, that the flat menu made.
            if let choice = editor.choice(behaviourName: behaviourName, parameterName: name) {
                BehaviourChoiceControl(
                    name: name,
                    identifier: "picker.parameter.\(index)",
                    choice: choice,
                    value: value,
                    onPick: { writeParameter(index: index, value: $0) }
                )
            }

        case .hidUsage:
            // A keycode is chosen in the Key Selector — the one control in the app
            // that picks one — rather than in a flat menu of every usage. The pick
            // comes back through `writeParameter`, so it is the same immediate,
            // undoable write the menu made.
            KeycodeParameterControl(
                name: name,
                identifier: "picker.parameter.\(index)",
                value: value,
                editor: editor,
                usageEncoding: usageEncoding,
                modifierDisplay: document.modifierDisplay
            ) { picked in
                writeParameter(index: index, value: picked)
            }
        }
    }

    // MARK: - Writes

    /// One click: bind the behaviour, write it, advance. The metadata's defaults
    /// travel with it, so nothing invalid is asked of the keyboard.
    private func assign(_ entry: BehaviourCatalog.Entry) {
        guard let client = session.studioClient else { return }
        Task { await model.assign(behaviourID: entry.id, using: client) }
    }

    private func writeParameter(index: Int, value: UInt32) {
        guard let client = session.studioClient else { return }
        Task { await model.setParameter(at: index, to: value, using: client) }
    }

    private func intBinding(index: Int, value: UInt32) -> Binding<Int> {
        Binding(
            get: { Int(value) },
            set: { writeParameter(index: index, value: UInt32(clamping: $0)) }
        )
    }

    private func uintBinding(index: Int, value: UInt32) -> Binding<UInt32> {
        Binding(
            get: { value },
            set: { writeParameter(index: index, value: $0) }
        )
    }
}
