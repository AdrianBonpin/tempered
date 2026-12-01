import SwiftUI

/// The window's root: the design tokens, and one of two places to be.
///
/// Nothing connected — or a start in progress, or a start that failed — is the
/// connect screen. A live session is the editor shell. The switch is the only
/// branch at the top of the app, so "first run shows the connect screen" and
/// "Demo Mode shows the editor" are one comparison, not a scattered flag.
///
/// Accessibility identifiers stay on the individual elements: an identifier on a
/// SwiftUI container is inherited by its children and clobbers theirs.
struct RootView: View {
    @State private var session = EditorSession()
    @State private var route: AppRoute = .keymap

    var body: some View {
        RootContent(session: session, route: $route)
            .temperTheme()
    }
}

private struct RootContent: View {
    let session: EditorSession
    @Binding var route: AppRoute
    @Environment(\.temperTheme) private var theme

    var body: some View {
        Group {
            if session.isConnected {
                EditorShellView(session: session, route: $route)
            } else {
                ConnectView(session: session)
            }
        }
        // The window's size, stated on the content because that is the only
        // place macOS reads it: AppKit sizes a SwiftUI window to its content's
        // fitting size, and `.defaultSize` on the scene is a hint it does not
        // use when the content can say for itself. These are the window's
        // minimums — an editor with a sidebar, a canvas and a banner needs the
        // room — and both screens lay out inside them without clipping.
        .frame(minWidth: 980, minHeight: 720)
        .background(theme.color(.canvas))
        .animation(TemperMotion.curve(), value: session.isConnected)
        .animation(TemperMotion.curve(), value: session.phase)
    }
}

#Preview {
    RootView()
}
