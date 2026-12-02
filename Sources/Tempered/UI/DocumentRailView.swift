import SwiftUI

/// The right rail: the Physical Layout the canvas is drawn against, and the three
/// document verbs — Export, Import, Restore Stock Settings.
///
/// This is the spec's IA ("centre canvas, right rail (Physical Layout selector, Export /
/// Import / Reset, Save / Discard)") with one deliberate difference: **Save and Discard
/// Unsaved Changes are not here**. They live in `UnsavedChangesBar`, above every route,
/// because unsaved changes belong to the keyboard rather than to one pane — an edit made
/// on the canvas is still unsaved after a trip to Combos, and a Discard that could only be
/// found on the Keymap route is a control a person loses. The rail says so in words
/// (`StockSettingsReset.detail`) rather than duplicating them.
///
/// Nothing here performs protocol work: `DocumentRailModel`'s methods are `await`ed on
/// the session's client, which runs on its own executor, and every verb's in-flight state
/// is published so the rail can show it.
struct DocumentRailView: View {
    let session: EditorSession

    @State private var model = DocumentRailModel(files: KeymapArchiveFiles.resolved())

    @Environment(\.temperTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    layoutSection

                    TemperRule()

                    documentSection

                    TemperRule()

                    resetSection

                    if let report = model.report {
                        TemperRule()
                        reportSection(report)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.color(.surface))
        // The same seam every route uses: `.task(id:)` re-runs when the session
        // publishes "read now" — a connect, an unlock, a discard, an import, a reset, or
        // this rail's own layout switch. One fact, one mechanism, no observer.
        .task(id: session.documentGeneration) {
            guard let client = session.studioClient else { return }
            await model.readLayouts(using: client)
        }
        // Restoring Stock Settings is destructive and irreversible, so it is asked for
        // in a sheet that offers the Export first — literally, as its first button.
        //
        // The confirmation is the **model's** state, not this view's: that is what makes the
        // busy race impossible. `confirmStockSettingsReset()` raises it only while no verb is
        // running, so a reset cannot be confirmed against a rail that is mid-export.
        .alert(StockSettingsReset.title, isPresented: $model.isConfirmingReset) {
            Button(StockSettingsReset.exportFirstLabel) {
                runExport()
            }
            .accessibilityIdentifier("rail.reset.export")

            Button(StockSettingsReset.confirmLabel, role: .destructive) {
                guard let client = session.studioClient else { return }
                Task {
                    if await model.restoreStockSettings(using: client, deviceName: session.deviceName) {
                        // The keymap, the combo pool and the behaviour pool were all
                        // replaced, so every route's document describes state that no
                        // longer exists.
                        session.documentStateDidChange()
                    }
                }
            }
            .disabled(model.isBusy || session.isLocked)
            .accessibilityIdentifier("rail.reset.confirm")

            Button("Cancel", role: .cancel) {}
        } message: {
            Text(StockSettingsReset.detail(deviceName: session.deviceName))
        }
    }

    // MARK: - Physical Layout

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Physical Layout")

