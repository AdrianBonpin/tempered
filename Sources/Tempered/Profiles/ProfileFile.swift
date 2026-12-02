import Foundation

/// **A settings file**: the one format Profiles' Export writes and Import reads, and the
/// offline validation that stands between a file and the list.
///
/// ## One format, and a generous second
///
/// A Profile exports as its own envelope — the `Profile` bytes, envelope and payload
/// (`Profile.encoded()`), so an exported Profile round-trips back into the same Profile,
/// identity and instant included. That is the format this type writes.
///
/// Import also accepts the other file this app produces: a **bare keymap document**, what the
/// right rail's Export writes. It is the same payload without a name on it, so importing one
/// is the only sensible reading of it, and the envelope is filled in from the facts the file
/// does carry — the keyboard's name it was exported from, the default icon and colour, and
/// the moment it was imported. The two are told apart by shape (`document` or `layers`), never
/// by trying one and falling back on a parse error: a corrupt Profile must be reported as a
/// corrupt Profile, not as a corrupt document.
///
/// ## Structural validation, and what it does not claim
///
/// A file is checked against **itself** here (`KeymapArchiveStructure`): its schema version,
/// and whether it is one self-consistent keymap. Everything a keyboard has to answer — does it
/// have these layers, this behaviour kind, this chord width — is **not** guessed at here; it is
/// checked when the Profile is applied, through the same validated Import path as any other
/// Profile ([ADR 0003](../../../docs/adr/0003-profiles-stored-app-side.md)). A file that passes
/// is structurally sound and nothing more, and the copy that offers Import says so plainly
/// (`ProfileSectionCopy.importNote`). The control that reaches this type sits in a session's
/// Profiles section, so an import happens while a keyboard is connected (spec, Amendment 1);
/// that is a fact about where the button is, not about what this type reads.
///
/// ## Refusal is whole, and named
///
/// Every failure is a sentence: an unreadable file, an envelope at a version this build does
/// not read, a payload at a version it does not read, or a list of structural issues against
/// the parts they are about. Nothing is imported in any of those cases — a list holding the
/// parts of a document that parsed would be a list that lied about what the file says.
enum ProfileFile {
    /// The extension Export offers. `json` because the file *is* JSON — the same spelling the
    /// keymap document uses, since the payload is one.
    static let fileExtension = KeymapArchive.fileExtension

    /// The name the save panel suggests: the Profile's own title, then what the file is.
    ///
    /// `Travel board` exports as `Travel-board-profile.json`. The stem rules are the keymap
    /// document's (`KeymapArchiveFilenames.stem`), so a title with a `/` in it, a leading dot
    /// or a paragraph of text cannot steer the panel, and an untitled Profile falls back to
    /// `profile.json` rather than to a file called `-profile.json`.
    static func suggestedFilename(for profile: Profile) -> String {
        let stem = KeymapArchiveFilenames.stem(profile.title)
        guard !stem.isEmpty else { return "profile.\(fileExtension)" }
        return "\(stem)-profile.\(fileExtension)"
    }

    /// The Profile a settings file describes, after offline structural validation.
    ///
    /// - Parameter created: the instant recorded for a bare document, which carries none.
    ///   Injected so a test's Profile does not move with the clock.
    /// - Throws: `ProfileFileReadError` — the file is not a settings file, is at a version
    ///   this build does not read, or does not describe one keymap. Nothing is returned in
    ///   any of those cases.
    static func profile(from data: Data, created: Date = Date()) throws -> Profile {
        let shape = try shape(of: data)

        let profile: Profile
        if shape.hasDocument {
            profile = try self.profile(fromEnvelope: data, shape: shape)
        } else if shape.hasLayers {
            profile = try self.profile(fromBareDocument: data, created: created)
        } else {
            throw ProfileFileReadError.unreadableFile(
                """
                It has a schema version but is neither a Profile nor a keymap document: it has no \
                "document" and no "layers". Nothing was imported.
                """
            )
        }

        let issues = KeymapArchiveStructure.issues(in: profile.document)
        guard issues.isEmpty else {
            throw ProfileFileReadError.structurallyInvalid(issues)
        }
        return profile
    }

    // MARK: - The two shapes

    /// The file's kind, read before anything else is trusted.
    ///
    /// A version field first, then the one key that says which format it belongs to. The version
    /// itself is *not* judged here: each format refuses its own version in its own words, so a
    /// newer envelope and a newer document cannot be reported as each other.
    private static func shape(of data: Data) throws -> FileShape {
        do {
            return try JSONDecoder().decode(FileShape.self, from: data)
        } catch {
            throw ProfileFileReadError.unreadableFile(
                JSONDecodingFailure.describe(error, subject: "It is not a Tempered settings file")
            )
        }
    }

    /// The fields that say what a settings file is, and nothing else.
    private struct FileShape: Decodable {
        let schemaVersion: Int
        let hasDocument: Bool
        let hasLayers: Bool

        enum CodingKeys: String, CodingKey {
            case schemaVersion = "schema_version"
            case document
            case layers
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
            hasDocument = container.contains(.document)
            hasLayers = container.contains(.layers)
        }
    }

    // MARK: - A Profile envelope

