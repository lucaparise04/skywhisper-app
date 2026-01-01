import Foundation

/// Textos de la interfaz en español, italiano e inglés. `L("home.title")` busca la clave en la tabla que da su primer
/// segmento (`home` → `Home.strings` / `Home.stringsdict`) del idioma elegido. Un archivo por idioma y área: cada fase añade la suya.
///
/// Dentro de un `.app` NO se usa `Bundle.module` (revienta con `fatalError` si falta el paquete): el paquete se busca en
/// `Contents/Resources` y, si falta, `L` devuelve la clave entre `⟦ ⟧` y lo anota en el error estándar. Solo en pruebas y en
/// `swift run` se cae a `Bundle.module`.
public enum L10n {
    /// Idiomas que la app trae. El orden importa: si ninguna preferencia del Mac coincide, gana el primero (inglés).
    public static let supported = ["en", "es", "it"]
    public static let fallback = "en"

    // MARK: Elección del idioma

    private static let lock = NSLock()
    private nonisolated(unsafe) static var override: String?
    private nonisolated(unsafe) static var forced: String?
    private nonisolated(unsafe) static var recorded: [String]?
    private nonisolated(unsafe) static var reported = Set<String>()

    /// El idioma de la interfaz ahora mismo: `en`, `es`, `it` o `pseudo`.
    /// Orden: `withLanguage` → `SW_IDIOMA` / `--idioma` (solo con `-DSW_E2E`) → `es` dentro de XCTest → el orden de idiomas del Mac.
    public static var current: String {
        lock.lock(); let o = override ?? forced; lock.unlock()
        if let o { return o }
        #if SW_E2E
        if let e = ProcessInfo.processInfo.environment["SW_IDIOMA"], let l = normalize(e) { return l }
        #endif
        if isUnderXCTest { return "es" }
        return resolve(preferred: nil)
    }

    /// Un idioma preferido (`it-CH`, `pt-BR`, `zh-Hans`…) → el que la app trae o el inglés. `preferred` nil = el del Mac.
    public static func resolve(preferred: [String]?) -> String {
        Bundle.preferredLocalizations(from: supported, forPreferences: preferred).first(where: supported.contains) ?? fallback
    }

    private static func normalize(_ s: String) -> String? {
        let l = s.lowercased()
        if l == "pseudo" { return "pseudo" }
        return supported.first { l == $0 || l.hasPrefix($0 + "-") || l.hasPrefix($0 + "_") }
    }

