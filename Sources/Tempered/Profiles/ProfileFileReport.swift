import Foundation

/// What one Profile file verb did, said the way the person who pressed it needs to read it.
///
/// A value, not a view: the section renders it and a test can assert it — the shape
/// `DocumentRailReport` uses for the rail's document verbs, for the same reason. Two verdicts
/// rather than three because a Profile file verb has only two endings a person can act on:
/// something happened, or nothing did **and the report names why**. A dismissal is not a
/// verdict at all (`ProfileFileModel`/`ProfilesModel` reports nothing for a cancelled panel).
struct ProfileFileReport: Equatable, Sendable {
    /// How the verb ended, for the section's colour and icon.
    enum Verdict: Equatable, Sendable {
        /// The verb landed.
        case done

        /// Nothing happened, and the report says why — a file that will not read, a version,
        /// a structural refusal, a write that failed.
        case refused
    }

    let verdict: Verdict

    /// One sentence.
    let headline: String

    /// Everything the report has to name, one line each: every structural reason, against the
    /// part of the file it is about.
    let lines: [String]
}

extension ProfileFileReport {
    /// **Import** landed: the Profile that is now in the list, and how far its check went.
    ///
    /// The second line is the ticket's honesty requirement, in the section's own words
    /// (`ProfileSectionCopy.importNote`): a settings file imported with no keyboard connected
    /// has been checked against itself, not against a keyboard. Saying it in the report as well
    /// as under the action means a person who imports a file is told, at the moment they would
    /// otherwise assume otherwise.
    static func imported(_ profile: Profile, filename: String) -> ProfileFileReport {
        ProfileFileReport(
            verdict: .done,
            headline: "Imported \"\(profile.title)\" from \(filename).",
            lines: [
                """
                \(noun(profile.document.layers.count, "layer")), \
                \(noun(profile.document.combos.count, "combo slot")), \
                \(noun(profile.document.customBehaviours.count, "runtime behaviour")) — kept by \
                Tempered, never written to a keyboard until you apply it.
                """,
                ProfileSectionCopy.importNote,
            ]
        )
    }

    /// **Import** was refused, in the file format's own words.
    ///
    /// The headline is `ProfileFileReadError.message`, which already names the case (a version,
    /// a file that will not parse); the lines are the structural reasons, one per part. Nothing
    /// was created in any of those cases.
    static func importRefused(_ error: ProfileFileReadError, filename: String) -> ProfileFileReport {
        ProfileFileReport(
            verdict: .refused,
            headline: error.message,
            lines: error.issues.map(\.summary)
        )
    }

    /// **Import** was refused by the list rather than by the file — a Profile with this
    /// identity is already there.
    static func importRefused(headline: String, detail: String) -> ProfileFileReport {
        ProfileFileReport(verdict: .refused, headline: headline, lines: [detail])
    }

    /// **Export** landed: the file a person chose, and what is in it.
    static func exported(_ profile: Profile, filename: String) -> ProfileFileReport {
        ProfileFileReport(
            verdict: .done,
            headline: "Exported \"\(profile.title)\" to \(filename).",
            lines: [
                """
                The file is the Profile itself — its name, icon, colour and origin, around the same \
                keymap document Export writes. Import reads it back into this list on any Mac, with \
                no keyboard connected.
                """
            ]
        )
    }

    /// A verb that could not run, in the user's terms.
    static func failed(headline: String, detail: String) -> ProfileFileReport {
        ProfileFileReport(verdict: .refused, headline: headline, lines: [detail])
    }

    /// "1 layer", "0 combos" — the count with its noun, without the plural bug.
    private static func noun(_ count: Int, _ singular: String) -> String {
        "\(count) \(count == 1 ? singular : singular + "s")"
    }
}
