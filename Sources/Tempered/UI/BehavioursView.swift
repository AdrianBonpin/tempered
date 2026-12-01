import SwiftUI

/// The Behaviours route: the runtime pool, per-kind availability, and the form
/// generated from the keyboard's own `ConfigSchema`.
///
/// The view is deliberately thin. Every decision it displays — how many slots are
/// free, whether a create may be offered, which control a field gets, whether the
/// form is writable — belongs to `BehavioursModel`, `BehaviourSlotBudget` and
/// `BehaviourForm`, which are unit-tested without a window. What is here is
/// layout, and accessibility identifiers on the individual elements (an
/// identifier on a SwiftUI container is inherited by its children and clobbers
/// theirs).
///
/// The model is built when the route appears, from the session's client, because a
/// route cannot be open without a live session. `prepare()` is `@MainActor`, so the
/// `.task` closure hops to it and no request is ever made from a view body.
struct BehavioursView: View {
    let session: EditorSession
    @State private var model: BehavioursModel?

    var body: some View {
        Group {
            if let model {
                BehavioursContent(model: model)
            } else {
                Text("Opening the runtime behaviour pool…")
                    .temperCaption()
                    .accessibilityIdentifier("behaviours.opening")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Keyed on the session's document generation, like the Keymap canvas: the
        // pool is read through `behaviors.get_custom_behaviors`, which is a
        // **secured** handler, so a keyboard that was locked when this route's
        // task first ran answered `UNLOCK_REQUIRED` — and the unlock must re-read
        // it. The id also re-runs the read when a session is replaced.
        .task(id: session.documentGeneration) { await prepare() }
    }

    @MainActor
    private func prepare() async {
        if model == nil, let gateway = session.behaviourGateway {
            model = BehavioursModel(gateway: gateway)
        }
        // Re-read on every appearance and on every generation bump: availability
        // beside a create control is what the keyboard says, never a cached guess.
        await model?.load()
    }
}

// MARK: - Content

private struct BehavioursContent: View {
    let model: BehavioursModel
    @Environment(\.temperTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            availabilityPanel

            if let notice = model.notice {
                noticeCard(notice)
            }

            if let label = model.write.label {
                inFlight(label)
            }

            if let editor = model.editor {
                editorPanel(editor)
                    // A new identity per behaviour, so the text controls' local
                    // state is seeded afresh rather than carried between slots.
                    .id(editor.id)
            }

            listPanel
        }
    }

    // MARK: Availability

    /// The pool, split by kind — the arithmetic the wire does not do.
    private var availabilityPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("SLOTS")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)

                Spacer(minLength: 8)

