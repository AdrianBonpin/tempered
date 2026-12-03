import SwiftUI

/// The editor shell: sidebar sections around a detail pane, under the demo banner
/// when the session is a demo.
///
/// The sidebar is **Session → Editor → Profiles** (`EditorSidebarSection`), the
/// route's canvas is the detail pane, and the document's rail is the last column —
/// collapsed behind one toolbar toggle, because the canvas is what the editor is
/// for and the rail is one click away.
/// Lock state is stated in the Session section, the route header and the lock modal;
/// the v1 toolbar read-out is deliberately gone. The toolbar's other control is the
/// session's exit — **Disconnect**, or **Leave Demo Mode** on a synthetic device —
/// which raises the Save / Discard / Cancel confirm when RAM-only edits are at stake.
struct EditorShellView: View {
    let session: EditorSession
    @Binding var route: AppRoute
    /// The app's stored Profiles. App-level rather than session-level: profiles outlive a
    /// session (that is the point of them), so they live where `RootView` keeps the app's
    /// state and survive a disconnect and a relaunch.
    let profiles: ProfilesModel
    @Environment(\.temperTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            // Above the routes, not inside them: a demo session cannot be on
            // screen without its banner. A stack row rather than a safe-area
            // inset: an inset on a `NavigationSplitView` is ignored, and the
            // banner would sit on top of the first sidebar row.
            if session.isDemo {
                DemoBanner(session: session)
            }

            // Under the demo banner and above the routes, for the same reason the
            // banner is here: it is a fact about the session, not about a route,
            // and it must be visible from every one of them. It appears only while
            // the keyboard is holding RAM-only edits (`UnsavedChanges`).
            if !session.unsavedChanges.isClean {
                UnsavedChangesBar(session: session)
            }

            NavigationSplitView {
                sidebar
                    .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 280)
            } detail: {
                // The spec's IA: the route's canvas in the middle, the document's rail on
                // the right (`DocumentRailView`: the Physical Layout selector, Export /
                // Import / Reset). A column of the detail pane rather than a third
                // `NavigationSplitView` column, because the rail belongs to the session's
                // document and not to a route — it stays put when the route changes, which
                // is exactly what a third column's selection would not do.
                HStack(spacing: 0) {
                    RouteDetailView(route: route, session: session)

                    // The rail is a column of the detail pane, and it collapses
                    // into nothing: the route's canvas then takes the width the rail
                    // and its rule had, because the `HStack` has nothing else to give
                    // the space to.
                    if !session.isDocumentRailCollapsed {
                        TemperRule(axis: .vertical)

                        DocumentRailView(session: session)
                            .frame(width: 272)
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            // Two controls, and both are about the session rather than a route. The
            // exit is first because it is the one control that ends everything (ticket
            // 06); the rail's toggle follows, because it has to be visible while the
            // thing it shows is not. The v1 lock read-out is gone — lock state stays in
            // the Session section, the route header and the lock modal.
            ToolbarItem(placement: .primaryAction) {
                Button {
                    session.requestDisconnect()
                } label: {
                    // The session's own word: *Disconnect* for the user's keyboard,
                    // *Leave Demo Mode* for a Synthetic Device (`endingVerb`). One
                    // property, so this control, the app menu's item and the confirm
                    // they raise cannot disagree.
                    Label(session.disconnectTitle, systemImage: "rectangle.portrait.and.arrow.right")
                }
                .accessibilityIdentifier("shell.disconnect")
                .help("\(session.disconnectTitle) and return to the connect screen. Unsaved changes are confirmed first.")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    session.toggleDocumentRail()
                } label: {
                    Label(railToggleLabel, systemImage: "sidebar.trailing")
                }
                .accessibilityIdentifier("shell.rail.toggle")
                .help(railToggleLabel)
            }
        }
        // A sheet whose binding cannot be set false: the lock modal is not
        // dismissable, and `.interactiveDismissDisabled` covers Esc as well.
        .sheet(isPresented: Binding(get: { session.isLocked }, set: { _ in })) {
            LockModalView(session: session)
        }
        // Quitting or leaving the session with RAM-only edits asks first, and the
        // three answers are the whole warning: save them, drop them deliberately,
        // or stay. AppKit is blocked on this when the question is a quit
        // (`EditorSession.requestQuit`), so Cancel is an answer rather than a
        // shrug.
        .alert(
            session.pendingEnding?.isQuit == true ? "Quit with unsaved changes?" : "\(session.endingVerb) with unsaved changes?",
            isPresented: Binding(get: { session.pendingEnding != nil }, set: { _ in })
        ) {
            if let ending = session.pendingEnding {
                Button("Save and \(ending.isQuit ? "Quit" : session.endingVerb)") {
                    Task { await session.resolveEnding(.save) }
                }
                Button("Discard and \(ending.isQuit ? "Quit" : session.endingVerb)", role: .destructive) {
                    Task { await session.resolveEnding(.discard) }
                }
                Button("Cancel", role: .cancel) {
                    Task { await session.resolveEnding(.cancel) }
                }
            }
        } message: {
            Text(session.unsavedChanges.endingWarning)
        }
        .onChange(of: session.capabilities) { _, _ in
            // A probe result can never leave a closed route selected.
            route = session.sidebarRoutes.selected(route)
        }
        .onChange(of: session.keyboardTestOffer) { _, _ in
            // Nor can a route this session no longer offers: connecting a different
            // keyboard (USB to Bluetooth, hardware to Demo) must not leave the Keyboard Test
            // on screen when it is not drawn in the sidebar.
            route = session.sidebarRoutes.selected(route)
        }
        // The store is read when the editor appears. It is a small local file, read off the
        // main thread (`ProfilesModel.load`), and the section shows the read in flight
        // rather than an empty list that might be wrong.
        .task {
            await profiles.load()
        }
    }

