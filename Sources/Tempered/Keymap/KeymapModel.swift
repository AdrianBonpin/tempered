import Foundation
import Observation

/// The Keymap canvas's view model: one load, then a redraw per interaction.
///
/// The shape is what keeps the canvas responsive on a densely-layered keyboard
/// (the Temper ships seven bound layers plus four Reserved Layers): the device is
/// read **once**, in two stages — geometry and keymap first, so keys appear as
/// soon as they arrive, then the behaviour descriptions — and every later
/// interaction is local. Selecting a layer, selecting a key and zooming are all
/// synchronous state changes on values already in memory; none of them is a
/// request.
///
/// It is `@MainActor` and `@Observable` like `EditorSession`, and it never does
/// protocol work on the main thread: the `await`s below suspend this task while
/// the `StudioClient` actor does the I/O on its own executor (spec: "the UI never
/// blocks on RPC I/O").
@MainActor
@Observable
final class KeymapModel {
    /// What the canvas has to show right now.
    enum State: Equatable {
        /// The handshake with the device is in flight.
        case loading

        /// The document is in hand. It may still be missing behaviour
        /// descriptions: the canvas draws immediately and the keycap labels fill
        /// in when the metadata arrives.
        case ready(KeymapDocument)

        /// The device refused or failed one of the two reads the canvas needs.
        case failed(String)
    }

    /// The canvas's state.
    private(set) var state: State = .loading

    /// Which layer is on screen. A layer **id**, not an index: the keymap may be
    /// reordered, and an index would then point at a different layer.
    private(set) var activeLayerID: UInt32?

    /// The selected key position, if any.
    ///
    /// The canvas owns this only as far as it needs it — a click highlights a
    /// keycap, and the footer names it. The Behaviour Picker (ticket 10) is what
    /// will consume the selection to edit a binding; nothing here assumes it.
    private(set) var selectedKey: Int?

    /// A canvas's model starts loading nothing: the view's `.task` hands it the
    /// session's client. `nonisolated` so the view can own it as `@State`, whose
    /// initial value is evaluated outside the main actor.
    nonisolated init() {}

    /// The document, when there is one.
    var document: KeymapDocument? {
        if case .ready(let document) = state { document } else { nil }
    }

    /// The layer on screen, when there is one.
    var activeLayer: KeymapLayer? {
        guard let document, let activeLayerID else { return nil }
        return document.layer(id: activeLayerID)
    }

    /// The selected keycap's label, for the footer.
    var selectedKeySummary: String? {
        guard let document, let layer = activeLayer, let selectedKey else { return nil }
        return document.label(forKey: selectedKey, in: layer).accessibility
    }

    /// Loads everything the canvas draws.
    ///
    /// Called when the route appears, and not again until it is re-entered: a
    /// layer change is a redraw, not a reload.
    func load(using client: StudioClient) async {
        state = .loading
        selectedKey = nil

        do {
            let document = try await KeymapLoader.loadKeymap(using: client)
            adopt(document)

            // The slow half, in the same task: the canvas is already on screen,
            // and a device that never answers this leaves readable `#id` labels
            // rather than an empty canvas.
            let behaviours = await KeymapLoader.describeBehaviours(using: client)
            if case .ready(let current) = state {
                state = .ready(current.replacingBehaviours(behaviours))
            }
        } catch {
            state = .failed(EditorSession.describe(error))
        }
    }

    /// Shows `layerID`, redrawing from the document already in hand.
    ///
    /// Synchronous on purpose: the whole point of loading once is that this
    /// cannot become a request. An id the keymap does not have is ignored rather
    /// than selected into a blank canvas.
    func select(layerID: UInt32) {
        guard let document, document.layer(id: layerID) != nil else { return }
        activeLayerID = layerID
    }

    /// Selects a keycap, or clears the selection with `nil`.
    func select(key position: Int?) {
        guard let position else {
            selectedKey = nil
            return
        }
        guard let layer = activeLayer, position >= 0, position < layer.bindings.count else { return }
        selectedKey = position
    }

    /// Keeps the selection legal after the document is replaced.
    private func adopt(_ document: KeymapDocument) {
        state = .ready(document)

        // A reload keeps the layer on screen when the keyboard still has it
        // (the same session, freshly read), and otherwise lands on the first
        // layer — which is the base layer, the one every keymap has.
        if let activeLayerID, document.layer(id: activeLayerID) != nil {
            return
        }
        activeLayerID = document.layers.first?.id
    }
}
