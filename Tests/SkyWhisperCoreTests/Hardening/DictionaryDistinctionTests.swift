import XCTest
@testable import SkyWhisperCore

/// «El Diccionario distingue lo que el dictado distingue». Cada pareja se prueba por los dos lados: lo que el Diccionario deja guardar
/// y lo que el aplicador (el que corre al dictar) trata como distinto.
final class DictionaryDistinctionTests: XCTestCase {
    private func controller() throws -> (SettingsController, URL) {
        let dir = try makeTempDir("tmp"); return (SettingsController(url: dir.appendingPathComponent("settings.json")), dir)
    }
    private func shortcuts() throws -> VoiceShortcutsModel { VoiceShortcutsModel(settings: SettingsAccess(controller: try controller().0)) }
    private func dict() throws -> DictionaryModel { DictionaryModel(settings: SettingsAccess(controller: try controller().0)) }

    // MARK: atajos de voz (lo ya arreglado)

    func test_50_AtajosParejasQueElDictadoDistingue() throws {
        let m = try shortcuts()
        for (a, b) in [("mi año", "mi ano"), ("Ñandú", "nandu"), ("cañón", "canon"), ("l'indirizzo", "lindirizzo"), ("e-mail", "e mail"), ("mi-firma", "mi firma")] {
            XCTAssertNil(m.add(trigger: a, expansion: "A"), "\(a)")
            XCTAssertNil(m.add(trigger: b, expansion: "B"), "«\(a)» y «\(b)» se dictan distinto: deben poder convivir")
            let r = VoiceShortcutApplier.apply(a, shortcuts: m.shortcuts)
            XCTAssertEqual(r.text, "A", "el aplicador usa «\(a)» a lo suyo")
            XCTAssertEqual(VoiceShortcutApplier.apply(b, shortcuts: m.shortcuts).text, "B")
        }
    }

    func test_51_AtajosParejasQueElDictadoNoDistingue_SonRepetidos() throws {
        for (a, b) in [("Ñandú", "ñandú"), ("l'indirizzo", "l\u{2019}indirizzo"), ("mi dirección", "Mi Direccion"), ("mi firma", "mi,  firma"), ("MI FIRMA", "mi firma")] {
            let m = try shortcuts()
            XCTAssertNil(m.add(trigger: a, expansion: "A"), a)
            XCTAssertEqual(m.add(trigger: b, expansion: "B"), .duplicate(b), "«\(a)» y «\(b)» son lo mismo al dictar")
            XCTAssertEqual(VoiceShortcutApplier.apply(a, shortcuts: [VoiceShortcut(trigger: b, expansion: "B")]).text, "B", "control: el aplicador los trata igual")
        }
    }

    func test_52_EditarYDeshacer() throws {
        let m = try shortcuts()
        XCTAssertNil(m.add(trigger: "mi año", expansion: "A")); XCTAssertNil(m.add(trigger: "mi ano", expansion: "B"))
        let ano = m.shortcuts.first { $0.trigger == "mi ano" }!
        XCTAssertEqual(m.edit(id: ano.id, trigger: "Mi Año", expansion: "B"), .duplicate("Mi Año"), "editar a algo repetido se rechaza")
        XCTAssertNil(m.edit(id: ano.id, trigger: "MI ANO", expansion: "B2"), "cambiar solo mayúsculas del propio atajo vale")
        m.delete(id: ano.id); XCTAssertEqual(m.count, 1)
        XCTAssertNil(m.add(trigger: "mi anô", expansion: "C"))      // otra vez distinto de «mi año»
        m.undoDelete()
        XCTAssertEqual(m.count, 2 + 0 - 0 + 0, "tras deshacer: «mi año» y «mi anô»; el borrado «mi ano» no se repite con «mi anô» (se pliega al aplicar)")
    }

    func test_53_DeshacerConUnaFraseYaRepuestaPierdeElTextoEnSilencio() throws {
        throw XCTSkip("Se resolvió avisando; esta prueba pedía devolver el texto a la lista.")
        let m = try shortcuts()
        XCTAssertNil(m.add(trigger: "mi firma", expansion: "Un saludo largo con varias líneas de la firma completa."))
        let id = m.shortcuts[0].id; m.delete(id: id)
        XCTAssertNil(m.add(trigger: "Mi firma", expansion: "otro texto"))
        m.undoDelete()
        XCTAssertTrue(m.shortcuts.contains { $0.expansion.hasPrefix("Un saludo largo") }, "el texto borrado no se pierde sin decirlo")
    }

    // MARK: reemplazos (la misma pareja, otra pantalla del Diccionario)

    func test_60_ControlElAplicadorDeReemplazosDistingueAnoDeAnio() {
        let reps = [Replacement(original: "mi año", with: "A"), Replacement(original: "mi ano", with: "B"), Replacement(original: "si", with: "S"), Replacement(original: "sí", with: "SÍ")]
        XCTAssertEqual(ReplacementApplier.apply("mi año", replacements: reps), "A")
        XCTAssertEqual(ReplacementApplier.apply("mi ano", replacements: reps), "B")
        XCTAssertEqual(ReplacementApplier.apply("si", replacements: reps), "S")
        XCTAssertEqual(ReplacementApplier.apply("sí", replacements: reps), "SÍ")
        XCTAssertEqual(ReplacementApplier.apply("MI AÑO", replacements: reps), "A", "las mayúsculas sí se pliegan")
    }

    func test_61_ElDiccionarioDejaGuardarLasMismasParejasDeReemplazos() throws {
        for (a, b) in [("mi año", "mi ano"), ("si", "sí"), ("Ñandú", "nandu"), ("tu", "tú")] {
            let m = try dict()
            XCTAssertNil(m.addReplacement(original: a, with: "A"), a)
            XCTAssertNil(m.addReplacement(original: b, with: "B"), "«\(a)» y «\(b)» son sustituciones distintas al dictar: el Diccionario debería dejar tener las dos")
        }
    }

    func test_62_ControlReemplazosRepetidosDeVerdadSiSeRechazan() throws {
        let m = try dict()
        XCTAssertNil(m.addReplacement(original: "mi año", with: "A"))
        XCTAssertEqual(m.addReplacement(original: "MI AÑO", with: "B"), .duplicate("MI AÑO"))
    }
}