    /// What the rail's toggle offers next. The label is the **action**, so VoiceOver
    /// hears what a click will do rather than a state it cannot change from here.
    private var railToggleLabel: String {
        session.isDocumentRailCollapsed ? "Show Document Rail" : "Hide Document Rail"
    }

    private var sidebar: some View {
        List(selection: listSelection) {
            // The order is the model's: Session first, then Editor, then Profiles.
            // A section with nothing to draw yet is left out (`isPopulated`).
            ForEach(EditorSidebarSection.allCases.filter(\.isPopulated)) { section in
                Section {
                    // A section whose prose is behind an ⓘ draws its heading as the section's
                    // **first row**, because a `List` section header is flattened into one
                    // accessibility element with no children — which would put the ⓘ out of
                    // VoiceOver's reach (`SidebarSectionHeader`). The row carries no tag, so it
                    // is not a place the selection can land.
                    if section.info != nil {
                        SidebarSectionHeader(section: section)
                            .listRowSeparator(.hidden)
                    }

                    rows(in: section)
                } header: {
                    if section.info == nil {
                        Text(section.title)
                            .temperMicro()
                            .tracking(0.8)
                            .accessibilityIdentifier("sidebar.section.\(section.rawValue)")
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    /// One section's rows. Session is the session's own facts, Editor is the routes
    /// (and, when one is closed, the one sentence that says why), and Profiles has
    /// no rows until ticket 11 stores one.
    @ViewBuilder
    private func rows(in section: EditorSidebarSection) -> some View {
        switch section {
        case .session:
            sessionFacts

        case .editor:
            // The rows this session draws: every Editor route, minus the Keyboard Test
            // where it does not exist at all — Demo Mode, and a session with no link
            // (`SidebarRoutes.draws`). Over Bluetooth it *is* drawn (ticket 17): the offer
            // scopes the test to the keyboard's own HID node and confirms it by a press,
            // so a wireless session has the row rather than a shade of doubt about it.
            ForEach(session.sidebarRoutes.rows(in: section)) { candidate in
                SidebarRow(route: candidate, availability: session.availability)
                    .tag(candidate)
                    .disabled(!session.availability.isEnabled(candidate))
            }

            // Graceful copy for a closed route, in the open: a disabled row
            // cannot be selected, so the explanation it would otherwise show
            // in the detail pane lives here, under the routes (and in each
            // row's tooltip). A row rather than a bottom inset — an inset
            // added a minimum height the split view passed on to a small
            // window.
            if let summary = session.availability.unavailableSummary {
                Text(summary)
                    .temperMicro()
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 2)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("sidebar.editor.reason")
            }

        case .profiles:
            // The third section, in the spec's order: what the app kept from this keyboard.
            ProfilesSection(profiles: profiles, session: session)
        }
    }

    /// What this session is connected to, first in the sidebar because it is the
    /// thing everything else acts on.
    @ViewBuilder
    private var sessionFacts: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.deviceName.isEmpty ? "No device name" : session.deviceName)
                .temperBody()
                .accessibilityIdentifier("sidebar.device-name")

            Text(session.isDemo ? "Synthetic Device" : "Connected keyboard")
                .temperMicro()
                .accessibilityIdentifier("sidebar.device-kind")
        }
        .padding(.vertical, 2)

        Label(session.lockSummary, systemImage: session.isLocked ? "lock.fill" : "lock.open")
            .temperCaption()
            .foregroundStyle(theme.color(.textMuted))
            .accessibilityIdentifier("sidebar.lock")

        // The battery, beside the device and its lock: a fact about the keyboard in
        // front of you. It draws nothing at all for a session with no battery channel
        // (Demo Mode), and names the absence for one that has none to read
        // (`BatterySessionView`).
        if session.battery.isShown {
            BatterySessionView(session: session)
        }
    }

    /// The list's selection as SwiftUI's optional, routed through
    /// `RouteAvailability` so selecting a closed route lands on the Keymap
    /// rather than on a pane that cannot work.
    private var listSelection: Binding<AppRoute?> {
        Binding(
            get: { route },
            set: { requested in
                guard let requested else { return }
                // One answer for both gates: a closed route falls back to the Keymap, and so
                // does a route this session does not draw.
                route = session.sidebarRoutes.selected(requested)
            }
        )
    }
}

/// One sidebar route: its symbol, its name, and — when it is closed — the reason
/// in one word. Disabled rows are visibly muted, and the badge is what a
/// screenshot shows; the detail pane carries the full explanation.
private struct SidebarRow: View {
    @Environment(\.temperTheme) private var theme
    let route: AppRoute
    let availability: RouteAvailability

    var body: some View {
        let unavailability = availability.unavailability(of: route)
        HStack(spacing: 8) {
            Image(systemName: route.symbolName)
                .font(.system(size: TemperTypeScale.small))
                .foregroundStyle(theme.color(unavailability == nil ? .text : .textMuted))
                .accessibilityHidden(true)

            Text(route.title)
                .temperBody()
                .foregroundStyle(theme.color(unavailability == nil ? .text : .textMuted))
                .accessibilityIdentifier("route.\(route.rawValue).title")

            Spacer(minLength: 4)

            if let unavailability {
                Text(unavailability.badge)
                    .temperMicro()
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("route.\(route.rawValue).unavailable")
            }
        }
        .padding(.vertical, 1)
        .help(availability.rowHelp(for: route))
    }
}

#Preview {
    EditorShellView(
        session: EditorSession(),
        route: .constant(.keymap),
        profiles: ProfilesModel()
    )
    .temperTheme()
    .frame(width: 1000, height: 700)
}