                Text(model.poolSummary)
                    .temperMicro()
                    .accessibilityIdentifier("behaviours.pool.total")
            }

            Text(
                "The keyboard reports one total for its runtime pool and names each behaviour's kind. "
                    + "Tempered splits the total by kind, so a create is never offered that the keyboard "
                    + "would refuse."
            )
            .temperCaption()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("behaviours.availability.note")

            ForEach(model.availability) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text(entry.kind)
                            .temperTechnical()
                            .frame(width: 90, alignment: .leading)

                        Text(entry.summary)
                            .temperCaption()
                            .accessibilityIdentifier("behaviours.availability.\(entry.kind)")

                        Spacer(minLength: 8)

                        Button(model.createLabel(for: entry.kind)) {
                            Task { await model.beginCreate(entry.kind) }
                        }
                        .buttonStyle(TemperSecondaryButtonStyle())
                        .disabled(!model.canCreate(entry.kind))
                        .accessibilityIdentifier("behaviours.create.\(entry.kind)")
                    }

                    if let refusal = model.createRefusal(for: entry.kind) {
                        Text(refusal)
                            .temperMicro()
                            .padding(.leading, 100)
                            .accessibilityIdentifier("behaviours.create.\(entry.kind).closed")
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    // MARK: The list

    private var listPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("BEHAVIOURS")
                .temperMicro()
                .foregroundStyle(theme.color(.accentMuted))
                .tracking(0.8)

            if model.isLoading, !model.hasLoaded {
                Text("Reading the keyboard's behaviours…")
                    .temperCaption()
                    .accessibilityIdentifier("behaviours.loading")
            } else if model.rows.isEmpty {
                Text("No runtime behaviours yet. Create one to give keys a hold-tap or a sticky key.")
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("behaviours.empty")
            } else {
                ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                    rowView(row, index: index)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    private func rowView(_ row: BehavioursModel.Row, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.name)
                    .temperBody()
                    .accessibilityIdentifier("behaviours.row.\(index).name")

                Text(row.kind)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("behaviours.row.\(index).kind")

                Text("slot \(row.id)")
                    .temperTechnical(size: TemperTypeScale.micro)
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("behaviours.row.\(index).slot")

                Spacer(minLength: 8)

                Button("Edit") {
                    model.beginEdit(row.id)
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(model.write != .idle || model.editor != nil)
                .accessibilityIdentifier("behaviours.row.\(index).edit")

                Button("Remove") {
                    Task { await model.remove(row.id) }
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(model.write != .idle)
                .accessibilityIdentifier("behaviours.row.\(index).remove")
            }

            Text(row.subBindings.summary)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("behaviours.row.\(index).subbindings")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel(.input, fill: .surfaceRaised)
    }

    // MARK: The form

    private func editorPanel(_ editor: BehavioursModel.Editor) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(editor.isNew ? "New \(editor.form.kind)" : "Editing \(editor.form.displayName)")
                    .temperTitle()
                    .accessibilityIdentifier("behaviours.editor.title")

                Spacer(minLength: 8)

                Text("rendered from the keyboard's schema")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .accessibilityIdentifier("behaviours.editor.schema")
            }

            TemperRule()

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Name")
                    .temperBody()
                    .frame(width: 180, alignment: .leading)

                TextField("Behaviour name", text: nameBinding(editor))
                    .temperInputStyle()
                    .frame(width: 240)
                    .accessibilityIdentifier("behaviours.editor.name")
            }

            // The keyboard's fields, in the order its descriptor reports them.
            // Nothing here knows what any of them is called.
            ForEach(editor.form.fields) { field in
                fieldRow(field)
            }

            subBindingPanel(editor)

            HStack(spacing: 10) {
                Button("Save") {
                    Task { await model.save() }
                }
                .buttonStyle(TemperPrimaryButtonStyle())
                .disabled(!model.canSave)
                .accessibilityIdentifier("behaviours.editor.save")

                Button("Cancel") {
                    Task { await model.cancelEditing() }
                }
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(model.write != .idle)
                .accessibilityIdentifier("behaviours.editor.cancel")

                if !model.issues.isEmpty {
                    Text(
                        model.issues.count == 1
                            ? "1 field needs attention"
                            : "\(model.issues.count) fields need attention"
                    )
                    .temperCaption()
                    .accessibilityIdentifier("behaviours.editor.refusal")
                }

                Spacer(minLength: 8)

                if editor.isNew {
                    Text("Cancelling removes the behaviour this form created.")
                        .temperMicro()
                        .accessibilityIdentifier("behaviours.editor.cancel.note")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    private func nameBinding(_ editor: BehavioursModel.Editor) -> Binding<String> {
        Binding(
            get: { editor.form.displayName },
            set: { model.updateName($0) }
        )
    }

    private func fieldRow(_ field: BehaviourFormField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(field.label)
                    .temperBody()
                    .frame(width: 180, alignment: .leading)
                    .accessibilityIdentifier("behaviours.field.\(field.key).label")

                control(for: field)

                Spacer(minLength: 8)
            }

            if !field.hint.isEmpty {
                Text(field.hint)
                    .temperMicro()
                    .padding(.leading, 190)
                    .accessibilityIdentifier("behaviours.field.\(field.key).hint")
            }

            if let issue = model.issues.first(where: { $0.key == field.key }) {
                Text(issue.message)
                    .temperCaption()
                    .foregroundStyle(theme.color(.accentMuted))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 190)
                    .accessibilityIdentifier("behaviours.field.\(field.key).issue")
            }
        }
    }

    /// The control a field's reported schema calls for.
    @ViewBuilder
    private func control(for field: BehaviourFormField) -> some View {
        switch field.control {
        case .integer:
            IntegerFieldControl(field: field) { value in
                model.update(field.key, to: .integer(value))
            }

        case .choice(let names):
            Picker("", selection: choiceBinding(field)) {
                ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                    Text(name).tag(UInt32(index))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 220)
            .accessibilityIdentifier("behaviours.field.\(field.key)")

        case .toggle:
            Toggle("", isOn: toggleBinding(field))
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityIdentifier("behaviours.field.\(field.key)")

        case .keyPositions:
            PositionsFieldControl(field: field) { positions in
                model.update(field.key, to: .keyPositions(positions))
            }

        case .readOnly(let reason):
            HStack(spacing: 8) {
                Text(displayValue(field))
                    .temperTechnical()
                Text(reason.explanation)
                    .temperMicro()
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("behaviours.field.\(field.key).readonly")
        }
    }

    private func choiceBinding(_ field: BehaviourFormField) -> Binding<UInt32> {
        Binding(
            get: {
                if case .choice(let index) = field.value { return index }
                return 0
            },
            set: { index in model.update(field.key, to: .choice(index: index)) }
        )
    }

    private func toggleBinding(_ field: BehaviourFormField) -> Binding<Bool> {
        Binding(
            get: {
                if case .toggle(let flag) = field.value { return flag }
                return false
            },
            set: { flag in model.update(field.key, to: .toggle(flag)) }
        )
    }

    /// A field's value in one line, for the read-only variants.
    private func displayValue(_ field: BehaviourFormField) -> String {
        switch field.value {
        case .integer(let value): "\(value)"
        case .choice(let index):
            if case .choice(let names) = field.control, Int(index) < names.count {
                names[Int(index)]
            } else {
                "option \(index)"
            }
        case .toggle(let flag): flag ? "On" : "Off"
        case .keyPositions(let positions): BehaviourPositionList.format(positions)
        case .behaviourReference(let id): "behaviour \(id)"
        case .unrecognised: "—"
        }
    }

    // MARK: Sub-bindings

    /// What the behaviour is fixed to, read-only, and why.
    private func subBindingPanel(_ editor: BehavioursModel.Editor) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("SUB-BINDINGS")
                    .temperMicro()
                    .foregroundStyle(theme.color(.accentMuted))
                    .tracking(0.8)

                Text("read-only")
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .overlay {
                        Capsule().strokeBorder(theme.color(.border), lineWidth: TemperBorder.width)
                    }
                    .accessibilityIdentifier("behaviours.editor.subbindings.badge")
            }

            if editor.subBindings.isEmpty {
                Text("The keyboard reports no parameter cells for this behaviour.")
                    .temperCaption()
                    .accessibilityIdentifier("behaviours.editor.subbindings.empty")
            } else {
                ForEach(editor.subBindings.cells) { cell in
                    Text(cell.label)
                        .temperTechnical()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("behaviours.editor.subbindings.cell.\(cell.index)")
                }
            }

            Text(BehaviourSubBindings.explanatoryNote)
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("behaviours.editor.subbindings.note")
        }
        .padding(.top, 4)
    }

    // MARK: In flight and notices

    private func inFlight(_ label: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(label)
                .temperCaption()
                .accessibilityIdentifier("behaviours.write.inflight")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func noticeCard(_ notice: BehavioursModel.Notice) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: TemperTypeScale.body))
                .foregroundStyle(theme.color(.accentMuted))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(notice.message)
                    .temperBody()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("behaviours.notice")

                if let code = notice.code {
                    Text(code)
                        .temperTechnical()
                        .foregroundStyle(theme.color(.textMuted))
                        .accessibilityIdentifier("behaviours.notice.code")
                }
            }

            Spacer(minLength: 8)

            Button("Dismiss") {
                model.dismissNotice()
            }
            .buttonStyle(TemperSecondaryButtonStyle())
            .accessibilityIdentifier("behaviours.notice.dismiss")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }
}

