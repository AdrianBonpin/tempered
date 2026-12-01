import SwiftUI

@main
struct TemperedApp: App {
    var body: some Scene {
        WindowGroup(AppInfo.displayName) {
            RootView()
        }
        .defaultSize(width: 720, height: 480)
    }
}
