import XCTest
@testable import SkyWhisperCore

/// Ataques a Ajustes y Diccionario. Datos inventados. Las rojas lo son a propósito: `--skip RedAttacksSecondTests`.
final class RedAttacksSecondTests: XCTestCase {
    private func parse(_ section: String) -> SettingsLoad { SettingsStore.parse(Data(#"{"version":1,\#(section)}"#.utf8)) }
    private func access() throws -> SettingsAccess {
        SettingsAccess(controller: SettingsController(url: try makeTempDir("tmp").appendingPathComponent("settings.json")))
    }
    private func R(_ o: String, _ w: String) -> Replacement { Replacement(original: o, with: w) }

    // MARK: A · apply() toca texto que no tiene nada que ver con los reemplazos

    /// Control +: sin símbolos raros el texto pasa igual.
    func test_01_Control_TextoLlanoPasaIgual() {
        XCTAssertEqual(ReplacementApplier.apply("Hola, qué tal.", replacements: []), "Hola, qué tal.")
    }
    /// Con la lista de reemplazos VACÍA el aplicador reescribe comillas simples tipográficas y el apóstrofo: lo que se dicta ya no sale como lo escribió el motor.
    func test_02_SinReemplazosElTextoNoSeToca() {
        let t = "Dijo ‘hola’ y cerró; l’amico mide 5′ de largo."
        XCTAssertEqual(ReplacementApplier.apply(t, replacements: []), t, "sin reemplazos el texto debería salir intacto")
    }
    func test_03_ComillasSimplesTipograficasConReemplazoQueNoCasa() {
        let t = "Escribe ‘hola’ aquí"
        XCTAssertEqual(ReplacementApplier.apply(t, replacements: [R("zzz", "yyy")]), t, "un reemplazo que no casa no debería alterar las comillas")
    }

    // MARK: B · en reemplazos (controles + variantes)

    func test_10_NFDyNFC_enAmbasDirecciones() {
        let nfc = "año", nfd = "an\u{0303}o"
        XCTAssertEqual(ReplacementApplier.apply("el \(nfc) pasado", replacements: [R(nfd, "AÑO")]), "el AÑO pasado", "guardado NFD, texto NFC")
        XCTAssertEqual(ReplacementApplier.apply("el \(nfd) pasado", replacements: [R(nfc, "AÑO")]), "el AÑO pasado", "guardado NFC, texto NFD")
        XCTAssertEqual(ReplacementApplier.apply("el \(nfd) pasado", replacements: [R(nfd, "AÑO")]), "el AÑO pasado", "NFD con NFD")
    }
    func test_11_ApostrofosRarosEnReemplazo() {
        for a in ["\u{2019}", "\u{2018}", "\u{02BC}", "\u{2032}", "'"] {
            for b in ["\u{2019}", "'", "\u{02BC}"] {
                XCTAssertEqual(ReplacementApplier.apply("dimmi l\(b)indirizzo ora", replacements: [R("l\(a)indirizzo", "EL")]), "dimmi EL ora", "reemplazo con U+\(a.unicodeScalars.first!.value) vs texto con U+\(b.unicodeScalars.first!.value)")
            }
        }
    }
    func test_12_ApostrofosQueNoSonApostrofoNoSeEquiparan() {
        // el acento grave ` y el acento agudo ´ NO se pliegan (control negativo: el aplicador no los trata como apóstrofo)
        XCTAssertEqual(ReplacementApplier.apply("l´indirizzo", replacements: [R("l'indirizzo", "X")]), "l´indirizzo")
    }
    func test_13_StringsAbsurdosNoMatan() {
        let raros = ["(*)", "\\", "$1", "[", "a{2,", ".*", "\u{0}", String(repeating: "ñ", count: 50_000), "👨‍👩‍👧‍👦", "e\u{0301}\u{0301}\u{0301}"]
        for o in raros { for w in ["$0\\1", "\\", "$", ""] { _ = ReplacementApplier.apply("texto con (*) y \\ y $1 y ñ", replacements: [R(o, w)]) } }
        XCTAssertEqual(ReplacementApplier.apply("a (*) b", replacements: [R("(*)", "$1")]), "a $1 b", "el reemplazo es literal")
    }
    func test_14_ClaveDeRepetidosConNFDyApostrofo() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "año", with: "A"))
        XCTAssertEqual(m.addReplacement(original: "an\u{0303}o", with: "B"), .duplicate("an\u{0303}o"), "NFD de uno existente = repetido")
        XCTAssertNil(m.addReplacement(original: "l’amico", with: "C"))
        XCTAssertEqual(m.addReplacement(original: "l'amico", with: "D"), .duplicate("l'amico"))
        XCTAssertNil(m.addReplacement(original: "otro", with: "E"))
        XCTAssertEqual(m.editReplacement(id: m.replacements[0].id, original: "L’AMICO", with: "E"), .duplicate("L’AMICO"), "editar hacia uno existente")
    }

