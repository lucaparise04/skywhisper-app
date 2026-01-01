import Foundation
import SkyWhisperCore

/// `SkyWhisper idioma-prueba [clave…]`: escribe el idioma que eligió la app y los textos de las claves (por omisión, los seis apartados) y
/// el texto del permiso del micrófono tal como lo leería el sistema. Lo usa `scripts/i18n/verificar.sh app` sobre el `.app` armado, con
/// `-AppleLanguages "(it)"`. No abre ventana ni toca datos. Salida: líneas `clave<TAB>texto`; con el paquete ausente, `⟦clave⟧`.
enum IdiomaPrueba {
    static func run(_ argv: [String]) -> Int32 {
        let keys = argv.filter { !$0.hasPrefix("-") && !$0.hasPrefix("(") }
        print("idioma\t\(L10n.current)")
        print("paquete\t\(L10n.hasResources ? "si" : "no")")
        for k in keys.isEmpty ? AppSection.allCases.map({ "section.\($0.rawValue)" }) : keys { print("\(k)\t\(L(k))") }
        print("NSMicrophoneUsageDescription\t\(Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String ?? "")")
        return 0
    }
}
