import Foundation

/// Apps de terminal que se conocen (por su identificador de paquete). Un texto largo pegado de golpe en una terminal puede llegar cortado o
/// desordenado al programa que escucha (un agente, un editor): ahí el texto se pega en trozos.
public enum TerminalApps {
    public static let bundleIDs: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "dev.warp.Warp", "net.kovidgoyal.kitty",
        "com.github.wez.wezterm", "org.alacritty", "io.alacritty", "com.mitchellh.ghostty", "co.zeit.hyper", "org.tabby",
        "com.raphaelamorim.rio", "com.cmuxterm.app", "com.panic.Prompt3",
    ]
    public static func isTerminal(_ bundleID: String?) -> Bool { bundleID.map(bundleIDs.contains) ?? false }
}

/// Cuánto se trocea y a qué ritmo. Las cifras salen de pruebas con un receptor que solo guarda 256 caracteres a la vez y los vacía a razón de
/// 2.000 por segundo (la guía del plano: trozos pequeños y una pausa entre uno y otro).
public struct PasteChunking: Equatable, Sendable {
    /// Hasta este largo (incluido) un texto se pega de una vez, también en una terminal.
    public var thresholdChars = 400
    /// Largo máximo de un trozo.
    public var chunkChars = 240
    /// Pausa tras cada trozo (la app ya leyó el texto) antes del siguiente.
    public var gapMs = 200
    public init() {}
}

public enum PasteChunker {
    /// Los trozos que se pegan: uno solo (el texto entero) fuera de una terminal o si es corto. Los trozos, pegados uno tras otro, dan el texto
    /// **exacto**: no se recorta ni se añade nada.
    public static func plan(_ text: String, frontBundleID: String?, chunking: PasteChunking = PasteChunking()) -> [String] {
        guard TerminalApps.isTerminal(frontBundleID), text.count > chunking.thresholdChars else { return [text] }
        return split(text, maxChars: chunking.chunkChars)
    }

    /// Parte `text` en trozos de a lo sumo `maxChars` caracteres, cortando de preferencia tras un salto de línea y si no tras un espacio (nunca
    /// dentro de una palabra mientras haya dónde cortar, y nunca dentro de un carácter compuesto).
    public static func split(_ text: String, maxChars: Int) -> [String] {
        let limit = max(1, maxChars)
        let chars = Array(text)
        guard chars.count > limit else { return [text] }
        var out: [String] = []
        var start = 0
        while start < chars.count {
            let hardEnd = min(start + limit, chars.count)
            if hardEnd == chars.count { out.append(String(chars[start..<hardEnd])); break }
            var cut = hardEnd
            let floor = start + max(1, limit / 2)
            if let nl = (floor...hardEnd).reversed().first(where: { $0 <= chars.count && chars[$0 - 1].isNewline }) { cut = nl }
            else if let sp = (floor...hardEnd).reversed().first(where: { chars[$0 - 1] == " " || chars[$0 - 1] == "\t" }) { cut = sp }
            out.append(String(chars[start..<cut]))
            start = cut
        }
        return out
    }
}
