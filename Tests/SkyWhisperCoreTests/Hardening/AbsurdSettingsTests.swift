import XCTest
@testable import SkyWhisperCore

/// Ajustes absurdos leídos a mano, reemplazos «año/ano» del Diccionario y deshacer un atajo con la frase ya repuesta.
final class AbsurdSettingsTests: XCTestCase {
    private func parse(_ section: String) -> SettingsLoad {
        SettingsStore.parse(Data(#"{"version":1,"dictionary":{"vocabulary":["ñandú"]},\#(section)}"#.utf8))
    }
    private func controller() throws -> SettingsController {
        SettingsController(url: try makeTempDir("tmp").appendingPathComponent("settings.json"))
    }

    // MARK: S1 · deviceMask

    func testS1_UnaMascaraFueraDeRangoAvisaYVuelveALaDeFabrica() {
        for v in ["-1", "-9223372036854775808", "16777216", "9223372036854775807", "1e30", #""64""#] {
            let r = parse(#""hotkey":{"keyCode":54,"deviceMask":\#(v)}"#)
            XCTAssertTrue(r.issues.contains(.invalidField("hotkey.deviceMask")), "deviceMask \(v) debe avisar")
            XCTAssertEqual(r.settings.hotkey.deviceMask, HotkeySetting().deviceMask, "deviceMask \(v): valor de fábrica")
            XCTAssertEqual(r.settings.hotkey.keyCode, 54, "y se conserva lo demás de la tecla")
            XCTAssertEqual(r.settings.vocabulary, ["ñandú"])
        }
    }

    func testS1_ControlLasMascarasDeVerdadSeAceptanSinAviso() {
        for v in [0, 0x1, 0x10, 0x40, 0x2000, 0x800000, 0xFFFFFF] {
            let r = parse(#""hotkey":{"keyCode":61,"deviceMask":\#(v)}"#)
            XCTAssertTrue(r.issues.isEmpty, "máscara \(v) válida")
            XCTAssertEqual(r.settings.hotkey.deviceMask, v)
        }
    }

    // MARK: S2 · engine.restartMax y engine.requestTimeoutSec

    func testS2_RestartMaxFueraDeRangoAvisaYVuelveATres() {
        for v in ["-1", "21", "-9223372036854775808", "9223372036854775807"] {
            let r = parse(#""engine":{"restartMax":\#(v),"requestTimeoutSec":45}"#)
            XCTAssertTrue(r.issues.contains(.invalidField("engine.restartMax")), "restartMax \(v) debe avisar")
            XCTAssertEqual(r.settings.engine.restartMax, 3)
            XCTAssertEqual(r.settings.engine.requestTimeoutSec, 45, "lo demás del motor se conserva")
        }
        for v in [0, 1, 3, 20] {
            let r = parse(#""engine":{"restartMax":\#(v)}"#)
            XCTAssertTrue(r.issues.isEmpty, "control: restartMax \(v) es válido"); XCTAssertEqual(r.settings.engine.restartMax, v)
        }
    }

    func testS2_PlazoDePeticionFueraDeRangoAvisaYVuelveATreinta() {
        for v in ["-5", "0", "0.5", "86401", "1e30", "1e308", "-1e308"] {
            let r = parse(#""engine":{"requestTimeoutSec":\#(v),"restartMax":5}"#)
            XCTAssertTrue(r.issues.contains(.invalidField("engine.requestTimeoutSec")), "plazo \(v) debe avisar")
            XCTAssertEqual(r.settings.engine.requestTimeoutSec, 30)
            XCTAssertEqual(r.settings.engine.restartMax, 5)
        }
        for v in [1.0, 30, 120.5, 86_400] {
            let r = parse(#""engine":{"requestTimeoutSec":\#(v)}"#)
            XCTAssertTrue(r.issues.isEmpty, "control: plazo \(v) es válido"); XCTAssertEqual(r.settings.engine.requestTimeoutSec, v)
        }
    }

    /// Con lo leído de unos ajustes absurdos, el ayudante sano arranca y un dictado sano sale (lo que antes fallaba).
    func testS2_ConAjustesAbsurdosElAyudanteSanoArrancaYContesta() throws {
        let r = parse(#""engine":{"restartMax":-1,"requestTimeoutSec":-5}"#)
        let dir = try makeTempDir("tmp"); defer { try? FileManager.default.removeItem(at: dir) }
        let wav = dir.appendingPathComponent("a.wav"); try writeTestWAV(wav, seconds: 0.3)
        let c = EngineClient(launch: fakeEngineLaunch(mode: "ok"), config: .init(settings: r.settings.engine)); defer { c.shutdown() }
        XCTAssertNoThrow(try c.hello(timeout: 10))
        XCTAssertNoThrow(try c.transcribe(wav: wav, language: nil, bias: nil, timeout: r.settings.engine.requestTimeoutSec))
    }

    // MARK: Reemplazos del Diccionario

    private func dict() throws -> DictionaryModel { DictionaryModel(settings: SettingsAccess(controller: try controller())) }

    func testD1_ElDiccionarioDejaTenerReemplazosQueElDictadoDistingue() throws {
        for (a, b) in [("mi año", "mi ano"), ("si", "sí"), ("tu", "tú"), ("Ñandú", "nandu")] {
            let m = try dict()
            XCTAssertNil(m.addReplacement(original: a, with: "A"), a)
            XCTAssertNil(m.addReplacement(original: b, with: "B"), "«\(a)» y «\(b)» se dictan distinto: deben poder convivir")
            XCTAssertEqual(ReplacementApplier.apply(a, replacements: m.replacements), "A")
            XCTAssertEqual(ReplacementApplier.apply(b, replacements: m.replacements), "B")
        }
    }

    func testD1_LoQueDeVerdadEsIgualSigueRechazado() throws {
        for (a, b) in [("mi año", "MI AÑO"), ("si", " si "), ("tú", "TÚ"), ("Ñandú", "ñandú")] {
            let m = try dict()
            XCTAssertNil(m.addReplacement(original: a, with: "A"))
            XCTAssertEqual(m.addReplacement(original: b, with: "B"), .duplicate(b.trimmingCharacters(in: .whitespaces)), "«\(a)» y «\(b)» son lo mismo al dictar")
            XCTAssertEqual(m.replacements.count, 1)
        }
    }

    func testD1_EditarUsaLaMismaClave() throws {
        let m = try dict()
        XCTAssertNil(m.addReplacement(original: "mi año", with: "A")); XCTAssertNil(m.addReplacement(original: "mi ano", with: "B"))
        guard let ano = m.replacements.first(where: { $0.original == "mi ano" }), let otro = m.replacements.first(where: { $0.original == "mi año" }) else { return XCTFail("los dos reemplazos deben poder convivir") }
        XCTAssertEqual(m.editReplacement(id: ano.id, original: "Mi Año", with: "B"), .duplicate("Mi Año"), "editar a algo igual de verdad se rechaza")
        XCTAssertNil(m.editReplacement(id: ano.id, original: "MI ANO", with: "B2"), "las mayúsculas de su propio reemplazo valen")
        XCTAssertNil(m.editReplacement(id: otro.id, original: "mi añó", with: "A"), "otra letra distinta cabe")
    }

    // MARK: Deshacer con la frase ya repuesta

    func testD2_DeshacerConLaFraseYaRepuestaAvisaYNoPierdeElTexto() throws {
        let m = VoiceShortcutsModel(settings: SettingsAccess(controller: try controller()))
        XCTAssertNil(m.add(trigger: "mi firma", expansion: "Un saludo largo con varias líneas de la firma completa."))
        m.delete(id: m.shortcuts[0].id)
        XCTAssertNil(m.add(trigger: "Mi firma", expansion: "otro texto"))
        XCTAssertEqual(m.undoDelete(), .duplicate("mi firma"), "avisa en vez de no hacer nada")
        XCTAssertEqual(m.shortcuts.map(\.expansion), ["otro texto"], "no duplica ni pisa lo repuesto")
        XCTAssertNotNil(m.lastDeleted, "lo borrado se conserva: no se pierde en silencio")
        m.delete(id: m.shortcuts[0].id)                                    // la frase queda libre…
        XCTAssertEqual(m.lastDeleted?.shortcut.expansion, "otro texto")    // …(y ahora lo último borrado es lo repuesto)
    }

    func testD2_ControlDeshacerNormalSigueDevolviendoElAtajo() throws {
        let m = VoiceShortcutsModel(settings: SettingsAccess(controller: try controller()))
        XCTAssertNil(m.add(trigger: "mi firma", expansion: "Un saludo largo."))
        m.delete(id: m.shortcuts[0].id)
        XCTAssertNil(m.undoDelete())
        XCTAssertEqual(m.shortcuts.map(\.expansion), ["Un saludo largo."])
        XCTAssertNil(m.lastDeleted)
        XCTAssertNil(m.undoDelete(), "sin nada que deshacer no hay aviso")
    }
}