    // MARK: C · en palabras

    func test_20_PalabrasNFDyNFCSonRepetidas() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addWord("ñandú"))
        XCTAssertNotNil(m.addWord("n\u{0303}andu\u{0301}"), "control: NFD de una palabra existente se rechaza")
    }
    func test_21_PalabrasConApostrofoTipograficoYRectoSonRepetidas() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addWord("dell’anno"))
        XCTAssertNotNil(m.addWord("dell'anno"), "dell’anno y dell'anno son la misma palabra para quien lee")
        XCTAssertEqual(m.vocabulary.count, 1)
    }

    // MARK: D · «Deshacer» repetido

    func test_30_DeshacerRepetidoNoDuplicaNiCreceLaPila() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "uno", with: "1")); m.deleteReplacement(id: m.replacements[0].id)
        XCTAssertNil(m.addReplacement(original: "Uno", with: "I"))
        for _ in 0..<50 { XCTAssertEqual(m.undo(), .duplicate("uno")) }
        XCTAssertEqual(m.replacements.map(\.with), ["I"]); XCTAssertTrue(m.canUndo)
    }
    /// Se borra A y luego B, repone B con otra mayúscula y pulsa Deshacer varias veces: ¿llega a recuperar A?
    func test_31_UnDeshacerRechazadoNoBloqueaLosAnteriores() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "uno", with: "1")); XCTAssertNil(m.addReplacement(original: "dos", with: "2"))
        m.deleteReplacement(id: m.replacements.first { $0.original == "uno" }!.id); m.deleteReplacement(id: m.replacements.first { $0.original == "dos" }!.id)
        XCTAssertNil(m.addReplacement(original: "Dos", with: "II"))
        _ = m.undo(); _ = m.undo(); _ = m.undo()
        XCTAssertTrue(m.replacements.contains { $0.original == "uno" }, "tras varios Deshacer, «uno» debería volver: el rechazo de «dos» no debería taparlo")
    }
    func test_32_Control_DeshacerNormalEnOrden() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addReplacement(original: "uno", with: "1")); XCTAssertNil(m.addReplacement(original: "dos", with: "2"))
        m.deleteReplacement(id: m.replacements.first { $0.original == "uno" }!.id); m.deleteReplacement(id: m.replacements.first { $0.original == "dos" }!.id)
        XCTAssertNil(m.undo()); XCTAssertNil(m.undo()); XCTAssertEqual(Set(m.replacements.map(\.original)), ["uno", "dos"])
    }
    func test_33_DeshacerPalabraTrasEditarOtra() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.addWord("Zeta")); XCTAssertNil(m.addWord("Alfa"))
        m.deleteWord("Zeta"); XCTAssertNil(m.editWord("Alfa", to: "Zeta"))     // la frase se ocupa por edición, no por alta
        XCTAssertEqual(m.undo(), .duplicate("Zeta")); XCTAssertEqual(m.vocabulary, ["Zeta"])
    }
    func test_34_DeshacerSinNadaYMuchoBorrado() throws {
        let m = DictionaryModel(settings: try access())
        XCTAssertNil(m.undo())
        for i in 0..<30 { XCTAssertNil(m.addWord("w\(i)")) }
        for i in 0..<30 { m.deleteWord("w\(i)") }
        var n = 0; while m.canUndo { XCTAssertNil(m.undo()); n += 1; if n > 100 { XCTFail("no termina"); break } }
        XCTAssertEqual(n, 20, "la pila guarda 20"); XCTAssertEqual(m.vocabulary.count, 20)
    }

    // MARK: E · S2b y limits.*: valores absurdos de cualquier tipo, para TODOS los números de los ajustes

    func test_40_ValoresAbsurdosEnTodosLosNumeros() {
        let campos: [(String, String, (Settings) -> Double, ClosedRange<Double>)] = [
            ("engine", "restartWindowSec", { $0.engine.restartWindowSec }, EngineSetting.restartWindowRange),
            ("engine", "requestTimeoutSec", { $0.engine.requestTimeoutSec }, EngineSetting.requestTimeoutRange),
            ("engine", "restartMax", { Double($0.engine.restartMax) }, 0...20),
            ("limits", "diskDropGB", { $0.limits.diskDropGB }, LimitsSetting.diskDropRange),
            ("limits", "diskWindowSec", { $0.limits.diskWindowSec }, LimitsSetting.diskWindowRange),
            ("limits", "minFreeGiB", { $0.limits.minFreeGiB }, LimitsSetting.minFreeRange)]
        let valores = ["0", "-0", "-1", "1e-320", "1e-9", "0.0009", "0.001", "86400", "86400.0001", "1e308", "1.7976931348623157e308", "-1.7976931348623157e308",
                       "9223372036854775807", "9223372036854775808", "-9223372036854775809", "18446744073709551616", "1e400", "-1e400", "\"60\"", "\"NaN\"", "\"Infinity\"",
                       "true", "false", "null", "[]", "{}", "[60]", "\"\"", "60.0000000000000001", "0.1e2"]
        for (sec, key, get, rango) in campos {
            for v in valores {
                let r = parse(#""\#(sec)":{"\#(key)":\#(v)}"#)             // no debe matar el proceso
                let x = get(r.settings)
                XCTAssertTrue(x.isFinite && rango.contains(x), "\(sec).\(key)=\(v) dejó \(x) fuera de rango (avisos: \(r.issues))")
            }
        }
    }
    /// Observación (no es fallo): un número que Foundation no sabe leer (1e400) hace ilegible el archivo ENTERO; los ajustes quedan de fábrica y la copia se conserva (test 45).
    func test_41_Observacion_UnNumeroEnormeHaceIlegibleTodoElArchivo() {
        let r = SettingsStore.parse(Data(#"{"version":1,"limits":{"diskDropGB":1e400},"dictionary":{"vocabulary":["Ñandú"],"replacements":[]}}"#.utf8))
        XCTAssertTrue(r.issues.contains(.unreadable)); XCTAssertEqual(r.settings.vocabulary, [])
    }
    func test_42_DiskWatchdogConfigDirectoConValoresRaros() {
        for x in [Double.nan, .infinity, -.infinity, 0, -5, 1e300, -1e300, 4.9e-324] {
            var l = LimitsSetting(); l.diskDropGB = x; l.diskWindowSec = x; l.minFreeGiB = x
            let c = DiskWatchdog.Config(settings: l)
            XCTAssertGreaterThanOrEqual(c.dropBytes, 0); XCTAssertGreaterThanOrEqual(c.minFreeBytes, 0)
        }
    }
    func test_43_FactoryPasaLosRangos() {
        XCTAssertTrue(LimitsSetting.diskDropRange.contains(LimitsSetting().diskDropGB)); XCTAssertTrue(LimitsSetting.diskWindowRange.contains(LimitsSetting().diskWindowSec))
        XCTAssertTrue(LimitsSetting.minFreeRange.contains(LimitsSetting().minFreeGiB)); XCTAssertTrue(EngineSetting.restartWindowRange.contains(EngineSetting().restartWindowSec))
    }
    /// Ida y vuelta: lo que la app guarda tras un valor roto se vuelve a leer sin avisos (no re-avisa para siempre).
    func test_44_ValorRotoSeCorrigeAlGuardarYNoReAvisa() throws {
        let url = try makeTempDir("tmp").appendingPathComponent("settings.json")
        try Data(#"{"version":1,"engine":{"restartWindowSec":0},"dictionary":{"vocabulary":["Ñandú"]}}"#.utf8).write(to: url)
        let a = SettingsAccess(controller: SettingsController(url: url))
        try a.update { $0.vocabulary.append("Zeta") }
        let again = SettingsStore.parse(try Data(contentsOf: url))
        XCTAssertTrue(again.issues.isEmpty, "tras guardar, el archivo debería estar limpio: \(again.issues)")
        XCTAssertEqual(Set(again.settings.vocabulary), ["Ñandú", "Zeta"])
    }

    /// ¿Qué pasa con el Diccionario si el archivo trae un número ilegible (1e400) y luego se añade una palabra?
    func test_45_ArchivoIlegibleNoPierdeElDiccionarioAlGuardar() throws {
        let dir = try makeTempDir("tmp"); let url = dir.appendingPathComponent("settings.json")
        let original = #"{"version":1,"limits":{"diskDropGB":1e400},"dictionary":{"vocabulary":["Ñandú"],"replacements":[]}}"#
        try Data(original.utf8).write(to: url)
        let a = SettingsAccess(controller: SettingsController(url: url))
        let m = DictionaryModel(settings: a); _ = m.addWord("Zeta")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        var rastro = false
        for f in files { if let t = try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8), t.contains("Ñandú") { rastro = true } }
        XCTAssertTrue(rastro, "el «Ñandú» debería seguir en algún archivo (archivos: \(files))")
    }
}
