import Foundation
import CryptoKit

public struct Replacement: Equatable, Sendable {
    public var id: String
    public var original: String
    public var with: String
    public init(id: String = UUID().uuidString, original: String, with: String) {
        self.id = id; self.original = original; self.with = with
    }
}

public struct HotkeySetting: Equatable, Sendable {
    /// ⌥ derecho en la fase 1-6: keyCode 61, bit de dispositivo 0x40.
    public var keyCode: Int = 61
    public var deviceMask: Int = 0x40
    /// Rango que se acepta al leer `deviceMask`: de 0 al mayor bit de dispositivo (fn, `0x800000`) con holgura. Fuera, aviso y valor de fábrica.
    public static let maskRange = 0...0xFFFFFF
    public init(keyCode: Int = 61, deviceMask: Int = 0x40) { self.keyCode = keyCode; self.deviceMask = deviceMask }
}

public struct SoundsSetting: Equatable, Sendable {
    public var enabled = false
    public init() {}
}

public struct LimitsSetting: Equatable, Sendable {
    public var diskDropGB: Double = 2        // vigilante: caída máxima de disco libre…
    public var diskWindowSec: Double = 60    // …dentro de esta ventana
    public var minFreeGiB: Double = 25       // por debajo no se carga un modelo (contrato §3)
    /// Rangos que se aceptan al leer: fuera de ellos, aviso y valor de fábrica (un valor enorme mataba el proceso al convertirlo a entero).
    public static let diskDropRange = 0.001...100_000.0
    public static let diskWindowRange = 1.0...86_400.0
    public static let minFreeRange = 0.0...100_000.0
    public init() {}
}

public struct EngineSetting: Equatable, Sendable {
    public var restartMax: Int = 3
    public var restartWindowSec: Double = 60
    public var requestTimeoutSec: Double = 30
    /// Rangos que se aceptan al leer: fuera de ellos, aviso y valor de fábrica (un `-1` dejaba el ayudante sin arrancar; un plazo ≤ 0 vencía todo dictado).
    public static let restartMaxRange = 0...20
    public static let requestTimeoutRange = 1.0...86_400.0
    public static let restartWindowRange = 1.0...86_400.0     // Una ventana ≤ 0 olvidaba cada arranque al instante y anulaba el freno
    public init() {}
}

/// Plazos de la limpieza. `ceilingMs` es el techo de soltar-a-pegar: 2.500 en la mini; en el Air el plano lo pone en 4.000.
public struct CleanupSetting: Equatable, Sendable {
    /// Rango que se acepta al leer los plazos (0 a una hora): fuera de él, aviso y valor de fábrica.
    public static let msRange = 0...3_600_000
    public var maxMs: Int = 1500             // tope de la limpieza (2.3: ≤ 1,5 s de partida)
    public var ceilingMs: Int = 2500
    public var pasteReserveMs: Int = 150     // lo que se guarda para pegar
    public var onlyFor: [String] = []        // vacío = todos los idiomas
    public var prefixCache = true            // palanca de la caché; apagada solo para medirla
    public init() {}
}

/// Qué falló al leer `settings.json`. Solo códigos: nunca el contenido (puede ser el diccionario del usuario).
public enum SettingsIssue: Equatable, Sendable {
    case missingFile
    case unreadable                       // el archivo no es JSON válido: se arranca con los valores por defecto
    case newerVersion(Int)
    case invalidField(String)             // ruta de la clave, p. ej. "mode.language"
    case replacementDropped(index: Int, reason: String)
    /// Una sustitución sin `id` (como las de otras apps) conserva su sitio: se le puso un identificador.
    case replacementIdAssigned(index: Int)
    case vocabularyEntryDropped(index: Int)
}

