import XCTest
import AppKit
@testable import SkyWhisperPlatform

/// F3b · 6.5 cinco estados del icono de la barra: cada par se distingue por píxeles, en claro y en oscuro. Sin pantalla.
final class TrayIconTests: XCTestCase {
    private let kinds = BarGlyph.Kind.all

    private func pairs() -> [(Int, Int)] { (0..<5).flatMap { a in ((a + 1)..<5).map { (a, $0) } } }

    func testAllTenPairsDifferVisiblyInLightAndDark() {
        XCTAssertEqual(kinds.count, 5); XCTAssertEqual(pairs().count, 10)
        let imgs = kinds.map { BarGlyph.image($0) }
        for dark in [false, true] {
            for (a, b) in pairs() {
                let n = TrayGlyphCompare.differingPixels(imgs[a], imgs[b], dark: dark)
                XCTAssertGreaterThanOrEqual(n, TrayGlyphCompare.minDifferingPixels, "\(kinds[a].name) / \(kinds[b].name) · \(dark ? "oscuro" : "claro"): \(n) px")
            }
        }
    }

    /// Control −: dos estados con el mismo icono hacen fallar la medida.
    func testControlNegativeTwoStatesWithTheSameIconFail() {
        var imgs = kinds.map { BarGlyph.image($0) }
        imgs[4] = imgs[3]          // «insertado» con el icono de «error»
        var failing = 0
        for dark in [false, true] { for (a, b) in pairs() where TrayGlyphCompare.differingPixels(imgs[a], imgs[b], dark: dark) < TrayGlyphCompare.minDifferingPixels { failing += 1 } }
        XCTAssertEqual(failing, 2, "el par repetido falla en claro y en oscuro, y solo ese")
        XCTAssertEqual(TrayGlyphCompare.differingPixels(imgs[3], imgs[3], dark: false), 0)
    }

    func testIconsFitTheBarSlotAndAreTemplates() {
        for k in kinds {
            let i = BarGlyph.image(k)
            XCTAssertLessThanOrEqual(i.size.width, 24, k.name); XCTAssertTrue(i.isTemplate); XCTAssertFalse((i.accessibilityDescription ?? "").isEmpty)
        }
        XCTAssertEqual(Set(kinds.map { BarGlyph.description($0) }).count, 5, "cada estado se dice distinto a VoiceOver")
    }

    /// Los tres estados que ya existían se dibujan igual que antes del cambio (el icono «listo» con aviso de permiso sigue distinto del «listo»).
    func testReadyIconWithAttentionStillDiffersFromPlainReady() {
        XCTAssertGreaterThanOrEqual(TrayGlyphCompare.differingPixels(BarGlyph.image(.idle), BarGlyph.image(.idle, attention: true), dark: false), 16)
    }
}
