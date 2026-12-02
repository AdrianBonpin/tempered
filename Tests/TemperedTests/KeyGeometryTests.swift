import SwiftProtobuf
import XCTest
@testable import Tempered

/// Pins the canvas's geometry to the numbers the firmware declares — hand-worked
/// from `firmware/temper.dtsi`, not read back out of the transform under test.
///
/// The expected values below are derived by rotating the declared rect's four
/// corners about the declared `(rx, ry)` with a pencil:
///
/// ```
/// p′ = origin + R(θ) · (p − origin),   R(θ) = [cos θ  −sin θ; sin θ  cos θ]
/// ```
///
/// so a bug in `KeymapGeometry.keycap` cannot make its own test agree with it.
/// Angles are the wire's centi-degrees (1500 = 15°), coordinates its
/// centi-units (100 = 1u).
final class KeyGeometryTests: XCTestCase {
    // MARK: - Positions and sizes

    /// A 100 × 100 key at a known `x`/`y` lands exactly where the layout says.
    ///
    /// Key 0 is the Temper's top-left key (`100 100  0 106`) and key 35 its
    /// rightmost thumb key (`100 100 1026 356`); both are unrotated, so their
    /// rects are the declared numbers and nothing else.
    func testKeysLandAtTheirDeclaredPositionsAndSizes() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        XCTAssertEqual(layout.keycaps.count, 36)

        let first = layout.keycaps[0].rect
        XCTAssertEqual(first.origin.x, 0, accuracy: 1e-9, "key 0 x")
        XCTAssertEqual(first.origin.y, 1.06, accuracy: 1e-9, "key 0 y")
        XCTAssertEqual(first.width, 1, accuracy: 1e-9, "key 0 width")
        XCTAssertEqual(first.height, 1, accuracy: 1e-9, "key 0 height")

        let last = layout.keycaps[35].rect
        XCTAssertEqual(last.origin.x, 10.26, accuracy: 1e-9, "key 35 x")
        XCTAssertEqual(last.origin.y, 3.56, accuracy: 1e-9, "key 35 y")

