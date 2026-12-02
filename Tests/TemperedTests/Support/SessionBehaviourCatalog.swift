@testable import Tempered

/// The session's half of a route load, for a test that drives a route model directly.
///
/// `EditorSession` reads the keyboard's behaviour metadata once, as the last step of its
/// connect sequence, and publishes it (`behaviourCatalog`); a route is **handed** that
/// catalogue (`KeymapModel.load(using:profile:behaviours:)`,
/// `CombosModel.load(using:behaviours:)`) rather than fetching a second copy, and applies
/// it when it arrives late (`applyBehaviours(_:)`). A test has no session, so it plays
/// the session's part: one `list_all_behaviors` round, exactly what the handshake does.
///
/// Named for the session on purpose. A test that spells this out at the call site is
/// saying "this is the catalogue the session would have read", not "the model reads it".
extension StudioClient {
    func sessionBehaviourCatalog() async throws -> BehaviourCatalog {
        try await KeymapLoader.loadBehaviourCatalog(using: self)
    }
}
