import Foundation

/// The arithmetic the Keymap canvas is drawn from, with no SwiftUI in sight.
///
/// Geometry is the part of this ticket that is easy to get *almost* right — a
/// keycap a degree off, or a rotated key turned about its own centre instead of
/// the origin the firmware declared — so it lives here as plain values with
/// plain functions, and `KeyGeometryTests` pins the numbers. The views read
/// these values and do nothing but paint them; `KeymapCanvasView` never does
/// geometry of its own, which is what keeps "what you see" and "what the
/// keyboard said" the same thing.
///
/// ## Units
///
/// Everything arrives from the device in **centi-units** and **centi-degrees**,
/// exactly as the wire carries it and as the firmware's devicetree declares it:
/// `x: 893` is 8.93 key units, `r: 1500` is 15°. Nothing here rounds, and
/// nothing here converts to points — points are the viewport's business, so the
/// layout itself is resolution-independent.
///
/// ## Rotation
///
/// A key with `r ≠ 0` rotates about its **declared** `(rx, ry)` origin. That
/// origin is an absolute point in the layout's coordinate space, not an offset
/// from the key: the firmware writes it that way, and a client that rotated
/// about the key's centre instead would silently misplace every key whose
/// declared origin is not its centre. (On the Temper's own thumb fan the two
/// coincide — its `rx`/`ry` happen to be the centre of each rotated key — so
/// the distinction is pinned in `KeyGeometryTests` by a key whose origin is
/// deliberately *not* its centre.)
///
/// The coordinate space is the wire's: x grows right, y grows **down**. With y
/// growing downward the ordinary rotation matrix turns a positive angle
/// clockwise on screen — the direction that fans the Temper's left thumb keys
/// down and to the left.
enum KeyGeometry {
    /// Centi-units per key unit. `100` on the wire is one 1u keycap.
    static let centiUnitsPerKeyUnit: Double = 100

    /// Centi-degrees per degree. `1500` on the wire is 15°.
    static let centiDegreesPerDegree: Double = 100

    /// One wire coordinate, in key units.
    static func keyUnits(_ centiUnits: Int32) -> Double {
        Double(centiUnits) / centiUnitsPerKeyUnit
    }

    /// One wire angle, in degrees.
    static func degrees(_ centiDegrees: Int32) -> Double {
        Double(centiDegrees) / centiDegreesPerDegree
    }

    /// `point` rotated `degrees` about `origin`, in the wire's y-down space.
    static func rotate(_ point: CGPoint, about origin: CGPoint, degrees: Double) -> CGPoint {
        let radians = degrees * Double.pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        return CGPoint(
            x: origin.x + dx * cosine - dy * sine,
            y: origin.y + dx * sine + dy * cosine
        )
    }
}

/// One key's declared geometry, in the wire's own units.
///
/// A value type of the seven fields `zmk.keymap.KeyPhysicalAttrs` carries, so
/// the geometry can be tested with hand-written numbers and does not depend on
/// the protobuf runtime. `KeyPhysicalAttributes.init(_:)` (the protocol
/// mapping) lives in `KeymapDocument.swift`, next to the rest of the wire
/// decoding.
struct KeyPhysicalAttributes: Equatable, Sendable {
    /// Centi-units. `100` is one key unit wide.
    var width: Int32

    /// Centi-units.
    var height: Int32

    /// The key's left edge, in centi-units from the layout's origin.
    var x: Int32

    /// The key's top edge, in centi-units from the layout's origin.
    var y: Int32

    /// Centi-degrees. `0` means no rotation.
    var r: Int32

    /// The rotation origin's x, in centi-units — an absolute layout coordinate,
    /// not an offset from the key.
    var rx: Int32

    /// The rotation origin's y, in centi-units.
    var ry: Int32

    /// Whether the firmware gave this key an angle. The four thumb keys of the
    /// Temper do; every other key does not.
    var isRotated: Bool { r != 0 }
}

/// Where one keycap lands in key units — the whole of what the canvas paints.
///
/// `rect` is the key as declared (unrotated); `corners` is that rectangle after
/// its rotation, in draw order (top-left, top-right, bottom-right, bottom-left
/// of the *unrotated* rect), so a caller can fill or hit-test the turned shape
/// without re-deriving the transform. `rotationAnchor` is the same pivot
/// expressed the way a SwiftUI `.rotationEffect(_:anchor:)` wants it, which is
/// how the view rotates the keycap about the declared origin rather than about
/// its centre.
struct KeycapGeometry: Equatable, Sendable, Identifiable {
    /// The key's position index in the Physical Layout, which is also its
    /// index in every layer's `bindings`.
    let position: Int

    /// The declared rectangle, in key units, before rotation.
    let rect: CGRect

