import XCTest
@testable import SkyWhisperCore

/// · el observador del campo, con un campo falso y un reloj manual. Nunca hay Accesibilidad real aquí.
final class CorrectionWatcherTests: XCTestCase {
    private let pasted = "abre brisa montes hoy"

    private struct Rig {
        let clock = ManualClock(start: 1000)
        let access = FakeAccess()
        let field: FakeField
        var delivered: [(String, String)] { box.items }
        let box = Box()
        var enabled = Flag()
        let watcher: CorrectionWatcher
        final class Box: @unchecked Sendable { var items: [(String, String)] = [] }
        final class Flag: @unchecked Sendable { var on = true }
        init(value: String) {
            field = FakeField(value); access.field = field
            let box = self.box, flag = self.enabled
            watcher = CorrectionWatcher(access: access, clock: clock, autoPoll: false, enabled: { flag.on }) { box.items.append(($0, $1)) }
        }
        func wait(_ s: TimeInterval) { clock.advance(s); watcher.tick() }
    }

    func testLearnsWhenTheTextAroundThePasteSettlesFor4SecondsAndKeepsOnlyThatText() {
        let r = Rig(value: "CTXANTES " + pasted + " CTXDESPUES")
        r.watcher.begin(pasted: pasted)
        r.watcher.tick()                                             // encuentra lo pegado
        r.field.value = "CTXANTES abre BrisaMontes hoy CTXDESPUES"   // El usuario lo corrige
        r.wait(1)                                                    // se nota el cambio
        r.wait(3.9); XCTAssertEqual(r.delivered.count, 0, "3,9 s sin escribir: todavía no")
        r.wait(0.2)
        XCTAssertEqual(r.delivered.count, 1); XCTAssertEqual(r.delivered[0].0, pasted); XCTAssertEqual(r.delivered[0].1, "abre BrisaMontes hoy",
                                                                                                          "solo lo de alrededor de lo pegado: las anclas no entran")
    }

    func testKeepsWaitingWhileLucaKeepsTyping() {
        let r = Rig(value: pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        for i in 0..<5 { r.field.value = "abre Influ\(i) hoy"; r.wait(3) }      // cada 3 s cambia: nunca lleva 4 s quieto
        XCTAssertEqual(r.delivered.count, 0)
        r.wait(4.1); XCTAssertEqual(r.delivered.count, 1)
    }

    func testNothingDeliveredIfTheTextIsNeverTouched() {
        let r = Rig(value: pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        for _ in 0..<20 { r.wait(1) }
        XCTAssertEqual(r.delivered.count, 0); XCTAssertTrue(r.watcher.isWatching)
    }

    func testGivesUpAfter60SecondsAndControlJustBefore() {
        let r = Rig(value: pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        r.wait(59); XCTAssertTrue(r.watcher.isWatching, "control: a los 59 s sigue mirando")
        r.field.value = "abre BrisaMontes hoy"; r.wait(1.5)
        XCTAssertFalse(r.watcher.isWatching); XCTAssertEqual(r.watcher.lastEnd, .deadline)
        r.wait(10); XCTAssertEqual(r.delivered.count, 0, "pasados los 60 s, una corrección ya no cuenta")
    }

    func testStopsWhenAnotherAppComesToTheFront() {
        let r = Rig(value: pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        let readsBefore = r.field.reads
        r.access.pid = 200; r.field.value = "abre BrisaMontes hoy"; r.wait(5)
        XCTAssertEqual(r.watcher.lastEnd, .appChanged); XCTAssertEqual(r.field.reads, readsBefore, "ni una lectura más")
        XCTAssertEqual(r.delivered.count, 0)
    }

    func testStopsWhenLucaDictatesAgain() {
        let r = Rig(value: pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        r.watcher.cancel(.dictated)
        r.field.value = "abre BrisaMontes hoy"; r.wait(10)
        XCTAssertEqual(r.watcher.lastEnd, .dictated); XCTAssertFalse(r.watcher.isWatching); XCTAssertEqual(r.delivered.count, 0)
    }

    func testNeverReadsAPasswordField() {
        let r = Rig(value: "no se lee")
        r.field.isSecure = true
        r.watcher.begin(pasted: pasted)
        for _ in 0..<10 { r.wait(1) }
        XCTAssertEqual(r.field.reads, 0, "0 lecturas del contenido de un campo seguro"); XCTAssertEqual(r.watcher.lastEnd, .secureField)
        XCTAssertEqual(r.watcher.contentReads, 0)
    }

    func testNeverReadsWithSystemSecureInputOn() {
        let r = Rig(value: pasted)
        r.access.secureInput = true
        r.watcher.begin(pasted: pasted); r.wait(1)
        XCTAssertEqual(r.field.reads, 0); XCTAssertEqual(r.access.focusQueries, 0, "ni siquiera pregunta por el campo"); XCTAssertEqual(r.watcher.lastEnd, .secureField)
    }

    func testSwitchOffMeansZeroReadsAndStopsAtOnce() {
        let off = Rig(value: pasted); off.enabled.on = false
        off.watcher.begin(pasted: pasted); off.wait(1)
        XCTAssertEqual(off.field.reads, 0); XCTAssertEqual(off.access.focusQueries, 0); XCTAssertFalse(off.watcher.isWatching)
        let live = Rig(value: pasted)
        live.watcher.begin(pasted: pasted); live.wait(1); live.enabled.on = false; let n = live.field.reads
        live.wait(1); XCTAssertEqual(live.field.reads, n, "al apagarlo a medias, no lee más"); XCTAssertEqual(live.watcher.lastEnd, .disabled)
    }

    func testSurrendersInSilenceWhenTheAppDoesNotLetItRead() {
        let r = Rig(value: pasted); r.field.value = nil                    // p. ej. VS Code: el valor no llega
        r.watcher.begin(pasted: pasted)
        for _ in 0..<5 { r.wait(1) }
        XCTAssertEqual(r.watcher.lastEnd, .unreadable); XCTAssertEqual(r.delivered.count, 0)
        let none = Rig(value: pasted); none.access.field = nil             // ni siquiera hay campo con foco
        none.watcher.begin(pasted: pasted); for _ in 0..<5 { none.wait(1) }
        XCTAssertEqual(none.watcher.lastEnd, .unreadable)
    }

    func testGivesUpIfThePastedTextIsNotInTheField() {
        let r = Rig(value: "otro texto distinto")
        r.watcher.begin(pasted: pasted); for _ in 0..<5 { r.wait(1) }
        XCTAssertEqual(r.watcher.lastEnd, .notFound)
    }

    func testANewPasteReplacesTheOldWatch() {
        let r = Rig(value: pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        r.watcher.begin(pasted: pasted); XCTAssertTrue(r.watcher.isWatching)
        r.watcher.cancel(); XCTAssertFalse(r.watcher.isWatching)
    }

    func testAfterDeliveringItKeepsWatchingForASecondCorrection() {
        let r = Rig(value: "x " + pasted)
        r.watcher.begin(pasted: pasted); r.watcher.tick()
        r.field.value = "x abre BrisaMontes hoy"; r.wait(1); r.wait(4.1)
        XCTAssertEqual(r.delivered.count, 1)
        r.field.value = "x abre BrisaMontes mañana"; r.wait(1); r.wait(4.1)
        XCTAssertEqual(r.delivered.count, 2); XCTAssertEqual(r.delivered[1].0, "abre BrisaMontes hoy")
    }
}