public struct Settings: Equatable, Sendable {
    public static let currentVersion = 1
    public var version = Settings.currentVersion
    public var modeKey = "default"
    public var modeName = "Default"      // i18n:no nombre del modo en settings.json, es un dato que se guarda; no sale en pantalla
    public var route = "local"
    public var language = "auto"
    /// F2 «Mis idiomas»: entre cuáles decide el motor el idioma de cada dictado (y de cada tramo). De fábrica, español, italiano e inglés. Vive en `languages`.
    public var languages = Settings.defaultLanguages
    public static let defaultLanguages = ["es", "it", "en"]
    public var cleanupEnabled = true
    public var cleanupPrompt = ""
    public var autocapitalize = false
    public var vocabulary: [String] = []
    public var replacements: [Replacement] = []
    public var hotkey = HotkeySetting()
    public var limits = LimitsSetting()
    public var engine = EngineSetting()
    public var cleanup = CleanupSetting()
    /// «Escribir bien los nombres» y «Quedarse con lo último cuando me rectifico»: encendidos de fábrica. Viven en `style`.
    public var fixNames = true
    public var keepLast = true
    /// Excepciones de nombres («No corregir esto»): lo que se oyó y no debe corregirse más. Viven en `names.exceptions`.
    /// Sitio de lo aprendido de las correcciones del usuario: sus listas irán junto a esta, en `names`.
    public var nameExceptions: [String] = []
    /// Sonidos del dictado: apagados de fábrica.
    public var sounds = SoundsSetting()
    /// Cuánto tiempo se guarda el audio. Un archivo de ajustes que ya existe y no dice nada conserva «siempre» (nada se borra sin que el
    /// usuario lo elija); quien instala de cero empieza con 30 días (`SettingsStore.load`, sin archivo).
    public var audioRetention = AudioRetention.forever
    /// «Aprender de mis correcciones»: encendido de fábrica. Vive en `names.learn`, junto a las excepciones.
    public var learnFromCorrections = true
    /// Lo que la app aprendió sola (palabra, forma mala, fecha). Vive en `names.learned`; el vocabulario y los reemplazos que añadió
    /// siguen siendo los de siempre (`dictionary`), esto solo recuerda cuáles son suyos para marcarlos y quitarlos.
    public var learned: [LearnedEntry] = []
    /// Lo que el usuario quitó de lo aprendido: no se vuelve a aprender solo. Vive en `names.blocked` (claves de `LearnedWords.blockKey`).
    public var learnedBlocked: [String] = []
    /// `migration.importedCleanupPrompt`: la instrucción de limpieza de la app de origen, guardada sin activar. `nil` = no hay.
    public var importedCleanupPrompt: String? = nil
    /// Atajos de voz: «mi firma» → un texto largo. Viven en `voiceShortcuts`.
    public var voiceShortcuts: [VoiceShortcut] = []
    /// «Pegar el último dictado» con un atajo global. Vive en `shortcuts.pasteLast`.
    public var pasteLast = PasteLastSetting()
    /// «Modo privado: no guardar» (ni fila ni audio), apagado de fábrica; «Leer el contexto de la app», encendido de fábrica. Viven en `privacy`.
    public var privateMode = false
    public var readAppContext = true
    /// La instrucción de limpieza de cada categoría de app (`StyleCategory.rawValue` → texto). Vacío o en blanco = usa la general (lo de hoy).
    public var categoryPrompts: [String: String] = [:]
    /// Cómo acaba el texto de cada categoría (`StyleEnding.rawValue`). Falta = `asModel` (lo decide la limpieza, como hoy). Vive en `style.endings`.
    public var categoryEndings: [String: String] = [:]
    public init() {}
}

/// Una cosa que la app aprendió de una corrección. `addedWord`: la palabra la añadió ella al vocabulario (si ya estaba, es del usuario y no
/// se marca). `replacementId`: el reemplazo «malo → bueno» que añadió, si lo hay.
public struct LearnedEntry: Equatable, Sendable {
    public var word: String
    public var from: String?
    public var addedWord: Bool
    public var replacementId: String?
    public var date: Date
    public init(word: String, from: String? = nil, addedWord: Bool, replacementId: String? = nil, date: Date) {
        self.word = word; self.from = from; self.addedWord = addedWord; self.replacementId = replacementId; self.date = date
    }
}