            switch model.layouts {
            case .waiting:
                Text("The Physical Layouts are read from the keyboard when the session opens.")
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rail.layout.note")

            case .reading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Reading the Physical Layouts…")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }
                .accessibilityIdentifier("rail.layout.inflight")

            case .failed(let message):
                VStack(alignment: .leading, spacing: 6) {
                    Text("The Physical Layouts could not be read.")
                        .temperCaption()
                        .foregroundStyle(theme.color(.text))
                    Text(message)
                        .temperMicro()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rail.layout.failed")
                    Button("Try Again") {
                        guard let client = session.studioClient else { return }
                        Task { await model.readLayouts(using: client) }
                    }
                    .buttonStyle(.plain)
                    .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .medium))
                    .foregroundStyle(theme.color(.text))
                    .accessibilityIdentifier("rail.layout.retry")
                }

            case .ready(let layouts, let activeIndex):
                if layouts.isEmpty {
                    // Not an error: a keyboard that reports no layout has nothing to
                    // draw, and saying so is more useful than an empty section.
                    Text("This keyboard reported no Physical Layout. The canvas draws what keymap.get_physical_layouts answers.")
                        .temperCaption()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rail.layout.note")
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(layouts) { layout in
                            layoutRow(layout, isActive: layout.index == activeIndex)
                        }
                    }

                    if layouts.count == 1 {
                        // One layout is not a choice, and the rail does not pretend it is:
                        // the row above is the keyboard's answer, and there is no second
                        // one to switch to.
                        Text(
                            """
                            This keyboard reports one Physical Layout, so there is nothing to switch. \
                            The canvas is drawn against it, and its key positions are the ones the keymap \
                            is numbered by.
                            """
                        )
                        .temperMicro()
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rail.layout.note")
                    } else {
                        Text("Switching asks the keyboard to change its own active layout (keymap.set_active_physical_layout), then re-reads every document.")
                            .temperMicro()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("rail.layout.note")
                    }

                    if model.isSwitchingLayout {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Switching the Physical Layout…")
                                .temperMicro()
                                .foregroundStyle(theme.color(.textMuted))
                        }
                        .accessibilityIdentifier("rail.layout.switching")
                    }
                }
            }
        }
    }

    /// One layout in the selector: the keyboard's own display name, and a tick when it
    /// is the active one.
    ///
    /// A `Button` rather than a `Picker`: a picker offers "choose one of these" and would
    /// send a layout change when SwiftUI pre-selects an entry, while this sends a write
    /// only when a person clicks a **different** layout — which is what "the keyboard's
    /// own operation, on request" has to mean for a control beside a live document.
    private func layoutRow(_ layout: PhysicalLayoutOption, isActive: Bool) -> some View {
        Button {
            guard let client = session.studioClient else { return }
            Task {
                if await model.selectLayout(layout.index, using: client) {
                    session.documentStateDidChange()
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: TemperTypeScale.small))
                    .foregroundStyle(theme.color(isActive ? .accent : .textMuted))
                    .accessibilityHidden(true)

                Text(layout.name)
                    .temperTechnical(size: TemperTypeScale.small, weight: isActive ? .medium : .regular)
                    .lineLimit(2)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text(isActive ? "active" : "switch")
                    .temperMicro()
            }
            .contentShape(Rectangle())
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .disabled(isActive || model.isBusy)
        .accessibilityIdentifier("rail.layout.option.\(layout.index)")
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .help(
            isActive
                ? "\(layout.name) is the Physical Layout the keyboard has active."
                : "Ask the keyboard to make \(layout.name) its active Physical Layout."
        )
    }

    // MARK: - Export and Import

    private var documentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Document")

            Text(
                """
                The whole editable state — every layer's bindings, the combo pool and the runtime \
                behaviours — as one versioned JSON document, for a backup, a diff, or another keyboard.
                """
            )
            .temperCaption()
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button("Export…") { runExport() }
                    .buttonStyle(TemperSecondaryButtonStyle())
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("rail.export")
                    .help("Write this keyboard's whole editable state to a JSON document")

                Button("Import…") { runImport() }
                    .buttonStyle(TemperSecondaryButtonStyle())
                    .disabled(model.isBusy || session.isLocked)
                    .accessibilityIdentifier("rail.import")
                    .help(importHelp)
            }

            if model.isExporting || model.isImporting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(model.isExporting ? "Reading the keyboard, then writing the document…" : "Checking the document against this keyboard…")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }
                .accessibilityIdentifier("rail.document.inflight")
            }
        }
    }

    private var importHelp: String {
        if session.isLocked {
            return "A locked keyboard refuses every write, and an import writes. Unlock it first."
        }
        return "Read a document exported from Tempered, check it whole against this keyboard, then apply it. Import never saves — the changes reach the keyboard's RAM, so the Unsaved Changes bar offers Save."
    }

    private func runExport() {
        guard let client = session.studioClient else { return }
        Task { await model.export(using: client, deviceName: session.deviceName) }
    }

    private func runImport() {
        guard let client = session.studioClient else { return }
        Task {
            if await model.importDocument(using: client) {
                // The import's writes landed: every route's document is stale, and the
                // keyboard's own Unsaved Changes announcements say what is now pending.
                session.documentStateDidChange()
            }
        }
    }

    // MARK: - Restore Stock Settings

    private var resetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Stock Settings")

            Text("Restore what the firmware compiled in: the devicetree keymap, no combos, and the pool's own defaults.")
                .temperCaption()
                .fixedSize(horizontal: false, vertical: true)

            Button("Reset to Stock Settings…") { model.confirmStockSettingsReset() }
                .buttonStyle(TemperSecondaryButtonStyle())
                .disabled(model.isBusy || session.isLocked)
                .accessibilityIdentifier("rail.reset")
                .help(
                    session.isLocked
                        ? "A locked keyboard refuses every write. Unlock it first."
                        : "Ask first — and the sheet offers Export before it restores anything."
                )

            // The glossary's flagged ambiguity, said on screen: three verbs in this app
            // can look like "throw my edits away", and only one of them is this.
            Text(
                """
                Reset here restores Stock Settings. Discard Unsaved Changes — in the bar above, whenever \
                edits exist — reloads what the keyboard has stored in NVS and touches nothing else, and \
                Import applies a document. They are three different verbs.
                """
            )
            .temperMicro()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("rail.reset.distinction")

            if model.isResetting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Restoring Stock Settings…")
                        .temperMicro()
                        .foregroundStyle(theme.color(.textMuted))
                }
                .accessibilityIdentifier("rail.reset.inflight")
            }
        }
    }

    // MARK: - The report

    private func reportSection(_ report: DocumentRailReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol(for: report.verdict))
                    .font(.system(size: TemperTypeScale.micro))
                    .foregroundStyle(theme.color(report.verdict == .done ? .accent : .accentMuted))
                    .accessibilityHidden(true)

                Text(headline(for: report.verdict))
                    .temperMicro()
                    .tracking(0.8)

                Spacer(minLength: 4)

                Button("Dismiss") { model.dismissReport() }
                    .buttonStyle(.plain)
                    .font(theme.font(.interface, size: TemperTypeScale.micro, weight: .medium))
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("rail.report.dismiss")
            }

            Text(report.headline)
                .temperBody()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("rail.report.headline")

            ForEach(Array(report.lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .temperCaption()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rail.report.line.\(index)")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .temperPanel()
    }

    private func symbol(for verdict: DocumentRailReport.Verdict) -> String {
        switch verdict {
        case .done: "checkmark.circle"
        case .inPart: "exclamationmark.triangle"
        case .refused: "xmark.octagon"
        case .unverified: "questionmark.circle"
        }
    }

    private func headline(for verdict: DocumentRailReport.Verdict) -> String {
        switch verdict {
        case .done: "DONE"
        case .inPart: "PARTLY APPLIED"
        case .refused: "NOT APPLIED"
        case .unverified: "UNVERIFIED"
        }
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .temperMicro()
            .tracking(0.8)
    }
}

#Preview {
    DocumentRailView(session: EditorSession())
        .temperTheme()
        .frame(width: 300, height: 700)
}