    /// The Profile an envelope describes — the bytes `Profile.encoded()` writes.
    ///
    /// Decoded straight through `Profile`'s own `init(from:)`, which reads the envelope's
    /// version first, refuses its payload's version second, and reports which one it was
    /// (`ProfileStoreError`'s two version cases), so a file and a store cannot disagree about
    /// what a version means.
    private static func profile(fromEnvelope data: Data, shape: FileShape) throws -> Profile {
        let decoded: Profile
        do {
            decoded = try JSONDecoder().decode(Profile.self, from: data)
        } catch let error as ProfileStoreError {
            throw translated(error)
        } catch {
            throw ProfileFileReadError.unreadableFile(
                JSONDecodingFailure.describe(error, subject: "It is not a Tempered Profile")
            )
        }

        // An untitled envelope is given the one name the file can supply, because a row nobody
        // can name is a row nobody can find. Nothing else about the envelope is defaulted: its
        // identity, icon, colour and instant are the file's own, which is what makes the round
        // trip exact.
        return Profile(
            id: decoded.id,
            title: Profile.defaultTitle(requested: decoded.title, deviceName: decoded.document.device.name),
            icon: decoded.icon,
            color: decoded.color,
            originDeviceName: decoded.originDeviceName,
            created: decoded.created,
            document: decoded.document
        )
    }

    /// A store's typed refusal, in the file's terms.
    private static func translated(_ error: ProfileStoreError) -> ProfileFileReadError {
        switch error {
        case .unsupportedProfileSchemaVersion(let found):
            return .unsupportedProfileSchemaVersion(found: found)
        case .unsupportedDocumentSchemaVersion(let found):
            return .unsupportedDocumentSchemaVersion(found: found)
        case .unreadableStore(let detail), .writeFailed(let detail), .locationUnavailable(let detail):
            return .unreadableFile(detail)
        case .unsupportedSchemaVersion(let found):
            // A container version, which a settings file cannot have: the file is a Profile or
            // a document, not a store.
            return .unreadableFile(
                "It is a Profiles store (version \(found)), not one settings file."
            )
        }
    }

    // MARK: - A bare keymap document

    /// The Profile a bare document describes: the document's own payload, and an envelope
    /// defaulted from what the file says.
    ///
    /// The origin is the keyboard the document names and the title is that same name — the same
    /// two defaults `Profile.captured` gives a Profile taken from a session — so an imported
    /// document is indistinguishable from a Profile saved on that keyboard, except that it
    /// carries a fresh identity.
    private static func profile(fromBareDocument data: Data, created: Date) throws -> Profile {
        let archive: KeymapArchive
        do {
            archive = try KeymapArchive(decoding: data)
        } catch let error as KeymapArchiveError {
            switch error {
            case .unsupportedSchemaVersion(let found):
                throw ProfileFileReadError.unsupportedDocumentSchemaVersion(found: found)
            case .unreadableDocument(let detail):
                throw ProfileFileReadError.unreadableFile(detail)
            }
        }

        return Profile.captured(
            document: archive,
            deviceName: archive.device.name,
            created: created
        )
    }
}

/// Why a file is not a settings file this build will import.
///
/// The same division every format error in this app makes: the typed case is the source of
/// truth and `message` chooses the sentence a person reads. The four cases are four different
/// things to do — find another file, update Tempered, export a fresh document, or fix the
/// file — so they are not collapsed into "invalid".
enum ProfileFileReadError: Error, Equatable, Sendable {
    /// Not a settings file at all, or missing a part of one. `detail` is a whole sentence.
    case unreadableFile(String)

    /// The Profile envelope names a format version this build does not read. Refused whole: a
    /// newer envelope may hold fields this build would silently drop on the way back out.
    case unsupportedProfileSchemaVersion(found: Int)

    /// The keymap document — bare, or inside an envelope — names a format version this build
    /// does not read. Refused whole for the same reason.
    case unsupportedDocumentSchemaVersion(found: Int)

    /// The document does not describe one keymap, for the reasons given — every one of them,
    /// against the part it is about (`KeymapArchiveStructure`). Refused whole.
    case structurallyInvalid([KeymapArchiveIssue])

    /// The structural reasons behind a refusal, or `[]` when the refusal was about the file
    /// itself.
    var issues: [KeymapArchiveIssue] {
        if case .structurallyInvalid(let issues) = self { return issues }
        return []
    }

    /// What the user reads. The typed error stays the source of truth.
    var message: String {
        switch self {
        case .unreadableFile(let detail):
            "Nothing was imported. \(detail)"
        case .unsupportedProfileSchemaVersion(let found):
            """
            Nothing was imported: this file is a Profile in format version \(found), and Tempered \
            reads version \(Profile.schemaVersion). Update Tempered, or export the Profile again \
            from a build that writes a version this one reads.
            """
        case .unsupportedDocumentSchemaVersion(let found):
            """
            Nothing was imported: this file holds a keymap document in format version \(found), and \
            Tempered reads version \(KeymapArchive.schemaVersion). Update Tempered, or export a fresh \
            document from a keyboard.
            """
        case .structurallyInvalid(let issues):
            """
            Nothing was imported: \(issues.count) \(issues.count == 1 ? "part" : "parts") of this \
            file \(issues.count == 1 ? "does" : "do") not describe one keymap.
            """
        }
    }
}
