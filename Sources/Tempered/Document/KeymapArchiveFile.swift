import AppKit
import Foundation
import UniformTypeIdentifiers

/// Where a document goes and where one comes from: the name Export suggests, and the
/// two native panels behind the right rail's verbs.
///
/// ## What this type is not
///
/// It does not decide *what* a document is. `KeymapArchive` owns the bytes and
/// `KeymapArchiveTransfer` owns the conversation with the keyboard; both are called by
/// `DocumentRailModel`, which is the only caller of anything here. This file is the
/// last few centimetres — a name, a save panel, an open panel — and nothing else.
///
/// ## Why the panels are behind a protocol
///
/// A save panel is not a thing a unit test may drive (and an XCTest that tried would
/// hang the machine-wide test lock until a human clicked it). `KeymapArchiveFileIO` is
/// the seam: the rail's flow — read the keyboard, encode, put it where the person said,
/// report what happened — is tested against a fake that answers with bytes, and
/// `ArchiveFilePanels` is the AppKit half a person actually sees. The UI suite does not
/// pretend to drive a native panel either; it asserts the verbs are on screen.
enum KeymapArchiveFilenames {
    /// The name the save panel suggests: the keyboard's own name, then the document's
    /// kind.
    ///
    /// `RanTemper` exports as `RanTemper-keymap.json`. A keyboard that reported no name
    /// exports as `keymap.json` rather than as a file called `-keymap.json`, and a name
    /// that would steer the panel somewhere else (a `/`, a leading dot) cannot: see
    /// `stem(_:)`.
    static func suggested(deviceName: String, fileExtension: String = KeymapArchive.fileExtension) -> String {
        let stem = stem(deviceName)
        let ext = fileExtension.isEmpty ? KeymapArchive.fileExtension : fileExtension
        guard !stem.isEmpty else { return "keymap.\(ext)" }
        return "\(stem)-keymap.\(ext)"
    }

    /// A device name reduced to something safe to put in a file name.
    ///
    /// The rules are the ones a Finder user would expect, written down so the filename
    /// is a pure function of the name the keyboard reported:
    ///
    /// - path separators, the characters a file name may not carry (and control
    ///   characters) become `-`, so a name can never name a directory;
    /// - whitespace runs become `-`, and repeated `-` collapse, so `My  Board` is
    ///   `My-Board`;
    /// - leading and trailing `.`/`-`/whitespace are dropped, because a leading dot
    ///   hides the file and a trailing dot is awkward for other systems;
    /// - the result is capped at 60 characters, so a keyboard that announces a
    ///   paragraph still produces a name a panel can show in full.
    ///
    /// Empty after all that (no name, whitespace only, `"..."`) is the empty string, and
    /// the caller falls back to `keymap`.
    static func stem(_ deviceName: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        var name = ""
        for scalar in deviceName.unicodeScalars {
            if scalar.isASCII && forbidden.contains(scalar) {
                name.unicodeScalars.append("-")
            } else {
                name.unicodeScalars.append(scalar)
            }
        }

        var collapsed = ""
        var lastWasSeparator = false
        for character in name {
            let isSeparator = character.isWhitespace || character == "-"
            if isSeparator {
                if !lastWasSeparator { collapsed.append("-") }
            } else {
                collapsed.append(character)
            }
            lastWasSeparator = isSeparator
        }

        let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return String(trimmed.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
    }
}

/// What one trip through a native panel produced.
///
/// `cancelled` is deliberately its own case rather than a failure: a person who
/// dismisses the panel did not fail at anything, and the rail says nothing about it.
enum KeymapArchiveFileOutcome: Equatable, Sendable {
    /// The transfer landed. `name` is the file's last path component, for the report —
    /// never the whole path, which would put a person's home folder in a screenshot.
    case file(name: String, data: Data)

    /// The panel was dismissed. Nothing was written and nothing was read.
    case cancelled

    /// The panel or the write failed, in the user's terms.
    case failed(String)
}

/// The two native panels, as the rail sees them.
///
/// `@MainActor` because both implementations are AppKit panels; the methods are `async`
/// so no panel blocks the main thread while it is up.
@MainActor
protocol KeymapArchiveFileIO {
    /// **Export**: show a save panel suggesting `suggestedFilename`, and write `data`
    /// there.
    ///
    /// - Returns: `.file` with the bytes it wrote (so the report can name the file),
    ///   `.cancelled` when the panel was dismissed, `.failed` when the write itself
    ///   failed.
    func write(
        _ data: Data,
        suggestedFilename: String,
        fileExtension: String
    ) async -> KeymapArchiveFileOutcome

    /// **Import**: show an open panel and read the document the person chose.
    ///
    /// - Returns: `.file` with the file's name and bytes, `.cancelled` when the panel
    ///   was dismissed, `.failed` when the file could not be read.
    func read(fileExtension: String) async -> KeymapArchiveFileOutcome
}

/// The real panels: `NSSavePanel` for Export, `NSOpenPanel` for Import.
///
/// Both are presented with `begin(completionHandler:)` rather than `runModal()`: a
/// modal run loop is the one thing an `async` method must not do, and a sheet that is
/// up while the keyboard is being read is exactly the shape this app is written
/// against (spec: "the UI never blocks on RPC I/O; in-flight writes are visibly in
/// flight"). Export reads the keyboard **before** the panel is shown, so the document
/// is in hand when the person picks a place for it.
@MainActor
final class ArchiveFilePanels: KeymapArchiveFileIO {
    func write(
        _ data: Data,
        suggestedFilename: String,
        fileExtension: String
    ) async -> KeymapArchiveFileOutcome {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = "Export Keymap Document"
        panel.prompt = "Export"
        panel.message = "The whole editable state of this keyboard — keymap, combos and runtime behaviours — as one JSON document."
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }

        guard await Self.present(panel) == .OK, let url = panel.url else { return .cancelled }

        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return .failed("The document could not be written: \(error.localizedDescription)")
        }
        return .file(name: url.lastPathComponent, data: data)
    }

    func read(fileExtension: String) async -> KeymapArchiveFileOutcome {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Import Keymap Document"
        panel.prompt = "Import"
        panel.message = "A document exported from Tempered. It is checked against this keyboard before anything is written."
        if let type = UTType(filenameExtension: fileExtension) {
            panel.allowedContentTypes = [type]
        }

        guard await Self.present(panel) == .OK, let url = panel.url else { return .cancelled }

        do {
            return .file(name: url.lastPathComponent, data: try Data(contentsOf: url))
        } catch {
            return .failed("The document could not be read: \(error.localizedDescription)")
        }
    }

    /// Shows `panel` as a sheet on the app's key window and suspends until it is
    /// answered — no modal run loop, so the rest of the app keeps drawing.
    private static func present(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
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
