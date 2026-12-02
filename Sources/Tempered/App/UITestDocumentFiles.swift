import Foundation

/// Which `KeymapArchiveFileIO` the rail uses: the native panels, or — only when a
/// UI test asked for one by name — a directory standing in for the panel.
///
/// ## Why the rail needs a seam at all
///
/// The last few centimetres of Export and Import are an `NSSavePanel` and an
/// `NSOpenPanel`. Since macOS 10.15 those are drawn by an out-of-process service
/// (`com.apple.appkit.xpc.openAndSavePanelService`), so their buttons are not in
/// the app's accessibility tree: an XCUITest cannot click Save, and a test that
/// opened a panel anyway would sit on it — holding the machine-wide test lock —
/// until a person clicked it. `RightRailUITests` therefore asserted only that the
/// two verbs are on screen, and the round trip itself was proven below the panel
/// (`KeymapArchiveImportTests`). That left one thing nobody had run end to end:
/// the rail's own buttons, over a live session, doing a round trip.
///
/// `--ui-test-document-directory <path>` closes exactly that gap and nothing else.
/// It replaces the panel, keeps the document, and changes no other line of the
/// flow: `DocumentRailModel` still reads the keyboard, still encodes
/// `KeymapArchive`, still validates the file back through
/// `KeymapArchiveTransfer.prepare`, and still reports in `KeymapArchiveOutcome`'s
/// own words. What is *not* covered, and is not pretended to be, is a click on a
/// system panel — the app-side of a panel is `ArchiveFilePanels`, which this type
/// does not touch.
///
/// ## Inertness, and how it is proven
///
/// The argument alone does nothing: `resolved` honours it only when the *same*
/// launch also asked for Demo Mode (`UITestLaunch.demoOption`), so an ordinary
/// launch, a real session, and a mistyped persona all get `ArchiveFilePanels`.
/// `UITestLaunchTests` pins the parser and each of those combinations, and
/// `AppShellUITests` keeps asserting that a plain launch is the connect screen.
@MainActor
enum KeymapArchiveFiles {
    /// The file IO the rail should use for this launch.
    ///
    /// - Parameter arguments: the process's arguments, injectable so the decision
    ///   can be tested without relaunching the app.
    static func resolved(
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> any KeymapArchiveFileIO {
        // Both arguments or neither: Demo Mode is what the suite always asks for,
        // and demanding it here means the directory can never be reached from a
        // session a person started.
        guard UITestLaunch.demoOption(arguments: arguments) != nil,
              let directory = UITestLaunch.documentDirectory(arguments: arguments)
        else { return ArchiveFilePanels() }

        return UITestDocumentFiles(directory: URL(fileURLWithPath: directory, isDirectory: true))
    }
}

/// Export and Import, with a directory where the native panel would be.
///
/// `write` puts the document where the save panel would have put it, under the
/// name the panel would have suggested, and `read` hands back the most recently
/// written document in the directory. It is a `FileManager` and `Data` and
/// nothing else — no panel, no dialog, no state: the flow above it cannot tell
/// the difference, which is what makes it a seam rather than a second path.
///
/// Only `KeymapArchiveFiles.resolved` constructs this type, and only for a launch
/// that asked for it by name, with Demo Mode.
@MainActor
final class UITestDocumentFiles: KeymapArchiveFileIO {
    /// The directory Export writes into and Import reads from. Exposed so a unit
    /// test can assert which directory a launch resolved to without touching the
    /// filesystem (the test bundle may not: `scripts/lint.sh`).
    let directory: URL

    private let manager = FileManager.default

    init(directory: URL) {
        self.directory = directory
    }

    func write(
        _ data: Data,
        suggestedFilename: String,
        fileExtension: String
    ) async -> KeymapArchiveFileOutcome {
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(suggestedFilename), options: .atomic)
            return .file(name: suggestedFilename, data: data)
        } catch {
            return .failed("The document could not be written: \(error.localizedDescription)")
        }
    }

    func read(fileExtension: String) async -> KeymapArchiveFileOutcome {
        let documents: [URL]

        do {
            documents = try manager
                .contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )
                .filter { $0.pathExtension == fileExtension }
        } catch {
            return .failed("There is no document to import: \(directory.lastPathComponent) could not be read.")
        }

        // Newest first, name as the tiebreak: the test exports under one stable name
        // (the keyboard's own), so a re-export overwrites and this stays unambiguous.
        // The date is only here so a directory holding two documents has an answer
        // rather than an accident.
        guard let newest = documents.max(by: Self.isOlder) else {
            return .failed("There is no document to import in \(directory.lastPathComponent).")
        }

        do {
            return .file(name: newest.lastPathComponent, data: try Data(contentsOf: newest))
        } catch {
            return .failed("The document could not be read: \(error.localizedDescription)")
        }
    }

    private static func isOlder(_ lhs: URL, than rhs: URL) -> Bool {
        let left = modificationDate(of: lhs)
        let right = modificationDate(of: rhs)
        if left != right { return left < right }
        return lhs.lastPathComponent < rhs.lastPathComponent
    }

    private static func modificationDate(of url: URL) -> Date {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return values?.contentModificationDate ?? .distantPast
    }
}