    private static var isUnderXCTest: Bool {
        NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    /// Ejecuta `body` con la interfaz en `language` (`es`, `it`, `en` o `pseudo`). Para pruebas; no es reentrante entre hilos.
    @discardableResult
    public static func withLanguage<T>(_ language: String, _ body: () throws -> T) rethrows -> T {
        lock.lock(); let previous = override; override = normalize(language) ?? language; lock.unlock()
        defer { lock.lock(); override = previous; lock.unlock() }
        return try body()
    }

    /// Fija el idioma para todo el proceso (`--idioma` de las capturas sin pantalla). Idioma desconocido → `false` y no cambia nada.
    @discardableResult
    public static func force(language: String) -> Bool {
        guard let l = normalize(language) else { return false }
        lock.lock(); forced = l; lock.unlock(); return true
    }

    public static var locale: Locale { Locale(identifier: current == "pseudo" ? fallback : current) }

    // MARK: Búsqueda

    private static let resources: Bundle? = {
        if let u = Bundle.main.resourceURL?.appendingPathComponent("SkyWhisper_SkyWhisperCore.bundle"), let b = Bundle(url: u) { return b }
        if Bundle.main.bundlePath.hasSuffix(".app") { return nil }   // dentro de un .app nunca se toca Bundle.module
        return Bundle.module
    }()

    /// ¿Está el paquete de textos? (la verificación del `.app` y las pruebas lo preguntan).
    public static var hasResources: Bool { resources != nil }
    public static var resourcesBundle: Bundle? { resources }

    /// La tabla de una clave: lo que va antes del primer punto, con mayúscula inicial (`home.title` → `Home`).
    static func table(of key: String) -> String {
        let head = key.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? key
        return head.prefix(1).uppercased() + head.dropFirst()
    }

    private static func bundle(for language: String) -> Bundle? {
        resources?.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
    }

    /// El texto crudo de una clave en un idioma, o nil si no está (sin `⟦ ⟧`, sin registrar). Lo usan el catálogo y las pruebas.
    static func raw(_ key: String, language: String) -> String? {
        guard let b = bundle(for: language) else { return nil }
        let marker = "\u{0}missing"
        let s = b.localizedString(forKey: key, value: marker, table: table(of: key))
        return s == marker ? nil : s
    }

    /// El texto de `key` si la tabla lo trae (en el idioma actual o en el de respaldo), o nil si no (sin `⟦ ⟧` y sin anotar nada). Para claves
    /// que se arman con un código (las frases de Registros): un código sin frase se enseña tal cual.
    public static func lookup(_ key: String) -> String? {
        let lang = current
        guard raw(key, language: lang == "pseudo" ? fallback : lang) != nil || raw(key, language: fallback) != nil else { return nil }
        return string(key)
    }

    /// El texto de `key` en el idioma actual. Falta la clave o el paquete → `⟦clave⟧` (y se anota una vez).
    public static func string(_ key: String) -> String {
        let lang = current
        lock.lock(); if !Self.isUnpainted(key) { recorded?.append(key) }; lock.unlock()
        let found = raw(key, language: lang == "pseudo" ? fallback : lang) ?? raw(key, language: fallback)
        guard let text = found else { report(key); return "⟦\(key)⟧" }
        return lang == "pseudo" ? pseudo(text) : text
    }

    /// Con argumentos (`%@`, `%d`, `%lld`, `%1$@`) y, si la clave está en un `.stringsdict`, su plural según el idioma.
    public static func string(_ key: String, _ args: [CVarArg]) -> String {
        let format = string(key)
        if format.hasPrefix("⟦") { return format }
        let lang = current
        // `pseudo` envuelve el texto entre corchetes: eso rompe las variables de plural (`%#@count@`), que solo se resuelven en la cadena sin envolver.
        // Se da formato al inglés y se envuelve después.
        if lang == "pseudo", let english = raw(key, language: fallback) { return pseudo(String(format: english, locale: Locale(identifier: fallback), arguments: args)) }
        return String(format: format, locale: Locale(identifier: lang == "pseudo" ? fallback : lang), arguments: args)
    }

    private static func report(_ key: String) {
        lock.lock(); let isNew = reported.insert(key).inserted; lock.unlock()
        if isNew { FileHandle.standardError.write(Data("L10n: falta el texto «\(key)» (paquete \(hasResources ? "sin esa clave" : "ausente"))\n".utf8)) }   // i18n:no mensaje a la consola de quien desarrolla, no sale en pantalla
    }

    /// `pseudo`: el inglés entre corchetes y un 30 % más largo; lo que se ve sin corchetes no pasó por `L`.
    static func pseudo(_ s: String) -> String {
        let extra = String(repeating: "·", count: max(1, Int((Double(s.count) * 0.3).rounded(.up))))
        return "[" + s + extra + "]"
    }

    // MARK: Registrador de claves (capturas sin pantalla)

    /// Las claves que no salen en una captura: las de accesibilidad (`….a11y…`, lo que lee VoiceOver) y las ayudas que solo aparecen al pasar el ratón (`.help(…)`).
    /// Ojo: «help» en el nombre NO basta (`paste.help`, `settings.mic.help`, `voice.help`… son subtítulos que sí se ven); por eso las ayudas se listan una a una, y
    /// una prueba (`I18nA5Tests.testTooltipListMatchesTheCode`) las compara con cada `.help(L("…"))` del código.
    static let tooltipOnly: Set<String> = ["library.row.pending.help", "library.row.clip.help", "library.row.recovered.help", "dictionary.help.learned", "dictionary.help.outside"]

    static func isUnpainted(_ key: String) -> Bool {
        tooltipOnly.contains(key) || key.lowercased().split(separator: ".").contains { $0.contains("a11y") }
    }

    public static func startRecording() { lock.lock(); recorded = []; lock.unlock() }
    public static func stopRecording() -> [String] { lock.lock(); defer { recorded = nil; lock.unlock() }; return recorded ?? [] }

    // MARK: Formatos del idioma

    /// «1.038» / «1.038» / «1,038»: los tres agrupan de 3 en 3 desde 4 cifras. El locale es/it real solo agrupa desde 5 (mínimo de
    /// dígitos de agrupación de CLDR), así que se usa el de cada familia de separadores: punto (de_DE) o coma (en_US).
    public static func number(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.usesGroupingSeparator = true; f.groupingSize = 3
        f.locale = Locale(identifier: current == "en" || current == "pseudo" ? "en_US" : "de_DE")
        return f.string(from: NSNumber(value: n)) ?? String(n)
    }

    /// El plural del idioma con el número agrupado: «1.038 dictados» / «1,038 dictations». La clave va en un `.stringsdict` con `%lld`.
    public static func counted(_ key: String, _ n: Int) -> String {
        let s = string(key, [n])
        return n >= 1000 && !s.hasPrefix("⟦") ? s.replacingOccurrences(of: String(n), with: number(n)) : s
    }

    /// «1,2» / «1.2»: el separador decimal del idioma (es y it, coma; en, punto).
    public static func decimal(_ x: Double, digits: Int = 1) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: current == "en" || current == "pseudo" ? "en_US" : current == "it" ? "it_IT" : "es_ES")
        f.minimumFractionDigits = digits; f.maximumFractionDigits = digits
        return f.string(from: NSNumber(value: x)) ?? String(x)
    }

    /// Una fecha con la plantilla del idioma: `es`, `it` y `en` (el resto, como `en`). El nombre del mes y del día siguen el idioma elegido.
    public static func date(_ date: Date, es: String, it: String? = nil, en: String, calendar: Calendar = .current) -> String {
        let pattern: String
        switch current { case "es": pattern = es; case "it": pattern = it ?? es; default: pattern = en }
        let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = pattern
        return f.string(from: date)
    }

    /// Día completo: «Viernes 11 de septiembre» / «Venerdì 11 settembre» / «Friday, September 11». Solo el nombre del día y del mes
    /// siguen el idioma; el orden lo fija esta tabla.
    public static func fullDay(_ date: Date, calendar: Calendar = .current) -> String {
        let pattern: String
        switch current { case "es": pattern = "EEEE d 'de' MMMM"; case "it": pattern = "EEEE d MMMM"; default: pattern = "EEEE, MMMM d" }
        let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = pattern
        let s = f.string(from: date)
        return s.prefix(1).uppercased() + s.dropFirst()
    }
}

/// El texto de una clave en el idioma de la interfaz. Siempre `Text(L("…"))` o `Text(verbatim: L("…"))`, nunca `Text("literal")`.
public func L(_ key: String) -> String { L10n.string(key) }
/// Con argumentos y plurales: `L("home.dictations", count)`.
public func L(_ key: String, _ args: CVarArg...) -> String { L10n.string(key, args) }
/// Plural con el número agrupado: `Lcount("dictionary.words", 1038)` → «1.038 palabras».
public func Lcount(_ key: String, _ n: Int) -> String { L10n.counted(key, n) }
