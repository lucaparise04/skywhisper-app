import XCTest
@testable import SkyWhisperCore

final class StatusMenuTests: XCTestCase {
    /// La lista acordada, en orden (sin los avisos de permisos, que solo salen si falta alguno).
    static let expected = ["Listo · ⌘ derecho", "Abrir SkyWhisper", "Copiar el último dictado", "Pegar el último dictado", "Corregir el último dictado…", "Últimos dictados",
                           "Biblioteca…", "Diccionario…", "Estilo…", "Ajustes…", "Registros…", "Limpiar lo que dictas",
                           "Abrir carpeta de datos", "Salir de SkyWhisper"]

    private func spec(recent: Int = 3, missing: [(code: String, title: String)] = [], cleanup: Bool = true) -> StatusMenuSpec {
        .make(stateText: "Listo · ⌘ derecho", missing: missing,
              recent: (0..<recent).map { .init(id: "id\($0)", text: "dictado número \($0)") }, cleanupEnabled: cleanup)
    }

    func testTitlesAndOrderMatchTheBrief() {
        XCTAssertEqual(spec().titles, Self.expected)
    }

    /// Control −: si alguien quita una entrada (o cambia el orden), la comparación falla.
    func testControlNegative_removingAnItemBreaksTheComparison() {
        var s = spec(); s.items.removeAll { $0.title == "Estilo…" }
        XCTAssertNotEqual(s.titles, Self.expected)
        var t = spec(); t.items.swapAt(t.items.firstIndex { $0.title == "Biblioteca…" }!, t.items.firstIndex { $0.title == "Diccionario…" }!)
        XCTAssertNotEqual(t.titles, Self.expected)
    }

    func testCorrectLastIsTheItemAfterPasteLastAndOpensTheCorrection() {
        let s = spec(recent: 1)
        let i = s.items.firstIndex { $0.title == "Pegar el último dictado" }!
        XCTAssertEqual(s.items[i + 1].title, "Corregir el último dictado…"); XCTAssertEqual(s.items[i + 1].action, .correctLast)
        XCTAssertTrue(s.items[i + 1].enabled)
    }

    func testShortcutsAndCheckmark() {
        let s = spec(cleanup: true)
        XCTAssertEqual(s.items.first { $0.title == "Ajustes…" }?.key, ",")
        XCTAssertEqual(s.items.first { $0.title == "Salir de SkyWhisper" }?.key, "q")
        XCTAssertEqual(s.items.first { $0.title == "Limpiar lo que dictas" }?.checked, true)
        XCTAssertEqual(spec(cleanup: false).items.first { $0.title == "Limpiar lo que dictas" }?.checked, false)
    }

    func testActionsWithoutDictationsAreDisabled() {
        let s = spec(recent: 0)
        for t in ["Copiar el último dictado", "Pegar el último dictado", "Corregir el último dictado…", "Últimos dictados"] {
            XCTAssertEqual(s.items.first { $0.title == t }?.enabled, false, t)
        }
        XCTAssertEqual(spec(recent: 1).items.first { $0.title == "Pegar el último dictado" }?.enabled, true)
    }

    func testRecentSubmenuHasTenClippedTo50() {
        let long = String(repeating: "palabra ", count: 30)
        let s = StatusMenuSpec.make(stateText: "x", missing: [], recent: (0..<14).map { .init(id: "\($0)", text: long) }, cleanupEnabled: true)
        let kids = s.items.first { $0.title == "Últimos dictados" }!.children
        XCTAssertEqual(kids.count, 10)
        XCTAssertTrue(kids.allSatisfy { $0.title.count <= 50 && $0.title.hasSuffix("…") })
        XCTAssertEqual(kids[0].action, .copyRecent(id: "0"))
        XCTAssertEqual(StatusMenuSpec.clip("corto\n con   saltos"), "corto con saltos")
    }

    func testPermissionsOnlyWhenOneIsMissing() {
        XCTAssertFalse(spec().items.contains { if case .openPermissionPanel = $0.action { return true }; return false })
        let s = spec(missing: [("microphone", "Micrófono")])
        XCTAssertTrue(s.items.contains { $0.title == "Falta el permiso de Micrófono — abrir el panel" })
        XCTAssertEqual(s.titles.first, "Listo · ⌘ derecho")
    }

    func testSectionsAreTheSixInOrder() {
        XCTAssertEqual(AppSection.allCases.map(\.title), ["Inicio", "Biblioteca", "Diccionario", "Estilo", "Ajustes", "Registros"])
        XCTAssertEqual(AppSection.groups.map { $0.map(\.title) }, [["Inicio", "Biblioteca", "Diccionario", "Estilo"], ["Ajustes", "Registros"]])
        XCTAssertEqual(HotkeySetting.rightCommand.displayName, "⌘ derecho"); XCTAssertEqual(HotkeySetting.rightOption.displayName, "⌥ derecho")
    }
}
