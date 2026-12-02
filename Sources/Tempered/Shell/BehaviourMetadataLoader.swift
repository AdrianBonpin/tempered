import Foundation
import Observation

/// The keyboard's **behaviour metadata**, as one session read it: the catalogue
/// itself, why it is absent or incomplete, and the generation a route applies the
/// late arrival on.
///
/// ## Why a collaborator rather than three properties on the session
///
/// The catalogue is read **once per session** and has one reader-shaped job, so it
/// gets one owner. The three published facts travel together — a successful read
/// sets the catalogue and clears the failure, a refused one does the opposite, and
/// both move the generation — and keeping them in one object makes it impossible to
/// publish two of the three. `EditorSession` still *exposes* them
/// (`EditorSession+BehaviourMetadata.swift`), because they are what the canvas, the
/// Behaviour Picker and the Combos form read; only the bookkeeping moved.
///
/// ## The asymmetry that makes the read happen twice
///
/// Two requests per behaviour (`list_all_behaviors`, then one
/// `get_behavior_details` each; the protocol has no batch form), so this is the one
/// handshake step proportional to the device. And the two halves are gated
/// **differently**:
///
/// - `list_all_behaviors` is one of exactly **three unsecured** tags
///   (`SyntheticDeviceState.isSecured`, read from `app/src/studio/rpc.c`), so a locked
///   keyboard answers it;
/// - `get_behavior_details` is **secured**, so a locked keyboard refuses it — every
///   time, for every behaviour.
///
/// A locked session therefore reads a full list and not one description, and
/// `KeymapLoader.loadBehaviourCatalog` reports that all-refused catalogue as the
/// lock's own refusal rather than as an empty success. That is what puts a sentence
/// beside the `#id` labels, and what makes the post-unlock re-read fire at all
/// (`EditorSession.applyLockState` only re-reads when `failure` is set).
@MainActor
@Observable
final class BehaviourMetadataLoader {
    /// The catalogue this session read: every behaviour the keyboard described, with
    /// the parameter schemas the Behaviour Picker's editors are generated from.
    ///
    /// `nil` until the read lands, and after a session ends: a route that asks before
    /// then draws `#id` labels, which is the same degradation a keyboard that
    /// describes nothing gets.
    private(set) var catalog: BehaviourCatalog?

    /// Why the catalogue is absent or incomplete, when the keyboard would not
    /// describe its behaviours.
    ///
    /// Typed and published rather than swallowed, because an empty catalogue has no
    /// other symptom: every keycap keeps saying `#id` and the Behaviour Picker lists
    /// nothing, which reads as a keyboard with no behaviours instead of as a read
    /// that did not land (`KeymapRouteView` says so beside the labels). Cleared by
    /// the read that succeeds.
    private(set) var failure: StudioError?

    /// Moves once per read — the "the catalogue changed" fact a route applies the
    /// late arrival on.
    ///
    /// Separate from the session's `documentGeneration` on purpose: that one means
    /// "the document on screen is not the keyboard's state" and re-reads the keymap,
    /// which is exactly the wait this must not impose on the canvas. A route keys a
    /// second `.task` on this one and only applies the metadata.
    private(set) var generation = 0

    /// Nothing is known about the keyboard until a read lands.
    nonisolated init() {}

    /// What one read of the keyboard's behaviour metadata produced.
    typealias Read = Result<BehaviourCatalog, StudioError>

    /// Reads every behaviour the keyboard lists and describes, without publishing
    /// anything.
    ///
    /// The caller publishes it, and the split is deliberate: a read can outlive the
    /// session that started it (a link that dies mid-read), and the answer must not
    /// be written onto a session that is no longer there. Keeping the `await` here
    /// and the commit with the caller is what makes that check possible in one line.
    ///
    /// A refusal is reported, never dropped; the next successful read clears it.
    static func read(using client: StudioClient) async -> Read {
        do {
            return .success(try await KeymapLoader.loadBehaviourCatalog(using: client))
        } catch let error as StudioError {
            return .failure(error)
        } catch {
            // The loader only throws what the client threw, and the client only throws
            // `StudioError`; anything else is a bug and still not a silent empty catalogue.
            return .failure(.unexpectedResponse)
        }
    }

    /// Publishes one read: the catalogue or the failure that explains its absence,
    /// and one move of the generation either way.
    func apply(_ read: Read) {
        switch read {
        case .success(let catalog):
            self.catalog = catalog
            failure = nil
        case .failure(let error):
            failure = error
        }
        generation += 1
    }

    /// Forgets everything, for a session that is over: the metadata described the
    /// keyboard that session was talking to, and a later session is a different
    /// keyboard with a different behaviour table.
    func reset() {
        catalog = nil
        failure = nil
    }
}
