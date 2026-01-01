import Foundation
import XCTest
@testable import SkyWhisperCore

/// Lo que se le dice al usuario: Inicio, barra lateral y menú con el estado único del motor (I1), Esc (M1) y la tecla que se reintenta (M6).
final class EngineStatusTests: XCTestCase {
    private func home(_ status: EngineStatus?, ready: Bool = true, missingPermission: Bool = false) -> HomeModel {
        let perms = [PermissionRow(id: "microphone", title: "Micrófono", purpose: "p", granted: true),
                     PermissionRow(id: "accessibility", title: "Accesibilidad", purpose: "p", granted: !missingPermission)]
        return HomeModel(history: nil, hotkey: { HotkeyChoice.rightCommand.setting }, engineReady: { ready },
                         engineStatus: status.map { s in { s } }, permissions: { perms })
    }

    func testHomeAndSidebarTellTheRealEngineState() {
        let down = home(.down(.died), ready: true)         // el booleano viejo diría «listo»: manda el estado único
        XCTAssertEqual(down.phase, .engineProblem); XCTAssertEqual(down.heading, "El motor no está listo")
        XCTAssertEqual(down.sidebarStatus, "Motor caído")
        XCTAssertTrue(down.tagline.contains("se cerró") && down.tagline.contains("Biblioteca"))
        XCTAssertEqual(home(.restarting(.stuck)).sidebarStatus, "Reiniciando el motor…")
        XCTAssertEqual(home(.down(.missingModel)).sidebarStatus, "Falta el modelo de voz")
        XCTAssertEqual(home(.ready).phase, .ready); XCTAssertEqual(home(.ready).sidebarStatus, "Listo: ⌘ derecho")
        XCTAssertEqual(home(.preparing).phase, .preparing)
    }

    func testAMissingPermissionStillComesFirst() {
        XCTAssertEqual(home(.down(.died), missingPermission: true).phase, .missingPermission)
    }

    func testWithoutTheStatusClosureTheOldBehaviourHolds() {
        XCTAssertEqual(home(nil, ready: true).phase, .ready); XCTAssertEqual(home(nil, ready: false).phase, .preparing)
    }

    func testMenuTellsWhenEscCannotCancel() {
        let base = StatusMenuSpec.make(stateText: "Listo", missing: [], recent: [], cleanupEnabled: true)
        let esc = StatusMenuSpec.make(stateText: "Listo", missing: [], escUnavailable: true, recent: [], cleanupEnabled: true)
        let line = "Esc no cancela el dictado: falta Accesibilidad — abrir el panel"
        XCTAssertFalse(base.titles.contains(line)); XCTAssertTrue(esc.titles.contains(line))
        XCTAssertEqual(esc.items.first { $0.title == line }?.action, .openPermissionPanel("accessibility"))
        XCTAssertEqual(esc.titles.count, base.titles.count + 1)
    }

    func testNoDuplicateLineWhenAccessibilityIsAlreadyListedAsMissing() {
        let m = StatusMenuSpec.make(stateText: "x", missing: [(code: "accessibility", title: "Accesibilidad")], escUnavailable: true, recent: [], cleanupEnabled: true)
        XCTAssertEqual(m.titles.filter { $0.contains("Accesibilidad") }.count, 1)
    }

    // MARK: M6 · la tecla se reintenta

    func testSupervisorKeepsTryingUntilTheKeyListens_andReportsEachChange() {
        var attempts = 0, results = [false, false, true, true]
        var seen: [TapSupervisor.Status] = []
        let s = TapSupervisor(start: { attempts += 1; return results.removeFirst() }, escAvailable: { attempts >= 4 }, onChange: { seen.append($0) })
        s.poll(); s.poll(); s.poll(); s.poll()
        XCTAssertEqual(attempts, 4, "siguió intentándolo hasta que escuchó")
        XCTAssertEqual(seen, [.init(running: false, esc: false), .init(running: true, esc: false), .init(running: true, esc: true)])
    }

    func testSupervisorStaysQuietWhenNothingChanges() {
        var n = 0
        let s = TapSupervisor(start: { true }, escAvailable: { true }, onChange: { _ in n += 1 })
        for _ in 0..<5 { s.poll() }
        XCTAssertEqual(n, 1)
    }
}