enum LearnedCoding {
    static let formatter: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()

    static func decode(_ item: Any) -> LearnedEntry? {
        guard let d = item as? [String: Any], let word = d["word"] as? String, !word.isEmpty else { return nil }
        let date = (d["date"] as? String).flatMap { formatter.date(from: $0) } ?? Date(timeIntervalSince1970: 0)
        return LearnedEntry(word: word, from: d["from"] as? String, addedWord: (d["addedWord"] as? Bool) ?? true,
                            replacementId: d["replacementId"] as? String, date: date)
    }

    static func encode(_ e: LearnedEntry) -> [String: Any] {
        var d: [String: Any] = ["word": e.word, "addedWord": e.addedWord, "date": formatter.string(from: e.date)]
        if let f = e.from { d["from"] = f }
        if let r = e.replacementId { d["replacementId"] = r }
        return d
    }
}

public struct SettingsLoad: Equatable, Sendable {
    public var settings: Settings
    public var issues: [SettingsIssue]
}

public enum SettingsStore {
    /// Lectura tolerante: cada sustitución se decodifica por separado, una rota se descarta y las demás cargan;
    /// un archivo ilegible arranca con los valores por defecto y lo dice. Nunca lanza.
    /// `assignMissingIds`: una sustitución sin `id` no se descarta; recibe uno **derivado de su contenido** (el mismo en cada lectura y en
    /// cada proceso) y se anota `.replacementIdAssigned`. Lo usa quien luego escribe (`SettingsController`); la lectura de fábrica la descarta.
    public static func load(from url: URL, assignMissingIds: Bool = false) -> SettingsLoad {
        guard let data = try? Data(contentsOf: url) else {
            // Instalación nueva (S1 B-3): sin `settings.json` el audio se guarda 30 días, no para siempre. Un archivo que ya existe, con o sin
            // la clave `audio`, conserva lo suyo (`Settings()` = «siempre», la retención de siempre).
            var factory = Settings(); factory.audioRetention = .days30
            return SettingsLoad(settings: factory, issues: [.missingFile])
        }
        return parse(data, assignMissingIds: assignMissingIds)
    }

