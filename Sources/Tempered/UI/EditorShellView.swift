import SwiftUI

/// The editor shell: sidebar routes around a detail pane, under the demo banner
/// when the session is a demo.
///
/// Ticket 08 owns the shell only. The Keymap canvas (09), Combos (15) and
/// Behaviour editing (16) fill the detail pane later; what is here is the frame,
/// the capability-driven enablement, the always-visible lock and the demo banner.
struct EditorShellView: View {
    let session: EditorSession
    @Binding var route: AppRoute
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

                    TemperRule(axis: .vertical)

                    DocumentRailView(session: session)
                        .frame(width: 272)
                }
            }
            .navigationSplitViewStyle(.balanced)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                LockIndicator(session: session)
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
            session.pendingEnding?.isQuit == true ? "Quit with unsaved changes?" : "\(endingVerb) with unsaved changes?",
            isPresented: Binding(get: { session.pendingEnding != nil }, set: { _ in })
        ) {
            if let ending = session.pendingEnding {
                Button("Save and \(ending.isQuit ? "Quit" : endingVerb)") {
                    Task { await session.resolveEnding(.save) }
                }
                Button("Discard and \(ending.isQuit ? "Quit" : endingVerb)", role: .destructive) {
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
            route = session.availability.normalizedSelection(route)
        }
    }

    /// How ending the session is spelled in this session's warning: Demo Mode is
    /// left, a real keyboard is disconnected. The verb is the difference between a
    /// synthetic device and the user's own hardware, which is why it is not one
    /// word for both.
    private var endingVerb: String { session.isDemo ? "Leave" : "Disconnect" }

    private var sidebar: some View {
        List(selection: listSelection) {
            Section {
                ForEach(AppRoute.allCases) { candidate in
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
                if let closedRoutesSummary {
                    Text(closedRoutesSummary)
                        .temperMicro()
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 2)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("sidebar.routes.reason")
                }
            } header: {
                Text("Routes")
                    .temperMicro()
                    .tracking(0.8)
            }

            Section {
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
            } header: {
                Text("Session")
                    .temperMicro()
                    .tracking(0.8)
            }
        }
        .listStyle(.sidebar)
    }

    /// What to say about the routes this session may not open, or `nil` when all
    /// three are open.
    private var closedRoutesSummary: String? {
        let closed = AppRoute.allCases.compactMap { route -> (AppRoute, RouteUnavailability)? in
            guard let unavailability = session.availability.unavailability(of: route) else { return nil }
            return (route, unavailability)
        }
        guard !closed.isEmpty else { return nil }

        let names = closed.map(\.0.title).joined(separator: " and ")
        if closed.contains(where: { $0.1 == .notConfirmed }) {
            return "\(names) open once the keyboard confirms it has them."
        }
        // Short enough to wrap in a 210pt sidebar, and specific about what
        // happened: the probe answered not found. The full explanation is the
        // row's tooltip.
        return "\(names) are not available: this keyboard answered not found."
    }

    /// The list's selection as SwiftUI's optional, routed through
    /// `RouteAvailability` so selecting a closed route lands on the Keymap
    /// rather than on a pane that cannot work.
    private var listSelection: Binding<AppRoute?> {
        Binding(
            get: { route },
            set: { requested in
                guard let requested else { return }
                route = session.availability.normalizedSelection(requested)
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
        .help(unavailability?.explanation(for: route) ?? "\(route.title) is available on this keyboard.")
    }
}

/// The lock, always on screen: a toolbar item, so it is visible even with the
/// sidebar collapsed. It is a state read-out, not a control — Tempered cannot
/// unlock a real keyboard.
private struct LockIndicator: View {
    @Environment(\.temperTheme) private var theme
    let session: EditorSession

    var body: some View {
        Label(
            session.isLocked ? "Locked" : "Unlocked",
            systemImage: session.isLocked ? "lock.fill" : "lock.open"
        )
        .temperCaption()
        .foregroundStyle(theme.color(session.isLocked ? .text : .textMuted))
        .accessibilityIdentifier("shell.lock.state")
    }
}

#Preview {
    EditorShellView(session: EditorSession(), route: .constant(.keymap))
        .temperTheme()
        .frame(width: 1000, height: 700)
}
