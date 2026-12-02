import AppKit
import Foundation
import UniformTypeIdentifiers

/// What one trip through a Profile's save or open panel produced.
///
/// `cancelled` is deliberately its own case rather than a failure: a person who dismisses a
/// panel did not fail at anything, and the section says nothing about it. The shape is the
/// keymap document's (`KeymapArchiveFileOutcome`), kept separate so each surface's panel copy
/// — and each surface's verbs — stay their own.
enum ProfileFileOutcome: Equatable, Sendable {
    /// The file landed. `name` is the file's last path component, for the report — never the
    /// whole path, which would put a person's home folder on screen.
    case file(name: String, data: Data)

    /// The panel was dismissed. Nothing was written and nothing was read.
    case cancelled

    /// The panel or the write failed, in the user's terms.
    case failed(String)
}

/// Where a Profile's settings file goes and where one comes from, as the Profiles section sees
/// it.
///
/// ## Why this is a seam and not just two panels
///
/// An `NSSavePanel` cannot be driven from a unit test (an XCTest that tried would hang the
/// machine-wide test lock until a person clicked it), and it cannot be driven from XCUITest
/// either — since macOS 10.15 the panel is drawn by an out-of-process service. So the flow
/// above it — read a file, validate it offline, put a Profile in the list, report exactly what
/// happened — is tested against a double (`InMemoryProfileFileIO`), and this protocol is the
/// boundary. What no test covers is a click on a system panel; that is the same honest gap
/// `KeymapArchiveFileIO` documents for the rail.
///
/// `@MainActor` because both implementations are AppKit panels; the methods are `async` so no
/// panel blocks the main thread while it is up (spec: "the UI never blocks on I/O").
@MainActor
protocol ProfileFileIO {
    /// **Export**: show a save panel suggesting `suggestedFilename`, and write `data` there.
    func write(
        _ data: Data,
        suggestedFilename: String,
        fileExtension: String
    ) async -> ProfileFileOutcome

    /// **Import**: show an open panel and read the settings file the person chose.
    func read(fileExtension: String) async -> ProfileFileOutcome
}

/// The real panels: `NSSavePanel` for Export, `NSOpenPanel` for Import.
///
/// Both are presented with `begin(completionHandler:)` rather than `runModal()`: a modal run
/// loop is the one thing an `async` method must not do. Their messages carry the one sentence
/// this ticket cannot leave unsaid — that an imported file is checked for internal consistency
/// now and against a keyboard when it is applied — so the truth is on the panel a person is
/// looking at, not only in the sidebar behind it.
@MainActor
final class ProfileFilePanels: ProfileFileIO {
    func write(
        _ data: Data,
        suggestedFilename: String,
        fileExtension: String
    ) async -> ProfileFileOutcome {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = "Export Profile"
        panel.prompt = "Export"
        panel.message = ProfileSectionCopy.exportPanelMessage
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }

        guard await ProfilePanels.present(panel) == .OK, let url = panel.url else { return .cancelled }

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return .failed("The Profile could not be written: \(error.localizedDescription)")
        }
        return .file(name: url.lastPathComponent, data: data)
    }

    func read(fileExtension: String) async -> ProfileFileOutcome {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Import Profile"
        panel.prompt = "Import"
        panel.message = ProfileSectionCopy.importPanelMessage
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }

        guard await ProfilePanels.present(panel) == .OK, let url = panel.url else { return .cancelled }

        do {
            return .file(name: url.lastPathComponent, data: try Data(contentsOf: url))
        } catch {
            return .failed("The file could not be read: \(error.localizedDescription)")
        }
    }
}

/// Shows a save panel as a sheet on the app's key window and suspends until it is answered —
/// no modal run loop, so the rest of the app keeps drawing.
@MainActor
private enum ProfilePanels {
    static func present(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        await withCheckedContinuation { continuation in
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                panel.beginSheetModal(for: window) { response in
                    continuation.resume(returning: response)
                }
            } else {
                panel.begin { response in
                    continuation.resume(returning: response)
                }
            }
        }
    }
}
