import Foundation

/// Textos de la Biblioteca en el idioma de la interfaz: días, horas, duraciones, idioma y el origen de cada dictado. Calendario y reloj
/// inyectados: las pruebas no dependen de la zona horaria ni de la fecha del equipo.
public struct LibraryFormat: Sendable {
    public var calendar: Calendar
    public var now: @Sendable () -> Date
    /// La región de la Mac: de ella sale si el reloj es de 12 h o de 24 h. Los nombres de meses y días siguen el idioma de la app, no la región.
    public var region: Locale
    /// El idioma de la interfaz en el momento de formatear (no se guarda: las pruebas lo cambian con `L10n.withLanguage`).
    private var locale: Locale { L10n.locale }

    public init(calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }, region: Locale = .current) {
        var c = calendar; c.locale = L10n.locale; self.calendar = c; self.now = now; self.region = region
    }

    private func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter(); f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = pattern; return f
    }

    /// Clave de día en formato máquina (año-mes-día): no es texto que se vea, no sigue el idioma.
    public func dayKey(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
    /// «2:59», «13:41» / «1:41 PM»: la misma hora en la lista, la fila abierta y la tarjeta de Inicio. El reloj (12 h o 24 h) lo da la región de la Mac; «p. m.»/«PM» y los números, el idioma de la app.
    public func time(_ d: Date) -> String { Self.time(d, calendar: calendar, region: region) }

    /// Lo mismo sin una instancia: la tarjeta de Inicio (`HomeModel.lastMeta`) pinta la hora con esta misma regla.
    public static func time(_ d: Date, calendar: Calendar, region: Locale = .current) -> String {
        let f = DateFormatter(); f.locale = L10n.locale; f.calendar = calendar; f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(usesTwelveHourClock(region) ? "hmm" : "Hmm"); return f.string(from: d)
    }

    /// ¿La región pide reloj de 12 h? («j» es la hora que prefiere el sistema: respeta también el ajuste «reloj de 24 horas» de la Mac.)
    static func usesTwelveHourClock(_ region: Locale) -> Bool {
        (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: region) ?? "").contains("a")
    }

    private func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// «Hoy», «Ayer», «Viernes 11 de septiembre» / «Venerdì 11 settembre» / «Friday, September 11» (con el año si no es el actual).
    public func dayTitle(_ d: Date) -> String {
        let today = calendar.startOfDay(for: now())
        let day = calendar.startOfDay(for: d)
        if day == today { return L("daterange.today") }
        if let y = calendar.date(byAdding: .day, value: -1, to: today), day == y { return L("daterange.yesterday") }
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: today)
        return capitalized(sameYear
            ? L10n.date(d, es: "EEEE d 'de' MMMM", it: "EEEE d MMMM", en: "EEEE, MMMM d", calendar: calendar)
            : L10n.date(d, es: "EEEE d 'de' MMMM 'de' yyyy", it: "EEEE d MMMM yyyy", en: "EEEE, MMMM d, yyyy", calendar: calendar))
    }

    /// «Hoy a las 13:41» / «Oggi, 13:41» / «Today at 1:41 PM».
    public func when(_ d: Date) -> String { L("library.when", dayTitle(d), time(d)) }

    /// «12,4 s» · «1 min 05 s» (la coma o el punto decimal son los del idioma).
    public func duration(ms: Int) -> String {
        if ms < 60_000 { return L("library.duration.sec", L10n.decimal(Double(ms) / 1000)) }
        let s = Int((Double(ms) / 1000).rounded())
        return L("library.duration.min", s / 60, s % 60)
    }

    /// `m:ss` del reproductor.
    public static func clock(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded())); return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    /// El idioma de una fila como lo guarda el motor: «es», «it», «es + it» (un dictado mezclado); sin idioma, «Desconocido» / «Unknown» / «Sconosciuta» (nunca uno inventado).
    /// Un código raro (`xx`) sale tal cual, en minúscula, en la fila y en la ficha: las dos usan esta misma función.
    public static func languageTag(_ code: String?) -> String {
        let parts = (code ?? "").split(separator: "+").map { String($0.split(separator: "-").first ?? $0).trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return parts.isEmpty ? L("library.unknown") : parts.joined(separator: " + ")
    }

    public func language(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return L("library.unknown") }
        let base = String(code.split(separator: "-").first ?? Substring(code))
        guard let name = locale.localizedString(forLanguageCode: base) else { return code }
        return capitalized(name)
    }

    /// Cómo llegó el dictado: lo que dice la fila abierta bajo la hora.
    public func origin(source: String) -> String {
        switch source {
        case "migrated": return L("library.origin.migrated")
        case "recovered": return L("library.origin.recovered")
        default: return L("library.origin.native")
        }
    }

    /// El día desde el que la app de origen guardaba el audio de cada dictado (antes de él, de lo importado solo queda el texto).
    public static let importedAudioSince: DateComponents = DateComponents(year: 2026, month: 11, day: 26)

    /// La nota cuando la fila no tiene audio: «La app de origen no guardaba el audio antes del 26 de noviembre…» solo vale para lo importado y
    /// anterior a esa fecha; un dictado de diciembre sin audio se explica de otra forma.
    public func missingAudioNote(source: String, createdAt: Date) -> String {
        if source == "migrated", let cut = calendar.date(from: Self.importedAudioSince), createdAt < cut {
            return L("library.audio.old")
        }
        return L("library.audio.none")
    }

    /// «Tardó en pegarse»: `timingsJson.releaseToText`; migrados «Sin medir»; recuperados «No se pegó».
    public func pasteDelay(source: String, timingsJson: String?) -> String {
        if source == "recovered" { return L("library.paste.none") }
        if let j = timingsJson, let d = j.data(using: .utf8), let t = try? JSONDecoder().decode(Timings.self, from: d), let ms = t.releaseToText {
            return duration(ms: ms)
        }
        return L("library.paste.unmeasured")
    }

    /// Recuento con separador de miles: «1.019», «10.248» (el mismo formato que Inicio y Registros: `Spanish.group`).
    public func count(_ n: Int) -> String { Spanish.group(n) }

    public func dictations(_ n: Int) -> String { Lcount("library.dictations", n) }
}
