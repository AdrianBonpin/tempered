import Foundation

/// A decoding failure as a sentence a person can act on, in the document's own field
/// names.
///
/// `DecodingError`'s own description says things like "The data couldn't be read because
/// it is missing" and names the coding path in Swift's spelling. This says which part of
/// the file is wrong, in the file's own vocabulary — and it is shared by the two formats
/// this app owns (the keymap document and the Profiles store), because both need the same
/// sentence with a different subject.
enum JSONDecodingFailure {
    /// - Parameters:
    ///   - error: what the decoder threw.
    ///   - subject: how to name the thing that failed, e.g. `"It is not a Tempered keymap
    ///     document"`. The sentence is `"<subject>: <path> is missing."`
    static func describe(_ error: any Error, subject: String) -> String {
        /// The path to a value, in the file's own field names — ending with `last` when
        /// the failure is about a field that is absent, because `codingPath` stops at the
        /// container that should have held it.
        func path(_ context: DecodingError.Context, endingWith last: String? = nil) -> String {
            var steps = context.codingPath.map { key -> String in
                if let index = key.intValue { return "item \(index + 1)" }
                return key.stringValue
            }
            if let last { steps.append(last) }
            return steps.isEmpty ? "the file" : steps.joined(separator: " › ")
        }

        guard let error = error as? DecodingError else {
            return "\(subject): \(error.localizedDescription)"
        }
        switch error {
        case .keyNotFound(let key, let context):
            return "\(subject): \(path(context, endingWith: key.stringValue)) is missing."
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return "\(subject): \(path(context)) has a value of the wrong kind."
        case .dataCorrupted(let context):
            return "\(subject): \(path(context)) could not be read."
        @unknown default:
            return "\(subject)."
        }
    }
}