// MARK: - Field controls

/// A bounded integer, edited as text.
///
/// Text rather than a `Stepper`/`Formatter` because the field holds a signed
/// integer whose floor can be **−1** (`require_prior_idle_ms`, where −1 means
/// "disabled"): a formatter that reformatted mid-typing would eat the minus sign
/// and clamp the value to 0, which is the one thing the spec says the client must
/// not do. The text stays as typed, and only a parse that yields a whole number is
/// handed to the form.
private struct IntegerFieldControl: View {
    let field: BehaviourFormField
    let onChange: (Int32) -> Void
    @State private var text: String

    init(field: BehaviourFormField, onChange: @escaping (Int32) -> Void) {
        self.field = field
        self.onChange = onChange
        _text = State(initialValue: Self.text(for: field.value))
    }

    private static func text(for value: BehaviourFieldValue) -> String {
        switch value {
        case .integer(let number): "\(number)"
        default: ""
        }
    }

    var body: some View {
        TextField("", text: $text)
            .temperInputStyle()
            .frame(width: 100)
            .accessibilityIdentifier("behaviours.field.\(field.key)")
            .onChange(of: text) { _, newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespaces)
                guard let value = Int32(trimmed) else { return }
                onChange(value)
            }
    }
}

/// A list of key positions, edited as comma-separated numbers.
///
/// The count beyond the schema's cap is the *form's* refusal (see
/// `BehaviourForm`); a mistyped token is this control's own complaint, shown beside
/// it, because a half-read list would silently drop a position the user meant to
/// keep.
private struct PositionsFieldControl: View {
    let field: BehaviourFormField
    let onChange: ([UInt32]) -> Void
    @State private var text: String
    @State private var isUnreadable = false

    init(field: BehaviourFormField, onChange: @escaping ([UInt32]) -> Void) {
        self.field = field
        self.onChange = onChange
        _text = State(initialValue: Self.text(for: field.value))
    }

    private static func text(for value: BehaviourFieldValue) -> String {
        switch value {
        case .keyPositions(let positions): BehaviourPositionList.format(positions)
        default: ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            TextField("e.g. 3, 12, 27", text: $text)
                .temperInputStyle()
                .frame(width: 220)
                .accessibilityIdentifier("behaviours.field.\(field.key)")
                .onChange(of: text) { _, newValue in
                    guard let positions = BehaviourPositionList.parse(newValue) else {
                        isUnreadable = true
                        return
                    }
                    isUnreadable = false
                    onChange(positions)
                }

            if isUnreadable {
                Text("Key positions are whole numbers, separated by commas.")
                    .temperCaption()
                    .accessibilityIdentifier("behaviours.field.\(field.key).unreadable")
            }
        }
    }
}

// MARK: - Input styling

/// gridline's input shape: `surfaceRaised`, `rounded-lg`, the one 1px border. The
/// app's own style rather than AppKit's, so a light appearance is the token set's
/// and not a mix of two palettes.
private struct TemperInputModifier: ViewModifier {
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
    func temperInputStyle() -> some View {
        modifier(TemperInputModifier())
    }
}

#Preview {
    BehavioursView(session: EditorSession())
        .temperTheme()
        .frame(width: 720, height: 620)
}
