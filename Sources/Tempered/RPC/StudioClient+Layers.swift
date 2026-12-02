import SwiftProtobuf

/// The three layer writes a session makes, with types.
///
/// The keymap subsystem's layer operations are the reason runtime layer creation
/// is possible at all: a keymap declares **Reserved Layers** — layer slots with no
/// bindings — and `keymap.add_layer` claims the lowest free one. These wrappers
/// exist so tickets 12, 15 and 20 share one spelling of that envelope unpacking
/// instead of three, and they live in their own file rather than in
/// `StudioClient+Surface` so a change to the layer surface cannot collide with the
/// combos surface being written alongside it.
///
/// Each is a thin wrapper, like the ones in `StudioClient+Surface`: no
/// correlation, gating or retrying happens here. All three are **secured**
/// handlers, so a locked keyboard answers `UNLOCK_REQUIRED` and these throw
/// `.unlockRequired`; and all three report a refusal as an enum *result*, not as
/// a meta error, so the result is returned rather than thrown and the caller
/// decides what the code means.
extension StudioClient {
    /// `keymap.add_layer` — claim the lowest free Reserved Layer.
    ///
    /// The reply carries both the layer's reported index and the layer itself, so
    /// no caller has to re-read the keymap to learn what it just created.
    func addLayer() async throws -> Zmk_Keymap_AddLayerResponse {
        let reply = try await request(
            .with { $0.keymap = .with { $0.addLayer = Zmk_Keymap_AddLayerRequest() } }
        )
        guard case .keymap(let keymap) = reply.subsystem,
              case .addLayer(let result) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `keymap.remove_layer` — free a layer's slot, by **position** in the reported
    /// keymap.
    ///
    /// Position, not `layer_id`, is what this handler takes, which is why the
    /// client quotes the index it read and re-checks it before writing: a layer
    /// added or removed in between moves every index after it. Index 0 is the base
    /// layer and the firmware refuses it with `REMOVE_LAYER_ERR_INVALID_INDEX`.
    func removeLayer(at index: UInt32) async throws -> Zmk_Keymap_RemoveLayerResponse {
        let reply = try await request(
            .with { $0.keymap = .with { $0.removeLayer = .with { $0.layerIndex = index } } }
        )
        guard case .keymap(let keymap) = reply.subsystem,
              case .removeLayer(let result) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }

    /// `keymap.set_layer_props` — rename a layer, by `layer_id`.
    ///
    /// The firmware compares the name's Unicode-scalar count against
    /// `CONFIG_ZMK_KEYMAP_LAYER_NAME_MAX_LEN` and answers
    /// `SET_LAYER_PROPS_RESP_ERR_GENERIC` when it is longer. The client validates
    /// first (`LayerRenameDraft`), so an over-long name never reaches the wire;
    /// this wrapper does not silently truncate, because a caller that got it wrong
    /// should hear about it.
    func setLayerProps(id: UInt32, name: String) async throws -> Zmk_Keymap_SetLayerPropsResponse {
        let reply = try await request(
            .with {
                $0.keymap = .with {
                    $0.setLayerProps = .with {
                        $0.layerID = id
                        $0.name = name
                    }
                }
            }
        )
        guard case .keymap(let keymap) = reply.subsystem,
              case .setLayerProps(let result) = keymap.responseType
        else {
            throw StudioError.unexpectedResponse
        }
        return result
    }
}
