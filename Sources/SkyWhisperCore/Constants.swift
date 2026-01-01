import Foundation

/// Constantes del gesto de la tecla, todas en un solo sitio con su origen. Las mutaciones de `scripts/mutar.sh`
/// (`hold-min`, `ventana-doble`) cambian estos valores a propósito y exigen que `swift test` falle.
public struct GestureConstants: Equatable, Sendable {
    /// Mínimo que hay que mantener la tecla para transcribir. Otras apps de dictado usan 300 ms;
    /// queda entre 0,25 s (se ignora) y 0,5 s (transcribe) medido.
    public var holdMin: TimeInterval = 0.30
    /// Ventana del doble toque, desde la PRIMERA pulsación. Otras apps miden 500 ms desde el inicio de la grabación
    /// (mecanismo, no código); dentro de los 0,4-0,6 s medidos.
    public var doubleTapWindow: TimeInterval = 0.50
    /// Con manos libres puesto, una pulsación dentro de esta ventana (desde el segundo toque) cancela.
    public var tripleTapWindow: TimeInterval = 0.50
    public init() {}
}

/// Esperas del pegado. Valores de partida medidos (30-50 ms y 250-400 ms); la calibración de la prueba de pegado deja el valor elegido en `scripts/limites.env` (`PEGADO_*`).
/// Se ajustan midiendo apps reales.
public struct PasteConstants: Equatable, Sendable {
    public var preDelayMs: Int = 40
    /// Espera mínima tras ⌘V antes de restaurar (las apps rápidas siguen como antes: restauran a los ≈ 390 ms).
    public var restoreDelayMs: Int = 350
    /// Si la app aún no ha leído el texto a los `restoreDelayMs`, se espera más, hasta este tope (una app lenta no recibe lo viejo).
    public var maxRestoreWaitMs: Int = 1_500
    /// Tras ver que la app leyó el texto, margen antes de restaurar (por si lee en dos tiempos).
    public var afterReadMs: Int = 60
    /// Tope de la instantánea del portapapeles. Por encima NO se toca el portapapeles: antes se truncaba y se destruía lo copiado.
    public var snapshotMaxBytes: Int = 256 * 1024 * 1024
    /// F3a · 5.1: en una terminal, el texto largo se pega en trozos (cuánto y a qué ritmo).
    public var chunking = PasteChunking()
    public init() {}
}

/// Resultado del pegado (`pasteOutcome` del historial).
public enum PasteOutcome: String, Equatable, Sendable {
    case pasted
    case secureInput = "secure_input"
    case clipboardChanged = "clipboard_changed"
    case failed
    case none
    /// El portapapeles del usuario es demasiado grande para guardarlo entero: no se pegó, para no destruirlo.
    case clipboardTooLarge = "clipboard_too_large"
}