    /// Identificador estable de una sustitución sin `id`: SHA-256 de (lo que dices, lo que se escribe, nº de repetición), con forma de UUID.
    static func derivedId(original: String, with: String, occurrence: Int) -> String {
        let h = Array(SHA256.hash(data: Data("sw-replacement\u{1}\(original)\u{1}\(with)\u{1}\(occurrence)".utf8)).prefix(16))
        var b = h; b[6] = (b[6] & 0x0F) | 0x50; b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15])).uuidString
    }

    public static func parse(_ data: Data, assignMissingIds: Bool = false) -> SettingsLoad {
        guard let any = try? JSONSerialization.jsonObject(with: data), let root = any as? [String: Any] else {
            return SettingsLoad(settings: Settings(), issues: [.unreadable])
        }
        var s = Settings()
        var issues: [SettingsIssue] = []

        func str(_ d: [String: Any], _ key: String, _ path: String, _ set: (String) -> Void) {
            guard let v = d[key] else { return }
            if let x = v as? String { set(x) } else { issues.append(.invalidField(path)) }
        }
        func bool(_ d: [String: Any], _ key: String, _ path: String, _ set: (Bool) -> Void) {
            guard let v = d[key] else { return }
            if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { set(n.boolValue) }
            else { issues.append(.invalidField(path)) }
        }
        func num(_ d: [String: Any], _ key: String, _ path: String, range: ClosedRange<Double>? = nil, _ set: (Double) -> Void) {
            guard let v = d[key] else { return }
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), range?.contains(n.doubleValue) ?? true { set(n.doubleValue) }
            else { issues.append(.invalidField(path)) }
        }

        /// Un entero que cabe de verdad; un `1e30` o un `2.5` se descarta con aviso, como cualquier otro campo roto.
        /// Con `range`, un entero que cabe pero es absurdo (`-9e18`) también se descarta con aviso: los plazos se restan después y no deben desbordar.
        func int(_ d: [String: Any], _ key: String, _ path: String, range: ClosedRange<Int>? = nil, _ set: (Int) -> Void) {
            guard let v = d[key] else { return }
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), let i = Int(exactly: n.doubleValue), range?.contains(i) ?? true { set(i) }
            else { issues.append(.invalidField(path)) }
        }

        if let v = root["version"] as? Int {
            s.version = v
            if v > Settings.currentVersion { issues.append(.newerVersion(v)) }
        } else if root["version"] != nil { issues.append(.invalidField("version")) }

        if let raw = root["mode"] {
            if let m = raw as? [String: Any] {
                str(m, "key", "mode.key") { s.modeKey = $0 }
                str(m, "name", "mode.name") { s.modeName = $0 }
                str(m, "route", "mode.route") { s.route = $0 }
                str(m, "language", "mode.language") { s.language = $0 }
                bool(m, "cleanupEnabled", "mode.cleanupEnabled") { s.cleanupEnabled = $0 }
                str(m, "cleanupPrompt", "mode.cleanupPrompt") { s.cleanupPrompt = $0 }
                bool(m, "autocapitalize", "mode.autocapitalize") { s.autocapitalize = $0 }
            } else { issues.append(.invalidField("mode")) }
        }

        if let raw = root["languages"] {                                          // «Mis idiomas»; lista vacía o mal formada = los de fábrica
            if let arr = raw as? [String], !arr.isEmpty { s.languages = Array(NSOrderedSet(array: arr.map { $0.lowercased() })) as? [String] ?? arr }
            else { issues.append(.invalidField("languages")) }
        }

        if let raw = root["dictionary"] {
            if let d = raw as? [String: Any] {
                if let vocab = d["vocabulary"] {
                    if let arr = vocab as? [Any] {
                        for (i, item) in arr.enumerated() {
                            if let t = item as? String { s.vocabulary.append(t) }
                            else { issues.append(.vocabularyEntryDropped(index: i)) }
                        }
                    } else { issues.append(.invalidField("dictionary.vocabulary")) }
                }
                if let reps = d["replacements"] {
                    if let arr = reps as? [Any] {
                        var seen: [String: Int] = [:]
                        for (i, item) in arr.enumerated() {
                            switch decodeReplacement(item, assignMissingIds: assignMissingIds, occurrence: &seen) {
                            case .success(let r, let assigned):
                                s.replacements.append(r)
                                if assigned { issues.append(.replacementIdAssigned(index: i)) }
                            case .failure(let reason): issues.append(.replacementDropped(index: i, reason: reason))
                            }
                        }
                    } else { issues.append(.invalidField("dictionary.replacements")) }
                }
            } else { issues.append(.invalidField("dictionary")) }
        }

        if let raw = root["style"] {
            if let st = raw as? [String: Any] {
                bool(st, "fixNames", "style.fixNames") { s.fixNames = $0 }
                bool(st, "keepLast", "style.keepLast") { s.keepLast = $0 }
                if let c = st["categories"] {
                    if let d = c as? [String: String] { s.categoryPrompts = d } else { issues.append(.invalidField("style.categories")) }
                }
                if let e = st["endings"] {
                    if let d = e as? [String: String] { s.categoryEndings = d.filter { StyleEnding(rawValue: $0.value) != nil } } else { issues.append(.invalidField("style.endings")) }
                }
            } else { issues.append(.invalidField("style")) }
        }
        if let raw = root["names"] {
            if let n = raw as? [String: Any] {
                if let ex = n["exceptions"] {
                    if let arr = ex as? [String] { s.nameExceptions = arr } else { issues.append(.invalidField("names.exceptions")) }
                }
                bool(n, "learn", "names.learn") { s.learnFromCorrections = $0 }
                if let l = n["learned"] {
                    if let arr = l as? [Any] { s.learned = arr.compactMap(LearnedCoding.decode) } else { issues.append(.invalidField("names.learned")) }
                }
                if let b = n["blocked"] {
                    if let arr = b as? [String] { s.learnedBlocked = arr } else { issues.append(.invalidField("names.blocked")) }
                }
            } else { issues.append(.invalidField("names")) }
        }
        if let raw = root["privacy"] {
            if let p = raw as? [String: Any] {
                bool(p, "noSave", "privacy.noSave") { s.privateMode = $0 }
                bool(p, "readContext", "privacy.readContext") { s.readAppContext = $0 }
            } else { issues.append(.invalidField("privacy")) }
        }
        if let raw = root["migration"] {
            if let m = raw as? [String: Any] { str(m, "importedCleanupPrompt", "migration.importedCleanupPrompt") { s.importedCleanupPrompt = $0 } }
            else { issues.append(.invalidField("migration")) }
        }
        if let raw = root["hotkey"] {
            if let h = raw as? [String: Any] {
                int(h, "keyCode", "hotkey.keyCode") { s.hotkey.keyCode = $0 }
                int(h, "deviceMask", "hotkey.deviceMask", range: HotkeySetting.maskRange) { s.hotkey.deviceMask = $0 }
            } else { issues.append(.invalidField("hotkey")) }
        }
        decodeF3a(root, into: &s, issues: &issues)
        if let raw = root["sounds"] {
            if let o = raw as? [String: Any] { bool(o, "enabled", "sounds.enabled") { s.sounds.enabled = $0 } }
            else { issues.append(.invalidField("sounds")) }
        }
        if let raw = root["audio"] {
            if let o = raw as? [String: Any] {
                // Un valor que no se entiende deja el de fábrica (guardar siempre), nunca uno que borre.
                str(o, "retention", "audio.retention") { if let r = AudioRetention(rawValue: $0) { s.audioRetention = r } else { issues.append(.invalidField("audio.retention")) } }
            } else { issues.append(.invalidField("audio")) }
        }
        if let raw = root["limits"] {
            if let l = raw as? [String: Any] {
                num(l, "diskDropGB", "limits.diskDropGB", range: LimitsSetting.diskDropRange) { s.limits.diskDropGB = $0 }
                num(l, "diskWindowSec", "limits.diskWindowSec", range: LimitsSetting.diskWindowRange) { s.limits.diskWindowSec = $0 }
                num(l, "minFreeGiB", "limits.minFreeGiB", range: LimitsSetting.minFreeRange) { s.limits.minFreeGiB = $0 }
            } else { issues.append(.invalidField("limits")) }
        }
        if let raw = root["engine"] {
            if let e = raw as? [String: Any] {
                int(e, "restartMax", "engine.restartMax", range: EngineSetting.restartMaxRange) { s.engine.restartMax = $0 }
                num(e, "restartWindowSec", "engine.restartWindowSec", range: EngineSetting.restartWindowRange) { s.engine.restartWindowSec = $0 }
                num(e, "requestTimeoutSec", "engine.requestTimeoutSec", range: EngineSetting.requestTimeoutRange) { s.engine.requestTimeoutSec = $0 }
            } else { issues.append(.invalidField("engine")) }
        }
        if let raw = root["cleanup"] {
            if let c = raw as? [String: Any] {
                int(c, "maxMs", "cleanup.maxMs", range: CleanupSetting.msRange) { s.cleanup.maxMs = $0 }
                int(c, "ceilingMs", "cleanup.ceilingMs", range: CleanupSetting.msRange) { s.cleanup.ceilingMs = $0 }
                int(c, "pasteReserveMs", "cleanup.pasteReserveMs", range: CleanupSetting.msRange) { s.cleanup.pasteReserveMs = $0 }
                bool(c, "prefixCache", "cleanup.prefixCache") { s.cleanup.prefixCache = $0 }
                if let only = c["onlyFor"] {
                    if let arr = only as? [String] { s.cleanup.onlyFor = arr } else { issues.append(.invalidField("cleanup.onlyFor")) }
                }
            } else { issues.append(.invalidField("cleanup")) }
        }
        return SettingsLoad(settings: s, issues: issues)
    }

    private enum Decoded { case success(Replacement, assignedId: Bool), failure(String) }

    private static func decodeReplacement(_ item: Any, assignMissingIds: Bool, occurrence: inout [String: Int]) -> Decoded {
        guard let d = item as? [String: Any] else { return .failure("not_object") }
        let id = d["id"] as? String
        if (id ?? "").isEmpty, !assignMissingIds { return .failure("missing_id") }
        guard let original = d["original"] as? String, !original.isEmpty else { return .failure("missing_original") }
        guard let with = d["with"] as? String else { return .failure("missing_with") }
        if let id, !id.isEmpty { return .success(Replacement(id: id, original: original, with: with), assignedId: false) }
        let key = original + "\u{1}" + with
        let n = occurrence[key, default: 0]; occurrence[key] = n + 1
        return .success(Replacement(id: derivedId(original: original, with: with, occurrence: n), original: original, with: with), assignedId: true)
    }

    /// Escritura atómica, modo 600. **Nunca escribe una sustitución sin `id`** (trampa conocida de otras apps):
    /// si alguna llega vacía se le asigna un UUID nuevo antes de escribir.
    public static func save(_ settings: Settings, to url: URL) throws {
        var s = settings
        s.replacements = s.replacements.map { r in
            var r = r; if r.id.isEmpty { r.id = UUID().uuidString }; return r
        }
        let obj = knownObject(for: s)   // una sola forma de escribir: `save` y el controlador no pueden divergir
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        let lock = try FileLock.acquire(SettingsFiles.lockURL(url))
        defer { lock.release() }
        try SettingsFiles.writeAtomically(data, to: url, replacing: true)
    }
}