    /// The declared rotation, in degrees. Zero for most keys.
    let rotationDegrees: Double

    /// The declared rotation origin, in key units — absolute layout
    /// coordinates, as the firmware wrote them.
    let rotationOrigin: CGPoint

    /// The rotation origin as a fraction of the key's own rect, which is what
    /// `rotationEffect(_:anchor:)` takes. `(0.5, 0.5)` means "the key's centre".
    let rotationAnchor: RotationAnchor

    /// The four corners after rotation, in key units, in the layout's own
    /// coordinate space.
    let corners: [CGPoint]

    var id: Int { position }

    /// The axis-aligned box the turned keycap occupies. The union of these is
    /// the layout's content bounds.
    var bounds: CGRect {
        guard let first = corners.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for corner in corners.dropFirst() {
            minX = min(minX, corner.x)
            maxX = max(maxX, corner.x)
            minY = min(minY, corner.y)
            maxY = max(maxY, corner.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// A pivot expressed as a fraction of a frame, so no SwiftUI type is needed to
/// carry it out of the pure layer.
struct RotationAnchor: Equatable, Sendable {
    let x: Double
    let y: Double

    /// The key's own centre.
    static let centre = RotationAnchor(x: 0.5, y: 0.5)
}

/// The layout as the canvas draws it: one geometry per key position, plus the
/// box they all occupy.
struct KeymapGeometry: Equatable, Sendable {
    /// One entry per key position, in the Physical Layout's order — so
    /// `keycaps[position]` is the key every layer's `bindings[position]`
    /// belongs to.
    let keycaps: [KeycapGeometry]

    /// The union of every keycap's `bounds`, in key units.
    let contentBounds: CGRect

    /// Empty layout: what a device that reported no keys produces.
    static let empty = KeymapGeometry(keycaps: [])

    /// Builds the layout from the wire's key attributes.
    init(keys: [KeyPhysicalAttributes]) {
        self.init(keycaps: keys.enumerated().map { position, attributes in
            Self.keycap(attributes, at: position)
        })
    }

    init(keycaps: [KeycapGeometry]) {
        self.keycaps = keycaps
        self.contentBounds = Self.union(of: keycaps.map(\.bounds))
    }

    /// One key's geometry.
    ///
    /// The four corners of the declared rect, each rotated about the declared
    /// `(rx, ry)`. An unrotated key is the identity transform — the same code
    /// path, so a key is never special-cased into a different placement.
    static func keycap(_ attributes: KeyPhysicalAttributes, at position: Int) -> KeycapGeometry {
        let rect = CGRect(
            x: KeyGeometry.keyUnits(attributes.x),
            y: KeyGeometry.keyUnits(attributes.y),
            width: KeyGeometry.keyUnits(attributes.width),
            height: KeyGeometry.keyUnits(attributes.height)
        )
        let origin = CGPoint(
            x: KeyGeometry.keyUnits(attributes.rx),
            y: KeyGeometry.keyUnits(attributes.ry)
        )
        let degrees = KeyGeometry.degrees(attributes.r)

        let unrotated = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ]
        let corners = unrotated.map {
            KeyGeometry.rotate($0, about: origin, degrees: degrees)
        }

        // The same pivot, as a fraction of the key's own rect. A key with no
        // width or height cannot carry a fraction, so it degrades to its centre
        // (and `rotationEffect` about the centre of a zero-size frame is the
        // identity anyway).
        let anchor: RotationAnchor =
            rect.width > 0 && rect.height > 0
            ? RotationAnchor(
                x: (origin.x - rect.minX) / rect.width,
                y: (origin.y - rect.minY) / rect.height
            )
            : .centre

        return KeycapGeometry(
            position: position,
            rect: rect,
            rotationDegrees: degrees,
            rotationOrigin: origin,
            rotationAnchor: anchor,
            corners: corners
        )
    }

    private static func union(of rects: [CGRect]) -> CGRect {
        guard var result = rects.first else { return .zero }
        for rect in rects.dropFirst() {
            result = result.union(rect)
        }
        return result
    }
}

/// The rendering inset that makes neighbouring keycaps read as two keys rather
/// than one continuous tile.
///
/// **The Physical Layout stays firmware-authoritative** (spec: "Keycap spacing is a
/// rendering inset; nobody 'fixes' the firmware's geometry to add gaps"). So the gap
/// is not in `KeycapGeometry` at all: the declared rect, its corners and the content
/// box are exactly what `temper.dtsi` said, and the pull-in happens once, in points,
/// where the canvas is painted. `KeymapViewport.drawing(of:)` is that one place.
///
/// The size is **proportionate**, not a constant: a fixed 2 pt would be most of a
/// zoomed-out key and invisible on a zoomed-in one. It is a fraction of the keycap's
/// own shorter side, with a floor in points so that at the fit scale of a small
/// window two keys still read as two.
enum KeycapSpacing {
    /// How far each edge of a keycap is pulled in, as a fraction of its shorter side.
    ///
    /// 3.5% per side is a 7% gap between neighbours — visible at a glance, and still
    /// small enough that a keycap's drawn area is the key the layout declared.
    static let proportion: Double = 0.035

    /// The smallest pull-in, in points: the gap below which a canvas stops reading as
    /// keys.
    static let minimumPoints: Double = 0.75

    /// The pull-in for one keycap, in points.
    ///
    /// Clamped to half the shorter side so a key too small to inset is drawn as a
    /// zero-size frame rather than an inverted one — a negative width would drop the
    /// key from the canvas instead of shrinking it.
    static func inset(forKeycapOfSize size: CGSize) -> Double {
        let shorter = min(abs(size.width), abs(size.height))
        guard shorter > 0 else { return 0 }
        let wanted = max(shorter * proportion, minimumPoints)
        let ceiling = max(0, shorter / 2 - 0.01)
        return min(wanted, ceiling)
    }
}

/// One keycap as the canvas draws it: the declared rect pulled in by
/// `KeycapSpacing`, with the declared rotation pivot re-expressed as a fraction of
/// that drawn rect.
///
/// The pivot is the reason this is a value rather than two calls at the call site. A
/// rotation anchor is a *fraction of the frame being rotated*, and the frame is now
/// smaller than the declared one, so the fraction that keeps a thumb key turning
/// about its declared `(rx, ry)` is no longer `KeycapGeometry.rotationAnchor`. It is
/// recomputed here, in points, from the declared pivot's position — which is exact at
/// every zoom, because viewport and inset both scale linearly.
struct KeycapDrawing: Equatable, Sendable {
    /// The key's position index in the Physical Layout.
    let position: Int

    /// The rect to draw and to hit-test, in canvas points.
    let rect: CGRect

    /// The declared rotation, in degrees. Unchanged by the inset.
    let rotationDegrees: Double

    /// The declared pivot, as a fraction of `rect`.
    let rotationAnchor: RotationAnchor

    /// How far each edge was pulled in, in points — kept so a test (and a
    /// screenshot's reviewer) can say the gap is the one `KeycapSpacing` decided.
    let inset: Double
}

/// Maps key-unit coordinates onto canvas points with **one uniform scale and one
/// translation**.
///
/// That is the whole anti-drift argument: every keycap is placed by the same
/// affine transform, so zooming changes the scale and nothing else, and two keys
/// that were 1.06 units apart stay exactly `1.06 × scale` points apart. A
/// per-key round-to-pixel or a per-key offset would break that, which is why the
/// transform is computed once here rather than per key.
///
/// Fitting is a pure function of (content bounds, available size, padding,
/// zoom), so the canvas reflows to any window size by being handed a new size —
/// no stored scale to go stale.
struct KeymapViewport: Equatable, Sendable {
    /// Points per key unit.
    let scale: Double

    /// Where key-unit `(0, 0)` lands, in points.
    let translation: CGPoint

    /// The transform a fit produced, before any zoom was applied.
    let fittedScale: Double

    /// A key-unit point, in canvas points.
    func point(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: point.x * scale + translation.x,
            y: point.y * scale + translation.y
        )
    }

    /// A key-unit size, in canvas points.
    func size(_ size: CGSize) -> CGSize {
        CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// A key-unit rect, in canvas points.
    func rect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX * scale + translation.x,
            y: rect.minY * scale + translation.y,
            width: rect.width * scale,
            height: rect.height * scale
        )
    }

    /// One keycap as the canvas paints it: the declared rect in points, pulled in by
    /// the rendering inset, and the declared pivot turned into an anchor for the
    /// smaller frame.
    ///
    /// Nothing about the keycap's *declared* geometry changes here — `keycap.rect`,
    /// its corners and the layout's content box are the firmware's, untouched. Only
    /// what is drawn moves inwards, which is what keeps the bundled layout honest.
    func drawing(of keycap: KeycapGeometry) -> KeycapDrawing {
        let declared = rect(keycap.rect)
        let inset = KeycapSpacing.inset(forKeycapOfSize: declared.size)
        let drawn = declared.insetBy(dx: inset, dy: inset)
        let pivot = point(keycap.rotationOrigin)
        let anchor =
            drawn.width > 0 && drawn.height > 0
            ? RotationAnchor(
                x: (pivot.x - drawn.minX) / drawn.width,
                y: (pivot.y - drawn.minY) / drawn.height
            )
            : keycap.rotationAnchor

        return KeycapDrawing(
            position: keycap.position,
            rect: drawn,
            rotationDegrees: keycap.rotationDegrees,
            rotationAnchor: anchor,
            inset: inset
        )
    }

    /// A viewport that fits `content` inside `size` — centred, with `padding`
    /// points of breathing room — scaled by `zoom`.
    ///
    /// `zoom` is clamped by `KeymapZoom`, and a degenerate content box (a device
    /// that reported no keys, or a zero-size window) yields a scale of 1 rather
    /// than a `NaN`, so nothing downstream can be handed a broken transform.
    static func fit(
        content: CGRect,
        in size: CGSize,
        padding: Double,
        zoom: Double
    ) -> KeymapViewport {
        let zoom = KeymapZoom.clamped(zoom)
        let availableWidth = max(size.width - 2 * padding, 1)
        let availableHeight = max(size.height - 2 * padding, 1)
        let contentWidth = content.width > 0 ? content.width : 1
        let contentHeight = content.height > 0 ? content.height : 1

        let fittedScale = min(availableWidth / contentWidth, availableHeight / contentHeight)
        let scale = fittedScale * zoom

        let scaledWidth = contentWidth * scale
        let scaledHeight = contentHeight * scale
        let translation = CGPoint(
            x: (size.width - scaledWidth) / 2 - content.minX * scale,
            y: (size.height - scaledHeight) / 2 - content.minY * scale
        )

        return KeymapViewport(scale: scale, translation: translation, fittedScale: fittedScale)
    }
}

/// How the canvas frames what it draws: the transform, the size of the drawing
/// area at the current zoom, and the size of the frame that holds it.
///
/// Zooming a fixed window cannot show more than the window holds, so the canvas
/// scrolls instead of clipping: at a zoom above fit the drawing area is larger
/// than the pane, `drawSize` grows with it, and a key that is off to the side is
/// reachable by scrolling rather than lost. At or below fit the content is
/// centred, exactly as `KeymapViewport.fit` does it.
struct KeymapCanvasFraming: Equatable, Sendable {
    /// Key units to points, at this zoom.
    let viewport: KeymapViewport

