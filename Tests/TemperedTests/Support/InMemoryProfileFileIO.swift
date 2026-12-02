import Foundation
@testable import Tempered

/// A Profile file's save and open panels, as a recorder: no window, no `NSSavePanel`, no
/// filesystem.
///
/// The suite's rule is that nothing in `Tests/` reaches the filesystem, and a native panel is
/// worse than a filesystem — an XCTest that opened one would sit on it, holding the
/// machine-wide test lock, until a person clicked. So the flow above the panel is driven
/// through this double: `ProfilesModel` hands it bytes and a suggested name, and it answers
/// with what a panel would have produced. What is *not* covered, and is not pretended to be,
/// is a click on a system panel — the same honest gap `ArchiveFilePanels` documents for the
/// rail.
@MainActor
final class InMemoryProfileFileIO: ProfileFileIO {
    /// One `write` the model asked the panel for, in order — whether or not the panel wrote
    /// anything. A dismissal is recorded here too: the model asked, the panel answered nothing,
    /// and the list is what proves no file landed.
    struct Write: Equatable {
        let data: Data
        let suggestedFilename: String
        let fileExtension: String
    }

    /// What the next `read` answers. `.cancelled` by default, which is what a person who
    /// dismisses the panel produces.
    var readOutcome: ProfileFileOutcome = .cancelled

    /// When false, every write fails — the disk-full path.
    var shouldWrite = true

    /// When true, the save panel is dismissed instead of writing — the "person cancelled" path.
    var cancelsWrites = false

    private(set) var writes: [Write] = []

    private(set) var readCount = 0

    init(readOutcome: ProfileFileOutcome = .cancelled) {
        self.readOutcome = readOutcome
    }

    /// What the person "chose" to import.
    func choose(_ name: String, _ data: Data) {
        readOutcome = .file(name: name, data: data)
    }

    // MARK: - ProfileFileIO

    func write(
        _ data: Data,
        suggestedFilename: String,
        fileExtension: String
    ) async -> ProfileFileOutcome {
        writes.append(Write(data: data, suggestedFilename: suggestedFilename, fileExtension: fileExtension))
        guard !cancelsWrites else { return .cancelled }
        guard shouldWrite else {
            return .failed("The Profile could not be written: the disk is full.")
        }
        return .file(name: suggestedFilename, data: data)
    }

    func read(fileExtension: String) async -> ProfileFileOutcome {
        readCount += 1
        return readOutcome
    }
}
