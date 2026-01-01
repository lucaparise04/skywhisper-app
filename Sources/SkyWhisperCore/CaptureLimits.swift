import Foundation

/// Los textos del tope de duración: el aviso un minuto antes y el del propio límite.
enum DurationLimit {
    /// «5 minutos» / «45 secondi»: el plural del idioma, en minutos si es un número redondo.
    private static func amount(_ r: Int) -> (text: String, isOne: Bool) {
        (r >= 60 && r % 60 == 0) ? (Lcount("settings.limit.minutes", r / 60), r / 60 == 1) : (Lcount("settings.limit.seconds", r), r == 1)
    }

    static func warning(remainingSec: Double) -> String {
        let a = amount(Int(remainingSec.rounded()))
        return L(a.isOne ? "settings.limit.remainingOne" : "settings.limit.remainingMany", a.text)
    }

    static func reached(maxSec: Double) -> String { L("settings.limit.reached", amount(Int(maxSec.rounded())).text) }
}

enum DiskFull {
    /// El disco se llenó a media grabación: se pega lo que se pudo guardar y se dice que falta el final (habla del disco, no del micrófono).
    static var truncatedMessage: String { L("settings.limit.disk") }
}