        // An unrotated key is the identity transform: its corners are its rect's.
        XCTAssertEqual(layout.keycaps[0].rotationDegrees, 0)
        assertCorner(layout.keycaps[0], 0, x: 0, y: 1.06)
        assertCorner(layout.keycaps[0], 2, x: 1, y: 2.06)
    }

    /// The content box is the union of every keycap's box, and the rotated thumb
    /// keys reach lower than any unrotated key: key 30's bottom edge is 4.56 and
    /// keys 32/33 turn down to `440 + 50·sin 30° + 50·cos 30° = 508.30`
    /// centi-units.
    func testContentBoundsCoverTheRotatedKeycaps() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))

        XCTAssertEqual(layout.contentBounds.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(layout.contentBounds.minY, 0, accuracy: 1e-9)
        XCTAssertEqual(layout.contentBounds.maxX, 13.93, accuracy: 1e-9, "1293 + 100 centi-units")
        XCTAssertEqual(layout.contentBounds.maxY, 5.0830127, accuracy: 1e-6, "keys 32/33, rotated 30°")
        XCTAssertGreaterThan(layout.contentBounds.maxY, 4.56, "the thumb fan reaches below the last row")
    }

    // MARK: - Rotation about the declared origin

    /// Key 31's four corners, worked by hand: `w=100 h=100 x=379 y=372
    /// r=1500 rx=429 ry=422`.
    ///
    /// cos 15° = 0.96592583, sin 15° = 0.25881905; each corner is
    /// `(429, 422) + R(15°)·(±50, ±50)`, in centi-units.
    func testKey31RotatesAboutItsDeclaredOrigin() {
        let keycap = KeymapGeometry.keycap(
            KeyPhysicalAttributes(width: 100, height: 100, x: 379, y: 372, r: 1500, rx: 429, ry: 422),
            at: 31
        )

        XCTAssertEqual(keycap.position, 31)
        XCTAssertEqual(keycap.rotationDegrees, 15, accuracy: 1e-12)
        XCTAssertEqual(keycap.rotationOrigin, CGPoint(x: 4.29, y: 4.22), "the declared origin, in key units")

        // (379, 372) → (393.64466, 360.76276) centi-units
        assertCorner(keycap, 0, x: 3.9364466, y: 3.6076276)
        // (479, 372) → (490.23724, 386.64466)
        assertCorner(keycap, 1, x: 4.9023724, y: 3.8664466)
        // (479, 472) → (464.35534, 483.23724)
        assertCorner(keycap, 2, x: 4.6435534, y: 4.8323724)
        // (379, 472) → (367.76276, 457.35534)
        assertCorner(keycap, 3, x: 3.6776276, y: 4.5735534)
    }

    /// The negative-angle twins rotate the other way — a sign flip would mirror
    /// the right half of the thumb fan onto the left.
    func testKey34RotatesTheOtherWayWithItsDeclaredOrigin() {
        let keycap = KeymapGeometry.keycap(
            KeyPhysicalAttributes(width: 100, height: 100, x: 914, y: 372, r: -1500, rx: 964, ry: 422),
            at: 34
        )

        XCTAssertEqual(keycap.rotationDegrees, -15, accuracy: 1e-12)
        XCTAssertEqual(keycap.rotationOrigin, CGPoint(x: 9.64, y: 4.22))

        // cos(−15°) = 0.96592583, sin(−15°) = −0.25881905:
        // (914, 372) → (964 − 48.29629 − 12.94095, 422 + 12.94095 − 48.29629)
        assertCorner(keycap, 0, x: 9.0276276, y: 3.8664466)
        // (1014, 372) → (964 + 48.29629 − 12.94095, 422 − 12.94095 − 48.29629)
        assertCorner(keycap, 1, x: 9.9935534, y: 3.6076276)
    }

    /// The trap the ticket names: **the declared origin, not the key's centre**.
    ///
    /// The Temper's own four rotated keys declare `rx`/`ry` at exactly the centre
    /// of their rects (`379 + 50 = 429`, `372 + 50 = 422`), so on that layout the
    /// two rotations are the same picture and cannot tell a correct client from a
    /// wrong one. This test therefore uses a key whose declared origin is
    /// deliberately *not* its centre — `w=100 h=100 x=0 y=0 r=9000 rx=200 ry=0`,
    /// i.e. a 90° turn (9000 centi-degrees) about `(2, 0)` — and asserts the two
    /// answers differ.
    func testARotatedKeyTurnsAboutItsDeclaredOriginNotItsCentre() {
        let attributes = KeyPhysicalAttributes(
            width: 100, height: 100,
            x: 0, y: 0,
            r: 9000, rx: 200, ry: 0
        )
        let keycap = KeymapGeometry.keycap(attributes, at: 0)

        XCTAssertEqual(keycap.rotationOrigin, CGPoint(x: 2, y: 0), "origin (2, 0), not the centre (0.5, 0.5)")

        // About (2, 0) with cos 90° = 0, sin 90° = 1:
        //   x′ = 2 − dy,  y′ = 0 + dx
        assertCorner(keycap, 0, x: 2, y: -2)  // (0, 0): dx = −2, dy = 0
        assertCorner(keycap, 1, x: 2, y: -1)  // (1, 0): dx = −1, dy = 0
        assertCorner(keycap, 2, x: 1, y: -1)  // (1, 1): dx = −1, dy = 1
        assertCorner(keycap, 3, x: 1, y: -2)  // (0, 1): dx = −2, dy = 1

        // What a centre rotation would have produced instead — about (0.5, 0.5):
        //   x′ = 0.5 − dy,  y′ = 0.5 + dx
        let centreRotation = [
            CGPoint(x: 1, y: 0),  // (0, 0)
            CGPoint(x: 1, y: -0.5),  // (1, 0)
            CGPoint(x: 0.5, y: -0.5),  // (1, 1)
            CGPoint(x: 0.5, y: 0),  // (0, 1)
        ]

        for (corner, centre) in zip(keycap.corners, centreRotation) {
            XCTAssertNotEqual(
                corner,
                centre,
                "rotating about the centre would put this corner at \(centre), not \(corner)"
            )
        }

        // And the anchor the view rotates with is the declared origin, expressed
        // as a fraction of the key's own rect — not (0.5, 0.5).
        XCTAssertEqual(keycap.rotationAnchor.x, 2, accuracy: 1e-9)
        XCTAssertEqual(keycap.rotationAnchor.y, 0, accuracy: 1e-9)
    }

    /// For the record: on the Temper's thumb fan the declared origin *is* the
    /// key's centre, which is why the test above needs a key of its own.
    func testTheTempersRotatedKeysDeclareTheirCentreAsTheOrigin() {
        for position in [31, 32, 33, 34] {
            let keycap = KeymapGeometry.keycap(
                KeyPhysicalAttributes(TemperLayout.keys[position]),
                at: position
            )
            XCTAssertEqual(
                keycap.rotationAnchor.x, RotationAnchor.centre.x,
                accuracy: 1e-9,
                "key \(position) declares rx/ry at its own centre"
            )
            XCTAssertEqual(
                keycap.rotationAnchor.y, RotationAnchor.centre.y,
                accuracy: 1e-9,
                "key \(position) declares rx/ry at its own centre"
            )
        }
    }

    // MARK: - The viewport: zoom without drift, reflow without state

    /// Zoom is one uniform scale, so relative positions cannot drift: every
    /// distance between two key centres doubles exactly, in the same direction,
    /// and the content stays centred in the canvas.
    func testZoomScalesWithoutDrift() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        let size = CGSize(width: 900, height: 400)

        let fit = KeymapViewport.fit(content: layout.contentBounds, in: size, padding: 18, zoom: 1)
        let zoomed = KeymapViewport.fit(content: layout.contentBounds, in: size, padding: 18, zoom: 2)

        XCTAssertEqual(zoomed.scale, fit.scale * 2, accuracy: 1e-9, "zoom is exactly a factor")
        XCTAssertEqual(zoomed.fittedScale, fit.fittedScale, "the fit scale itself does not change with zoom")

        // Key 0's centre to key 5's centre is 8.93 units in x and 0.53 in y; the
        // vector between them doubles and does not rotate.
        let a0 = fit.point(CGPoint(x: layout.keycaps[0].rect.midX, y: layout.keycaps[0].rect.midY))
        let a5 = fit.point(CGPoint(x: layout.keycaps[5].rect.midX, y: layout.keycaps[5].rect.midY))
        let b0 = zoomed.point(CGPoint(x: layout.keycaps[0].rect.midX, y: layout.keycaps[0].rect.midY))
        let b5 = zoomed.point(CGPoint(x: layout.keycaps[5].rect.midX, y: layout.keycaps[5].rect.midY))

        XCTAssertEqual((b5.x - b0.x), (a5.x - a0.x) * 2, accuracy: 1e-9)
        XCTAssertEqual((b5.y - b0.y), (a5.y - a0.y) * 2, accuracy: 1e-9)
        XCTAssertEqual((a5.x - a0.x) / fit.scale, 8.93, accuracy: 1e-9, "and the units are the layout's")

        // Centred at every zoom: the content's midpoint is the canvas's midpoint.
        for viewport in [fit, zoomed] {
            let content = viewport.rect(layout.contentBounds)
            XCTAssertEqual(content.midX, size.width / 2, accuracy: 1e-9)
            XCTAssertEqual(content.midY, size.height / 2, accuracy: 1e-9)
        }
    }

    /// Reflow: the same layout fitted into two window sizes stays wholly inside
    /// both, with the padding kept, and the scale differs — so the canvas is
    /// redrawn for the window rather than clipped or scrolled.
    func testCanvasReflowsToTheWindow() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        let small = CGSize(width: 500, height: 300)
        let large = CGSize(width: 1400, height: 800)

        let smallViewport = KeymapViewport.fit(content: layout.contentBounds, in: small, padding: 18, zoom: 1)
        let largeViewport = KeymapViewport.fit(content: layout.contentBounds, in: large, padding: 18, zoom: 1)

        for (viewport, size) in [(smallViewport, small), (largeViewport, large)] {
            let content = viewport.rect(layout.contentBounds)
            XCTAssertGreaterThanOrEqual(content.minX, 18 - 1e-9)
            XCTAssertGreaterThanOrEqual(content.minY, 18 - 1e-9)
            XCTAssertLessThanOrEqual(content.maxX, size.width - 18 + 1e-9)
            XCTAssertLessThanOrEqual(content.maxY, size.height - 18 + 1e-9)
        }

        XCTAssertLessThan(smallViewport.scale, largeViewport.scale, "a bigger window draws bigger keys")
    }

    /// Framing: fitted, the content is centred and nothing needs scrolling; zoomed
    /// past the pane, the drawing area grows and the layout starts at the padding
    /// instead of being cut off at the edges.
    func testFramingCentresAtFitAndScrollsWhenZoomedIn() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        let pane = CGSize(width: 700, height: 400)

        let fitted = KeymapCanvasFraming.framing(content: layout.contentBounds, in: pane, padding: 18, zoom: 1)
        XCTAssertEqual(fitted.drawSize, pane, "a fitted layout draws in the pane, with nothing to scroll")
        XCTAssertEqual(fitted.viewport, KeymapViewport.fit(content: layout.contentBounds, in: pane, padding: 18, zoom: 1))

        let zoomed = KeymapCanvasFraming.framing(content: layout.contentBounds, in: pane, padding: 18, zoom: 2)
        XCTAssertGreaterThan(zoomed.drawSize.width, pane.width, "a zoomed layout is wider than the pane")
        XCTAssertGreaterThan(zoomed.drawSize.height, pane.height, "and taller")
        XCTAssertEqual(zoomed.viewport.scale, fitted.viewport.scale * 2, accuracy: 1e-9)
        XCTAssertEqual(zoomed.drawSize.width, zoomed.contentSize.width, accuracy: 1e-9)

        // Every keycap is inside the drawing area, with the padding kept: nothing
        // is clipped away, it is scrolled to instead.
        for (keycap, key) in zip(layout.keycaps, layout.keycaps) {
            let rect = zoomed.viewport.rect(keycap.rect)
            XCTAssertGreaterThanOrEqual(rect.minX, 18 - 1e-9, "key \(key.position) is off the left edge")
            XCTAssertGreaterThanOrEqual(rect.minY, 18 - 1e-9, "key \(key.position) is off the top edge")
            XCTAssertLessThanOrEqual(rect.maxX, zoomed.contentSize.width + 1e-9)
            XCTAssertLessThanOrEqual(rect.maxY, zoomed.contentSize.height + 1e-9)
        }
    }

    /// A degenerate window or an empty layout gives a usable transform, never a
    /// `NaN` — the canvas draws an empty box rather than corrupting every frame.
    func testDegenerateInputsStayFinite() {
        let viewport = KeymapViewport.fit(
            content: KeymapGeometry.empty.contentBounds,
            in: .zero,
            padding: 18,
            zoom: 1
        )
        XCTAssertTrue(viewport.scale.isFinite)
        XCTAssertTrue(viewport.translation.x.isFinite)
        XCTAssertTrue(viewport.translation.y.isFinite)

        let notANumber = KeymapViewport.fit(
            content: CGRect(x: 0, y: 0, width: 10, height: 10),
            in: CGSize(width: 100, height: 100),
            padding: 0,
            zoom: .nan
        )
        XCTAssertEqual(notANumber.scale, 10, accuracy: 1e-9, "a non-finite zoom falls back to fit")
    }

    /// The zoom steps: ×1.25 per press, clamped at both ends, and a read-out that
    /// cannot disagree with the scale.
    func testZoomStepsClampAndReadOut() {
        XCTAssertEqual(KeymapZoom.fit, 1)
        XCTAssertEqual(KeymapZoom.stepped(1, inwards: true), 1.25, accuracy: 1e-12)
        XCTAssertEqual(KeymapZoom.stepped(1, inwards: false), 0.8, accuracy: 1e-12)
        XCTAssertEqual(KeymapZoom.readout(1), "100%")
        XCTAssertEqual(KeymapZoom.readout(1.25), "125%")

        // Four presses in from fit is 2.44; seven pass the ceiling and stop there.
        var zoom = KeymapZoom.fit
        for _ in 0..<12 {
            zoom = KeymapZoom.stepped(zoom, inwards: true)
        }
        XCTAssertEqual(zoom, KeymapZoom.maximum, accuracy: 1e-12)

        for _ in 0..<24 {
            zoom = KeymapZoom.stepped(zoom, inwards: false)
        }
        XCTAssertEqual(zoom, KeymapZoom.minimum, accuracy: 1e-12)

        XCTAssertEqual(KeymapZoom.clamped(.infinity), KeymapZoom.fit)
    }

    // MARK: - Keycap spacing: a rendering inset, not a geometry change

    /// The gap is proportional: each keycap's drawn edge is pulled in by a fixed
    /// fraction of its own shorter side, so keys stay in proportion at every scale.
    func testTheKeycapInsetIsProportionateToTheKey() {
        XCTAssertEqual(KeycapSpacing.inset(forKeycapOfSize: CGSize(width: 100, height: 100)), 3.5, accuracy: 1e-12)
        XCTAssertEqual(KeycapSpacing.inset(forKeycapOfSize: CGSize(width: 40, height: 60)), 1.4, accuracy: 1e-12)
        XCTAssertEqual(
            KeycapSpacing.inset(forKeycapOfSize: CGSize(width: 60, height: 60)),
            2.1,
            accuracy: 1e-12,
            "the shorter side decides, so a wide key is not inset by its width"
        )
    }

    /// …and it never vanishes: a zoomed-out canvas still draws a gap, because a
    /// floor of a fraction of a point at fit-scale would not read as two keys.
    func testTheInsetHasAFloorSoAZoomedOutCanvasStillShowsAGap() {
        XCTAssertEqual(
            KeycapSpacing.inset(forKeycapOfSize: CGSize(width: 10, height: 10)),
            KeycapSpacing.minimumPoints,
            accuracy: 1e-12,
            "3.5% of a 10 pt key is 0.35 pt, which is below the floor"
        )
        XCTAssertEqual(KeycapSpacing.minimumPoints, 0.75, accuracy: 1e-12)
    }

    /// A key too small to inset keeps a positive rectangle: the inset is clamped to
    /// half the key, so a degenerate scale cannot invert a frame and drop a key from
    /// the canvas.
    func testATinyKeycapIsNeverInvertedByItsInset() {
        for side in [0.0, 0.2, 1.0, 2.0] {
            XCTAssertGreaterThanOrEqual(
                side - 2 * KeycapSpacing.inset(forKeycapOfSize: CGSize(width: side, height: side)),
                0,
                "a \(side) pt key must not be inverted by its own inset"
            )
        }

        // And the whole path: a key of one centi-unit fitted into a tiny pane.
        let keycap = KeymapGeometry.keycap(
            KeyPhysicalAttributes(width: 1, height: 1, x: 0, y: 0, r: 0, rx: 0, ry: 0),
            at: 0
        )
        let viewport = KeymapViewport.fit(
            content: CGRect(x: 0, y: 0, width: 1, height: 1),
            in: CGSize(width: 1, height: 1),
            padding: 0,
            zoom: 1
        )
        let drawn = viewport.drawing(of: keycap).rect
        XCTAssertGreaterThanOrEqual(drawn.width, 0)
        XCTAssertGreaterThanOrEqual(drawn.height, 0)
    }

    /// Adjacent keycaps of the Temper's layout are drawn with a visible gap at every
    /// zoom level, while the declared rects they come from still touch.
    func testNeighbouringKeycapsAreDrawnWithAGapAtEveryZoom() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        let size = CGSize(width: 900, height: 520)

        for zoom in [KeymapZoom.minimum, KeymapZoom.fit, KeymapZoom.maximum] {
            let viewport = KeymapViewport.fit(
                content: layout.contentBounds,
                in: size,
                padding: 18,
                zoom: zoom
            )
            let key0 = viewport.drawing(of: layout.keycaps[0]).rect
            let key1 = viewport.drawing(of: layout.keycaps[1]).rect

            // Keys 0 and 1 are neighbours on the top row (x = 0 and x = 1.06 key
            // units, both 1u wide), so their declared rects are 0.06 units apart and
            // the drawn ones must be further apart still.
            let declaredGap = viewport.rect(layout.keycaps[1].rect).minX
                - viewport.rect(layout.keycaps[0].rect).maxX
            let drawnGap = key1.minX - key0.maxX

            XCTAssertGreaterThan(drawnGap, declaredGap, "zoom \(zoom): the inset adds a gap")
            XCTAssertGreaterThan(
                drawnGap - declaredGap,
                2 * KeycapSpacing.minimumPoints - 1e-9,
                "zoom \(zoom): and the gap is at least the two insets"
            )
            // The gap is exactly the two keycaps' own insets, which is what makes it
            // proportional: nothing else contributes a point of padding.
            XCTAssertEqual(
                drawnGap - declaredGap,
                viewport.drawing(of: layout.keycaps[0]).inset + viewport.drawing(of: layout.keycaps[1]).inset,
                accuracy: 1e-9,
                "zoom \(zoom): the gap is the two insets and nothing else"
            )
        }
    }

    /// The firmware's geometry is untouched: the inset lives entirely in what is
    /// drawn, so the layout's own rects, corners and content box are exactly what
    /// `temper.dtsi` declared.
    func testTheInsetChangesWhatIsDrawnAndNotWhatTheLayoutDeclares() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        let viewport = KeymapViewport.fit(
            content: layout.contentBounds,
            in: CGSize(width: 900, height: 520),
            padding: 18,
            zoom: 1
        )
        let drawn = viewport.drawing(of: layout.keycaps[0]).rect
        let declared = viewport.rect(layout.keycaps[0].rect)

        XCTAssertEqual(layout.keycaps[0].rect.width, 1, accuracy: 1e-12, "the declared key is still 1u")
        XCTAssertGreaterThan(drawn.minX, declared.minX)
        XCTAssertLessThan(drawn.maxX, declared.maxX)
        XCTAssertGreaterThan(drawn.minY, declared.minY)
        XCTAssertLessThan(drawn.maxY, declared.maxY)
        XCTAssertTrue(
            declared.contains(drawn),
            "the inset is inward only: the drawn key never leaves the declared one"
        )
    }

    /// Pulling a keycap's edge in must not move its rotation pivot: a rotated thumb
    /// key still turns about the `(rx, ry)` the firmware declared, exactly.
    func testTheDrawnKeycapKeepsTheDeclaredPivot() {
        let layout = KeymapGeometry(keys: TemperLayout.keys.map(KeyPhysicalAttributes.init))
        let viewport = KeymapViewport.fit(
            content: layout.contentBounds,
            in: CGSize(width: 900, height: 520),
            padding: 18,
            zoom: 2
        )

        for keycap in layout.keycaps where keycap.rotationDegrees != 0 {
            let drawing = viewport.drawing(of: keycap)
            let anchorPoint = CGPoint(
                x: drawing.rect.minX + drawing.rotationAnchor.x * drawing.rect.width,
                y: drawing.rect.minY + drawing.rotationAnchor.y * drawing.rect.height
            )
            let declaredPivot = viewport.point(keycap.rotationOrigin)

            XCTAssertEqual(anchorPoint.x, declaredPivot.x, accuracy: 1e-9, "key \(keycap.position) pivot x")
            XCTAssertEqual(anchorPoint.y, declaredPivot.y, accuracy: 1e-9, "key \(keycap.position) pivot y")
            XCTAssertEqual(drawing.rotationDegrees, keycap.rotationDegrees)
        }
    }

    // MARK: - Helpers

    private func assertCorner(_ keycap: KeycapGeometry, _ index: Int, x: Double, y: Double) {
        XCTAssertEqual(
            keycap.corners[index].x,
            x,
            accuracy: 1e-5,
            "corner \(index) x (got \(keycap.corners[index]))"
        )
        XCTAssertEqual(
            keycap.corners[index].y,
            y,
            accuracy: 1e-5,
            "corner \(index) y (got \(keycap.corners[index]))"
        )
    }
}
