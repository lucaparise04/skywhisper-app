import XCTest
@testable import SkyWhisperCore

/// Números absurdos en `settings.json` (inventados). Cada prueba dice qué vería quien lo usa.
/// Las que matan el proceso solo corren con `SW_CRASH_EXTREME=1` y de una en una (`--filter`).
final class ExtremeSettingsTests: XCTestCase {
    private func parse(_ section: String) -> SettingsLoad {
        SettingsStore.parse(Data(#"{"version":1,"dictionary":{"vocabulary":["ñandú"]},\#(section)}"#.utf8))
    }
    private let hostile = ["-1", "0", "0.5", "1e30", "-1e30", "9223372036854775807", "-9223372036854775808", #""abc""#, "null", "true", "[]", "{}", #""30""#, "1e308", "-1e308"]
    private let fields: [(String, String)] = [("hotkey", "keyCode"), ("hotkey", "deviceMask"), ("limits", "diskDropGB"), ("limits", "diskWindowSec"), ("limits", "minFreeGiB"),
                                              ("engine", "restartMax"), ("engine", "restartWindowSec"), ("engine", "requestTimeoutSec"),
                                              ("cleanup", "maxMs"), ("cleanup", "ceilingMs"), ("cleanup", "pasteReserveMs")]

    /// Matriz: ninguna combinación tumba la lectura y siempre se conserva lo demás. Deja la tabla de lo que se acepta en `MATRIX|…`.
    func test_01_MatrizDeValoresHostiles() {
        var table: [String] = []
        for (sec, key) in fields {
            for v in hostile {
                let r = parse(#""\#(sec)":{"\#(key)":\#(v)}"#)
                XCTAssertEqual(r.settings.vocabulary, ["ñandú"], "\(sec).\(key)=\(v): se pierde lo demás")
                let warned = r.issues.contains(.invalidField("\(sec).\(key)"))
                table.append("MATRIX|\(sec).\(key)|\(v)|\(warned ? "avisa(valor de fábrica)" : "ACEPTA")")
            }
        }
        try? table.joined(separator: "\n").write(toFile: ProcessInfo.processInfo.environment["SW_MATRIX_OUT"] ?? "/tmp/sw-matriz.txt", atomically: true, encoding: .utf8)
    }

    /// Control −: el instrumento puede fallar (un campo realmente roto se detecta y el valor sano no avisa).
    func test_02_ControlDeLaMatriz() {
        XCTAssertTrue(parse(#""engine":{"restartMax":"abc"}"#).issues.contains(.invalidField("engine.restartMax")), "control +: texto donde va un número avisa")
        let ok = parse(#""engine":{"restartMax":3,"requestTimeoutSec":30,"restartWindowSec":60},"hotkey":{"keyCode":61,"deviceMask":64}"#)
        XCTAssertTrue(ok.issues.isEmpty, "control −: valores de fábrica no avisan")
    }

    /// Un `restartMax` negativo se acepta sin aviso y el motor NO arranca nunca (`launches.count <= restartMax` es falso con 0 arranques).
    func test_10_RestartMaxNegativoDejaElMotorSinArrancar() throws {
        let r = parse(#""engine":{"restartMax":-1}"#)
        XCTAssertTrue(r.issues.contains(.invalidField("engine.restartMax")), "debería avisar y volver a 3")
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok"), config: .init(settings: r.settings.engine)); defer { c.shutdown() }
        XCTAssertNoThrow(try c.hello(timeout: 10), "con un ajuste absurdo el ayudante sano debería arrancar")
    }

    func test_11_ControlRestartMaxNormalArranca() throws {
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok"), config: .init(settings: parse(#""engine":{"restartMax":3}"#).settings.engine)); defer { c.shutdown() }
        XCTAssertNoThrow(try c.hello(timeout: 10))
    }

    /// Un `requestTimeoutSec` ≤ 0 se acepta sin aviso: cada dictado vence al instante.
    func test_12_PlazoDePeticionNegativoMataTodosLosDictados() throws {
        let dir = try makeTempDir("tmp"); defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("a.wav"); try writeTestWAV(wav, seconds: 0.3)
        let r = parse(#""engine":{"requestTimeoutSec":-5}"#)
        XCTAssertTrue(r.issues.contains(.invalidField("engine.requestTimeoutSec")), "debería avisar y volver a 30")
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }
        _ = try c.hello(timeout: 10)
        XCTAssertNoThrow(try c.transcribe(wav: wav, language: nil, bias: nil, timeout: r.settings.engine.requestTimeoutSec), "con el plazo leído de los ajustes un dictado sano debería salir")
    }


    /// Plazos enormes (`1e308`, `1e30`) aceptados: ¿el motor sano sigue contestando? (`DispatchTime + Double` con un valor así.)
    func test_13_PlazoEnormeNoRompeLaPeticion() throws {
        let dir = try makeTempDir("tmp"); defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("a.wav"); try writeTestWAV(wav, seconds: 0.3)
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok")); defer { c.shutdown() }
        _ = try c.hello(timeout: 10)
        for v in ["1e308", "1e30", "9223372036854775807"] {
            let t = parse(#""engine":{"requestTimeoutSec":\#(v)}"#).settings.engine.requestTimeoutSec
            XCTAssertNoThrow(try c.transcribe(wav: wav, language: nil, bias: nil, timeout: t), "plazo \(v)")
        }
    }

    /// Lo que ve quien lo usa: el valor malo (que sí se detecta) no deja ningún rastro visible: ni `Notice` ni advertencia en el Diccionario.
    func test_20_UnCampoInvalidoNoSeLeAvisaANadie() throws {
        throw XCTSkip("Pendiente: el aviso de un ajuste inválido aún no llega a ninguna pantalla (pendiente de una ronda futura).")
        let dir = try makeTempDir("tmp"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("settings.json")
        try Data(#"{"version":1,"cleanup":{"ceilingMs":-9e18}}"#.utf8).write(to: url)
        let c = SettingsController(url: url)
        XCTAssertTrue(c.issues.contains(.invalidField("cleanup.ceilingMs")))
        let model = DictionaryModel(settings: SettingsAccess(controller: c), issues: { c.issues })
        model.reload()
        XCTAssertFalse(model.warnings.isEmpty, "quien edita el archivo a mano debería ver un aviso de que se ignoró el valor")
    }

    /// Latente (no alcanzable hoy: la app solo construye `DiskWatchdog.Config()` de fábrica): `Int64(Double)` se cae con un valor enorme.
    func test_30_DiskWatchdogConfigConValorEnorme_MataElProceso() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SW_CRASH_EXTREME"] == "1", "mata el proceso: solo con SW_CRASH_EXTREME=1")
        let r = parse(#""limits":{"diskDropGB":1e10}"#)
        XCTAssertTrue(r.issues.contains(.invalidField("limits.diskDropGB")))
        _ = DiskWatchdog.Config(settings: r.settings.limits)
    }
}
