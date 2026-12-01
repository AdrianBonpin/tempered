import XCTest
@testable import Tempered

/// The font decision, pinned.
///
/// Outfit and Space Mono are gridline's faces. Tempered does not vendor the font
/// binaries; it resolves each role against the families the machine actually has,
/// names the substitution when one is missing, and shows that sentence in the
/// About panel. These tests are what keeps the substitution from being silent —
/// or, worse, from rendering in a face nobody chose.
final class TemperFontResolutionTests: XCTestCase {
    func testInstalledOutfitIsUsedForInterfaceText() {
        XCTAssertEqual(
            TemperFontResolution.choice(for: .interface, installedFamilies: ["Outfit", "Helvetica"]),
            .outfit
        )
    }

    func testMissingOutfitFallsBackToTheSystemFace() {
        XCTAssertEqual(
            TemperFontResolution.choice(for: .interface, installedFamilies: ["Helvetica", "Arial"]),
            .system
        )
    }

    func testInstalledSpaceMonoIsUsedForTechnicalText() {
        XCTAssertEqual(
            TemperFontResolution.choice(for: .technical, installedFamilies: ["Outfit", "Space Mono"]),
            .spaceMono
        )
    }

    func testMissingSpaceMonoFallsBackToTheSystemMonospacedFace() {
        XCTAssertEqual(
            TemperFontResolution.choice(for: .technical, installedFamilies: ["Outfit"]),
            .systemMonospaced
        )
    }

    func testFamiliesMatchCaseInsensitivelyAndTrimmed() {
        // Font managers disagree about the spelling ("Space Mono" vs "space mono",
        // a trailing space from a foundry): the same face must resolve either way.
        XCTAssertEqual(
            TemperFontResolution.choice(for: .technical, installedFamilies: [" space mono "]),
            .spaceMono
        )
        XCTAssertEqual(
            TemperFontResolution.choice(for: .interface, installedFamilies: ["OUTFIT"]),
            .outfit
        )
    }

    func testTheRolesAreIndependent() {
        // Outfit installed, Space Mono not — the common case on a Mac that has
        // never installed gridline's font packages.
        let catalog = TemperFontCatalog.resolved(installedFamilies: ["Outfit"])
        XCTAssertEqual(catalog.interface, .outfit)
        XCTAssertEqual(catalog.technical, .systemMonospaced)
        XCTAssertEqual(catalog.choice(for: .interface), .outfit)
        XCTAssertEqual(catalog.choice(for: .technical), .systemMonospaced)
    }

    func testNoSubstitutionNoteWhenBothFacesAreInstalled() {
        let catalog = TemperFontCatalog.resolved(installedFamilies: ["Outfit", "Space Mono"])
        XCTAssertNil(catalog.substitutionNote)
    }

    func testSubstitutionNoteNamesEveryMissingFace() {
        let catalog = TemperFontCatalog.resolved(installedFamilies: [])
        let note = try? XCTUnwrap(catalog.substitutionNote)
        XCTAssertNotNil(note)
        XCTAssertTrue(note?.contains("Outfit") ?? false, "the interface substitution must name Outfit")
        XCTAssertTrue(note?.contains("Space Mono") ?? false, "the technical substitution must name Space Mono")
    }

    func testSpaceMonoAloneLeavesOnlyTheInterfaceSubstitution() {
        let catalog = TemperFontCatalog.resolved(installedFamilies: ["Space Mono"])
        XCTAssertEqual(catalog.interface, .system)
        XCTAssertEqual(catalog.technical, .spaceMono)
        let note = catalog.substitutionNote
        XCTAssertTrue(note?.contains("Outfit") ?? false)
        XCTAssertFalse(note?.contains("Space Mono is not installed") ?? true)
    }
}