/// Un banco que usa el vocabulario o la instrucción de limpieza de una copia de ajustes **no corre «con
/// sesgo» sobre nada**: si el archivo no existe, no se lee o trae 0 términos (o 0 de instrucción), falla en voz alta.
public enum BenchInputError: Error, Equatable, CustomStringConvertible {
    case missingFile, unreadable, noVocabulary, noCleanupPrompt
    public var description: String {
        switch self {
        case .missingFile: return "la copia de ajustes no existe"      // i18n:no mensaje de la herramienta de banco (consola), no sale en la app
        case .unreadable: return "la copia de ajustes no es legible"   // i18n:no consola del banco
        case .noVocabulary: return "la copia de ajustes trae 0 términos de vocabulario"   // i18n:no consola del banco
        case .noCleanupPrompt: return "la copia de ajustes trae 0 caracteres de instrucción de limpieza"   // i18n:no consola del banco
        }
    }
}

public extension SettingsStore {
    static func loadForBench(from url: URL, needVocabulary: Bool = false, needCleanupPrompt: Bool = false) throws -> Settings {
        let r = load(from: url)
        if r.issues.contains(.missingFile) { throw BenchInputError.missingFile }
        if r.issues.contains(.unreadable) { throw BenchInputError.unreadable }
        if needVocabulary && r.settings.vocabulary.isEmpty { throw BenchInputError.noVocabulary }
        if needCleanupPrompt && r.settings.cleanupPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw BenchInputError.noCleanupPrompt }
        return r.settings
    }
}
