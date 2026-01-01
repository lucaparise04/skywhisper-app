import XCTest
@testable import SkyWhisperCore

final class AudioLinkerTests: XCTestCase {
    /// Dictados inventados cada 20 s; carpeta = inicio − 116 ms; WAV = durationMs − 1.500 ms (la diferencia típica).
    func scenario(count: Int = 40) -> (rows: [LinkableRow], folders: [AudioFolder]) {
        let t0 = 1_800_000_000_000
        var rows: [LinkableRow] = [], folders: [AudioFolder] = []
        for i in 0..<count {
            let dur = 3_000 + (i * 137) % 9_000, end = t0 + i * 20_000 + dur
            rows.append(LinkableRow(id: "r\(i)", createdAtMs: end, durationMs: dur))
            folders.append(AudioFolder(folderMs: end - dur - 116, bytes: 44 + (dur - 1_500) * 32))
        }
        return (rows, folders)
    }

    func testLinksOneToOneAndAllDurationsAreCoherent() {
        let s = scenario(); let r = AudioLinker.link(rows: s.rows, folders: s.folders)
        XCTAssertEqual(r.linked, 40); XCTAssertEqual(r.coherent, 40); XCTAssertEqual(r.orphans.count, 0)
        XCTAssertEqual(r.rowsWithTwoFolders, 0); XCTAssertEqual(r.foldersWithTwoRows, 0)
        XCTAssertEqual(r.links["r7"]?.folderMs, s.folders[7].folderMs)
    }

    func testEmptyWavsAreNotLinkedAndAreListed() {
        var s = scenario(); s.folders[3].bytes = 44
        let r = AudioLinker.link(rows: s.rows, folders: s.folders)
        XCTAssertEqual(r.linked, 39); XCTAssertNil(r.links["r3"]); XCTAssertEqual(r.empty.map(\.folderMs), [s.folders[3].folderMs])
    }

    func testOrphanFolderWithoutRowIsListed() {
        var s = scenario(); s.folders.append(AudioFolder(folderMs: 1_800_000_000_000 + 5_000_000, bytes: 44 + 32_000))
        let r = AudioLinker.link(rows: s.rows, folders: s.folders)
        XCTAssertEqual(r.linked, 40); XCTAssertEqual(r.orphans.count, 1)
    }

    func testTwoCandidatesAreResolvedByLowestErrorNotBothTaken() {
        // Una fila con dos carpetas dentro de la ventana: se queda la más cercana; la otra queda huérfana (no enlazada dos veces).
        let row = LinkableRow(id: "x", createdAtMs: 1_000_000 + 4_000, durationMs: 4_000)   // inicio 1.000.000; carpeta esperada 999.884
        let near = AudioFolder(folderMs: 999_884, bytes: 44 + 2_500 * 32), far = AudioFolder(folderMs: 1_000_900, bytes: 44 + 2_500 * 32)
        let r = AudioLinker.link(rows: [row], folders: [far, near])
        XCTAssertEqual(r.links["x"], near); XCTAssertEqual(r.orphans, [far]); XCTAssertEqual(r.rowsWithSeveralCandidates, 1)
    }

    func testWindowShiftBreaksCoherenceBelowThreshold() {
        let s = scenario()
        var cfg = AudioLinkConfig(); cfg.shiftMs = 5_000
        let r = AudioLinker.link(rows: s.rows, folders: s.folders, config: cfg)
        XCTAssertLessThan(r.coherentFraction, cfg.coherentShare, "con la ventana desplazada 5 s, la comprobación de duración debe fallar")
        XCTAssertLessThan(r.linked, 40)
    }

    func testEpochMsParsesCreatedAtExactly() {
        XCTAssertEqual(AudioLinker.epochMs(fromCreatedAt: "2026-01-01 00:00:00.123"), 1_767_225_600_123)
        XCTAssertEqual(AudioLinker.epochMs(fromCreatedAt: "2026-12-14 21:38:21.181"), 1_797_284_301_181)
        XCTAssertNil(AudioLinker.epochMs(fromCreatedAt: "basura"))
    }

    func testListingParserIgnoresBadLines() {
        XCTAssertEqual(AudioLinker.parseListing("100|44\nbasura\n200|32044\n|5\n").map(\.folderMs), [100, 200])
    }
}