    /// The drawing area's size, including the padding — larger than the pane's
    /// when zoomed in.
    let contentSize: CGSize

    /// The frame the canvas actually lays out: the drawing area, or the pane
    /// when the drawing area is smaller (so a fitted layout stays centred).
    let drawSize: CGSize

    /// The framing for `content` in a pane of `size` at `zoom`.
    static func framing(
        content: CGRect,
        in size: CGSize,
        padding: Double,
        zoom: Double
    ) -> KeymapCanvasFraming {
        let fitted = KeymapViewport.fit(content: content, in: size, padding: padding, zoom: zoom)
        let contentSize = CGSize(
            width: max(content.width, 1) * fitted.scale + 2 * padding,
            height: max(content.height, 1) * fitted.scale + 2 * padding
        )

        guard contentSize.width > size.width || contentSize.height > size.height else {
            return KeymapCanvasFraming(viewport: fitted, contentSize: contentSize, drawSize: size)
        }

        // Overflowing: the drawing area starts at the padding and runs off the
        // bottom-right, and the scroll view pans over it. Still one scale and one
        // translation, so nothing drifts.
        let viewport = KeymapViewport(
            scale: fitted.scale,
            translation: CGPoint(
                x: padding - content.minX * fitted.scale,
                y: padding - content.minY * fitted.scale
            ),
            fittedScale: fitted.fittedScale
        )
        return KeymapCanvasFraming(
            viewport: viewport,
            contentSize: contentSize,
            drawSize: CGSize(
                width: max(contentSize.width, size.width),
                height: max(contentSize.height, size.height)
            )
        )
    }
}

/// The canvas's zoom: a small set of steps, and the arithmetic behind the two
/// buttons.
///
/// Explicit steps rather than free pinch-to-anything: the canvas has to be
/// *discoverable*, and a zoom that only answers a trackpad gesture is not. The
/// step is fixed so the buttons always do the same thing, and a reset returns to
/// the fit scale.
enum KeymapZoom {
    /// Zoomed out as far as the canvas goes.
    static let minimum: Double = 0.5

    /// Zoomed in as far as the canvas goes.
    static let maximum: Double = 4

    /// One press of +/-.
    static let step: Double = 1.25

    /// The zoom a freshly opened canvas starts at: the fit scale itself.
    static let fit: Double = 1

    /// `zoom` inside the allowed range.
    static func clamped(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return fit }
        return min(max(zoom, minimum), maximum)
    }

    /// One step in (`true`) or out (`false`).
    static func stepped(_ zoom: Double, inwards: Bool) -> Double {
        clamped(inwards ? zoom * step : zoom / step)
    }

    /// The zoom as the read-out spells it: `100%`, `125%`.
    static func readout(_ zoom: Double) -> String {
        "\(Int((clamped(zoom) * 100).rounded()))%"
    }
}
