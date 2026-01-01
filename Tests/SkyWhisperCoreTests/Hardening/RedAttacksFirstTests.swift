import XCTest
@testable import SkyWhisperCore

/// Pruebas que demuestran fallos (rojas a propósito: excluirlas con `--skip RedAttacksFirstTests` en la suite de integración)
/// y sus controles. Todo con datos inventados; el texto dice qué vería quien lo usa.
final class RedAttacksFirstTests: XCTestCase {
    private func parse(_ section: String) -> SettingsLoad { SettingsStore.parse(Data(#"{"version":1,\#(section)}"#.utf8)) }
    private func access() throws -> SettingsAccess {
        SettingsAccess(controller: SettingsController(url: try makeTempDir("tmp").appendingPathComponent("settings.json")))
    }

    // MARK: S2 · restartWindowSec (sin rango: el tercer número del bloque `engine`)

    /// Un ayudante que muere al arrancar, con `restartMax` 2: el freno debe cortar (`tooManyRestarts`) a los 3 arranques.
    private func relaunchLoop(windowSec: Double) throws -> (capped: Bool, launches: Int) {
        var cfg = EngineClient.Config(); cfg.restartMax = 2; cfg.restartWindowSec = windowSec
        let c = EngineClient(launch: fakeEngineLaunch(mode: "die-after-hello"), config: cfg); defer { c.shutdown() }
        var capped = false, launches = 0
        for _ in 0..<8 {
            do { _ = try c.hello(timeout: 5); Thread.sleep(forTimeInterval: 0.3) } catch EngineError.tooManyRestarts { capped = true; break } catch { Thread.sleep(forTimeInterval: 0.3) }
        }
        launches = c.launchCount
        return (capped, launches)
    }

    func test_10_ControlVentanaNormalFrenaLosReinicios() throws {
        let r = try relaunchLoop(windowSec: 60)
        XCTAssertTrue(r.capped, "control +: con 60 s el freno corta"); XCTAssertLessThanOrEqual(r.launches, 3)
    }

    /// `restartWindowSec` ≤ 0 se acepta sin aviso y deja el ayudante en bucle de relanzamientos sin freno (cada arranque se olvida al instante).
    func test_11_VentanaNegativaQuitaElFrenoDeReinicios() throws {
        let r = parse(#""engine":{"restartWindowSec":-1}"#)
        XCTAssertTrue(r.issues.contains(.invalidField("engine.restartWindowSec")), "debería avisar y volver a 60")
        let loop = try relaunchLoop(windowSec: r.settings.engine.restartWindowSec)
        XCTAssertTrue(loop.capped, "con la ventana leída de los ajustes el freno debería cortar el bucle (arranques: \(loop.launches))")
    }

    // MARK: Deshacer un borrado cuando su frase ya se repuso (reemplazos y palabras)

    func test_20_DeshacerUnReemplazoBorradoQueYaSeRepusoDuplica() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "mi año", with: "A"))
        let id = m.replacements[0].id; m.deleteReplacement(id: id)
        XCTAssertNil(m.addReplacement(original: "Mi Año", with: "B"), "la frase quedó libre")
        m.undo()
        let keys = m.replacements.map { ReplacementApplier.key($0.original) }
        XCTAssertEqual(Set(keys).count, keys.count, "no debería haber dos reemplazos con la misma frase: \(m.replacements.map { "\($0.original)→\($0.with)" })")
    }

    func test_21_DeshacerUnaPalabraBorradaQueYaSeRepusoDuplica() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addWord("Ñandú")); m.deleteWord("Ñandú")
        XCTAssertNil(m.addWord("ñandú"), "la palabra quedó libre")
        m.undo()
        XCTAssertEqual(m.vocabulary.count, 1, "palabras tras deshacer: \(m.vocabulary)")
    }

    func test_22_ControlDeshacerNormalDevuelveElReemplazo() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "mi año", with: "A")); m.deleteReplacement(id: m.replacements[0].id)
        XCTAssertTrue(m.replacements.isEmpty); m.undo()
        XCTAssertEqual(m.replacements.map(\.original), ["mi año"], "control +")
    }

    // MARK: Lo que distingue el Diccionario frente a lo que distingue el aplicador

    func test_30_ParejasDeReemplazosQueElDictadoDistingue() throws {
        for (a, b) in [("año", "ano"), ("si", "sí"), ("tu", "tú"), ("Ñandú", "nandu"), ("el", "él"), ("papa", "papá"), ("e", "è"), ("perche", "perché"), ("l'indirizzo", "lindirizzo")] {
            let m = DictionaryModel(settings: try access())
            XCTAssertNil(m.addReplacement(original: a, with: "A"), a)
            XCTAssertNil(m.addReplacement(original: b, with: "B"), "«\(a)» y «\(b)» se dictan distinto")
            XCTAssertEqual(ReplacementApplier.apply("dice \(a) hoy", replacements: m.replacements), "dice A hoy", "aplica «\(a)»")
            XCTAssertEqual(ReplacementApplier.apply("dice \(b) hoy", replacements: m.replacements), "dice B hoy", "aplica «\(b)»")
        }
    }

    func test_31_ParejasQueElAplicadorTrataIgualSonRepetidas() throws {
        for (a, b) in [("MI AÑO", "mi año"), ("Ñandú", "ñANDÚ"), ("  mi año ", "mi año"), ("ÉL", "él"), ("Àb", "àB")] {
            let m = DictionaryModel(settings: try access())
            XCTAssertNil(m.addReplacement(original: a, with: "A"))
            XCTAssertEqual(m.addReplacement(original: b, with: "B"), .duplicate(b.trimmingCharacters(in: .whitespaces)), "«\(a)»/«\(b)» al dictar son lo mismo")
        }
    }

    /// Control del instrumento (se supuso al revés y se midió): la expresión regular del aplicador también pliega «ß»/«ss» (pliegue completo de ICU),
    /// así que «Straße» y «Strasse» son lo mismo al dictar y el Diccionario hace bien en rechazar la segunda.
    func test_32_ClaveYAplicadorCoinciden_ConEsZet() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "Straße", with: "A"))
        XCTAssertEqual(ReplacementApplier.apply("la Strasse", replacements: [Replacement(original: "Straße", with: "A")]), "la A")
        XCTAssertEqual(m.addReplacement(original: "Strasse", with: "B"), .duplicate("Strasse"))
    }

    /// Un reemplazo guardado con la ñ/tilde descompuesta (NFD, como pega macOS desde nombres de archivo) debería aplicarse al texto del dictado (NFC).
    func test_33_ReemplazoEnNFDSeAplicaAlTextoNFC() {
        let nfd = "an\u{0303}o".decomposedStringWithCanonicalMapping, nfc = "año".precomposedStringWithCanonicalMapping
        XCTAssertNotEqual(nfd.unicodeScalars.count, nfc.unicodeScalars.count)
        XCTAssertEqual(ReplacementApplier.apply("el \(nfc) pasado", replacements: [Replacement(original: nfc, with: "X")]), "el X pasado", "control +")
        XCTAssertEqual(ReplacementApplier.apply("el \(nfc) pasado", replacements: [Replacement(original: nfd, with: "X")]), "el X pasado", "NFD debería casar igual")
    }

    func test_34_NFDyNFCSeTomanPorRepetidos() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "año", with: "A"))
        XCTAssertNotNil(m.addReplacement(original: "an\u{0303}o", with: "B"), "mismo texto para quien lo ve: debería ser repetido")
    }

    /// Comillas: «l'indirizzo» con ' y con ’ (Whisper escribe una; el campo de texto de macOS convierte a la otra).
    func test_35_ApostrofoRectoYTipograficoEnReemplazos() {
        let ascii = Replacement(original: "l'indirizzo", with: "X")
        XCTAssertEqual(ReplacementApplier.apply("manda l'indirizzo", replacements: [ascii]), "manda X", "control +")
        XCTAssertEqual(ReplacementApplier.apply("manda l\u{2019}indirizzo", replacements: [ascii]), "manda X", "el apóstrofo tipográfico del dictado debería casar igual")
    }
}
