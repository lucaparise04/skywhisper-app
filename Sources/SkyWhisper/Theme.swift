import SwiftUI
import AppKit
import CoreText

/// Paleta de la dirección C · Cielo (elegida por el usuario el 15-dic). Origen: `design/d0-direcciones/NOTAS.md` (sección «C · Cielo») y
/// `direcciones.html` (clases `.t-C.t-light` / `.t-C.t-dark`).
enum Theme {
    static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, opacity: a)
    }
    static func nsHex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: a)
    }

    // MARK: Píldora
    static func glass(_ dark: Bool) -> Color { dark ? hex(0x1c1f28, 0.78) : hex(0xfafdff, 0.82) }
    static func text(_ dark: Bool) -> Color { dark ? hex(0xffffff) : hex(0x0b1b3f) }
    static func secondary(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.72) : hex(0x0b1b3f, 0.66) }
    static func ok(_ dark: Bool) -> Color { dark ? hex(0x56e1e9) : hex(0x0a8b9c) }
    static func error(_ dark: Bool) -> Color { dark ? hex(0xff6b70) : hex(0xd9363e) }
    /// Filo de luz del borde de la píldora (`--pill-line`) y brillo superior (`--pill-hi`).
    static func pillLine(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.12) : hex(0xffffff, 0.75) }
    static func pillHighlight(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.14) : hex(0xffffff, 0.9) }
    static func pillHairline(_ dark: Bool) -> Color { dark ? hex(0x000000, 0.5) : hex(0x000000, 0.1) }

    /// Onda: cian → azul → índigo → lila → rosa (de la primera barra a la última).
    static func waveStops(_ dark: Bool) -> [UInt32] {
        dark ? [0x3ff0ff, 0x4f86ff, 0x7a6cff, 0xc06bff, 0xff86e6] : [0x00b4dc, 0x2f6df5, 0x5b58eb, 0xa54cf5, 0xd659e8]
    }
    /// Color de la barra `i` de `n`: rampa lineal entre las cinco paradas (igual que `ramp()` del prototipo).
    static func waveColor(_ dark: Bool, index i: Int, of n: Int) -> Color {
        let c = waveStops(dark), t = n > 1 ? Double(i) / Double(n - 1) : 0
        let x = min(Double(c.count - 1) - 1e-6, max(0, t * Double(c.count - 1))), k = Int(x), f = x - Double(k)
        func ch(_ v: UInt32, _ s: UInt32) -> Double { Double((v >> s) & 0xff) }
        func m(_ s: UInt32) -> Double { (ch(c[k], s) + (ch(c[k + 1], s) - ch(c[k], s)) * f).rounded() / 255 }
        return Color(.sRGB, red: m(16), green: m(8), blue: m(0), opacity: 1)
    }
    /// Rayo pequeño de la píldora (`MINI.C`): degradado vertical.
    static func miniBoltStops(_ dark: Bool) -> [Color] {
        dark ? [hex(0x3ff0ff), hex(0x7d9bff), hex(0xff86e6)] : [hex(0x00a9d6), hex(0x5b58eb), hex(0xc84fe0)]
    }

    // MARK: Ventana principal. Los pares claro/oscuro son los medidos en el diseño (contraste ≥ 4,5:1).
    // Ojo: `error`, `text`, `secondary` y `ok` de arriba son los de la PÍLDORA; los de la ventana son `errorText`, `label`…
    static func label(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.92) : hex(0x000000, 0.86) }
    static func labelSecondary(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.66) : hex(0x000000, 0.60) }
    static func windowBackground(_ dark: Bool) -> Color { dark ? hex(0x1c1e24) : hex(0xffffff) }
    /// Cajas de formulario y tarjetas.
    static func group(_ dark: Bool) -> Color { dark ? hex(0x25282f) : hex(0xf4f9fa) }
    /// Campos de texto.
    static func field(_ dark: Bool) -> Color { dark ? hex(0x17191e) : hex(0xffffff) }
    static func line(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.11) : hex(0x000000, 0.10) }
    static func lineSoft(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.075) : hex(0x000000, 0.065) }
    /// Botones normales, menús, segmentos, buscador · al pasar el ratón.
    static func fill(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.085) : hex(0x000000, 0.055) }
    static func fillStrong(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.14) : hex(0x000000, 0.09) }
    /// Botón principal (texto blanco) y botón Escuchar.
    static func accent(_ dark: Bool) -> Color { dark ? hex(0x0b7f8e) : hex(0x087c8b) }
    static func accentPressed(_ dark: Bool) -> Color { dark ? hex(0x0a7380) : hex(0x066b78) }
    /// Enlaces, iconos de la barra lateral y de ayuda.
    static func accentText(_ dark: Bool) -> Color { dark ? hex(0x7be6ee) : hex(0x07697a) }
    /// Interruptores (`switchOn`), barra de hoy, cupo · barras de los otros días.
    static func control(_ dark: Bool) -> Color { dark ? hex(0x14a9b8) : hex(0x0b97a8) }
    static func controlSoft(_ dark: Bool) -> Color { dark ? hex(0x14a9b8, 0.42) : hex(0x0b97a8, 0.30) }
    static func switchOn(_ dark: Bool) -> Color { control(dark) }
    static func switchOff(_ dark: Bool) -> Color { dark ? hex(0xffffff, 0.18) : hex(0x000000, 0.16) }
    /// Fila elegida, apartado elegido (oscuro), menú con valor puesto.
    static func selection(_ dark: Bool) -> Color { hex(0x56e1e9, dark ? 0.19 : 0.32) }
    static func selectionText(_ dark: Bool) -> Color { dark ? hex(0xd8fbfd) : hex(0x0a2353) }
    static func selectionIcon(_ dark: Bool) -> Color { dark ? hex(0x56e1e9) : hex(0x087c8b) }
    /// Resaltado de la búsqueda.
    static func searchMark(_ dark: Bool) -> Color { hex(0x56e1e9, dark ? 0.34 : 0.50) }
    /// Título y lema sobre el cielo de Inicio, nombre del pie.
    static func navy(_ dark: Bool) -> Color { dark ? hex(0xf3fdfe) : hex(0x0a2353) }
    static func navySecondary(_ dark: Bool) -> Color { dark ? hex(0xebfafd, 0.82) : hex(0x0a2353, 0.80) }
    /// Palabras que quitó la limpieza.
    static func voice(_ dark: Bool) -> Color { dark ? hex(0xbdb5ff) : hex(0x4f46cf) }
    static func voiceFill(_ dark: Bool) -> Color { dark ? hex(0x8c82ff, 0.19) : hex(0x5b58eb, 0.11) }
    /// Errores de Registros, «ya está en la lista» (texto) y su fondo.
    static func errorText(_ dark: Bool) -> Color { dark ? hex(0xff8087) : hex(0xc4262e) }
    static func errorFill(_ dark: Bool) -> Color { dark ? hex(0xff6b70, 0.14) : hex(0xd9363e, 0.10) }
    /// Permiso que falta, campo seguro, reemplazo ilegible, sin micrófono, cupo pasado.
    static func warning(_ dark: Bool) -> Color { dark ? hex(0xffc46b) : hex(0x9a5b00) }
    static func warningFill(_ dark: Bool) -> Color { dark ? hex(0x3a3020) : hex(0xfff4dd) }
    static func warningIcon(_ dark: Bool) -> Color { dark ? hex(0xffb340) : hex(0xc77700) }
    /// Foco del teclado (3 pt).
    static func focusRing(_ dark: Bool) -> Color { dark ? hex(0x56e1e9, 0.42) : hex(0x0b97a8, 0.42) }
    /// Tinte opcional del vidrio de la barra lateral (arriba → abajo).
    static func sidebarTint(_ dark: Bool) -> [Color] {
        dark ? [hex(0x203e4c, 0.74), hex(0x1b2c36, 0.72)] : [hex(0xdef7fb, 0.74), hex(0xcbf1f8, 0.66)]
    }

    // MARK: Cielo de Inicio (decoración, sin datos)
    /// Degradado vertical de 350 pt, fundido a transparente desde el 62 %. `cloudy` = falta un permiso.
    static func skyStops(_ dark: Bool, cloudy: Bool) -> [Gradient.Stop] {
        let c: [UInt32]
        switch (dark, cloudy) {
        case (false, false): c = [0x8ddff0, 0xb6ecf5, 0xe1f7fb, 0xffffff]
        case (true, false): c = [0x0d4a64, 0x10384b, 0x182931, 0x1c1e24]
        case (false, true): c = [0xb3c3ce, 0xcbd7de, 0xe8eef1, 0xffffff]
        case (true, true): c = [0x333c44, 0x2c333a, 0x23272d, 0x1c1e24]
        }
        return zip([0.0, 0.34, 0.68, 1.0], c).map { Gradient.Stop(color: hex($0.1), location: $0.0) }
    }
    static func sun(_ dark: Bool) -> Color { dark ? hex(0x56e1e9, 0.16) : hex(0xffffff, 0.90) }
    static func cloud(_ dark: Bool) -> Color { dark ? hex(0x8cdcf0, 0.07) : hex(0xffffff, 0.85) }
    static let skyHeight: CGFloat = 350

    // MARK: Medidas (NOTAS.md «Para quien construya la app»)
    static let pillHeight: CGFloat = 46
    static let barCount = 26
    static let barWidth: CGFloat = 3
    static let barGap: CGFloat = 2.5
    static let textSize: CGFloat = 13.5

    /// Medidas de la ventana principal.
    enum Metrics {
        static let windowSize = CGSize(width: 980, height: 640)
        static let windowMin = CGSize(width: 860, height: 560)
        /// La barra lateral es un panel flotante: separado 8 de los bordes, 196 de ancho; el contenido empieza en x = 212.
        static let sidebarInset: CGFloat = 8
        static let sidebarPanelWidth: CGFloat = 196
        static let sidebarRadius: CGFloat = 16
        static let contentLeft: CGFloat = 212
        /// A partir de aquí la lectura se pasa de ancha: los bloques de la fila abierta dejan de estirarse.
        static let readingWidth: CGFloat = 680
        static let boxRadius: CGFloat = 14
        static let boxRowMin: CGFloat = 48
        static let boxGap: CGFloat = 16
        static let buttonHeight: CGFloat = 26
        static let buttonRadius: CGFloat = 7
        static let bigButtonHeight: CGFloat = 32
        static let searchHeight: CGFloat = 32
        static let headerHeight: CGFloat = 60
        static let libraryListWidth: CGFloat = 322
        static let libraryRowHeight: CGFloat = 58
        static let libraryDayHeader: CGFloat = 32
        static let contentLeading: CGFloat = 22
    }

    // MARK: Tipografía de marca: Righteous (OFL), cargada desde el paquete, solo para este proceso
    private static let fontsRegistered: Bool = {
        let dirs = [Bundle.main.resourceURL?.appendingPathComponent("Fonts"),   // i18n:no nombre de una carpeta, no texto
                    URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("assets/fonts")]
        for d in dirs.compactMap({ $0 }) {
            let f = d.appendingPathComponent("Righteous-Regular.ttf")
            if FileManager.default.fileExists(atPath: f.path) {
                return CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
            }
        }
        return false
    }()

    /// Righteous si está en el paquete; si no, la fuente redondeada del sistema (nunca falla).
    static func brandFont(size: CGFloat) -> Font {
        if fontsRegistered, NSFont(name: "Righteous-Regular", size: size) != nil { return .custom("Righteous-Regular", size: size) }
        return .system(size: size, weight: .semibold, design: .rounded)
    }
    static var brandFontLoaded: Bool { fontsRegistered && NSFont(name: "Righteous-Regular", size: 12) != nil }
}
