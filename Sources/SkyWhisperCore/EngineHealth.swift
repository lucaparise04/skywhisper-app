import Foundation

/// Por qué el motor no está listo, en términos que el usuario entiende.
public enum EngineIssue: String, Equatable, Sendable {
    case stuck              // se atascó (venció un plazo)
    case died               // se cerró solo
    case missingHelper      // no está el ayudante de transcripción
    case missingModel       // falta el modelo de voz
    case tooManyRestarts    // se cierra una y otra vez: se dejó de relanzar
    case failing            // contesta errores que no son de modelo
    case tampered           // los archivos del paquete ya no coinciden con su firma: el motor no se lanza (M-1)
}

/// El estado ÚNICO del motor: lo leen el menú, Inicio, la barra lateral y la píldora (nadie más se inventa un «Listo»).
public enum EngineStatus: Equatable, Sendable {
    case preparing
    case ready
    case restarting(EngineIssue)
    case down(EngineIssue)

    public var isReady: Bool { self == .ready }
    public var isRestarting: Bool { if case .restarting = self { return true }; return false }
    public var isProblem: Bool { if case .restarting = self { return true }; if case .down = self { return true }; return false }

    /// La frase llana (menú, píldora, Inicio).
    public var message: String {
        switch self {
        case .preparing: return L("engine.message.preparing")
        case .ready: return L("engine.message.ready")
        case .restarting(.stuck): return L("engine.message.restartingStuck")
        case .restarting: return L("engine.message.restartingClosed")
        case .down(.died): return L("engine.message.died")
        case .down(.stuck): return L("engine.message.stuck")
        case .down(.missingHelper): return L("engine.message.missingHelper")
        case .down(.missingModel): return L("engine.message.missingModel")
        case .down(.tooManyRestarts): return L("engine.message.tooManyRestarts")
        case .down(.failing): return L("engine.message.failing")
        case .down(.tampered): return L("engine.message.tampered")
        }
    }

    /// La línea corta del pie de la barra lateral.
    public var short: String {
        switch self {
        case .preparing: return L("engine.short.preparing")
        case .ready: return L("engine.short.ready")
        case .restarting: return L("engine.short.restarting")
        case .down(.missingHelper): return L("engine.short.missingHelper")
        case .down(.missingModel): return L("engine.short.missingModel")
        case .down(.failing): return L("engine.short.failing")
        case .down(.tampered): return L("engine.short.tampered")
        case .down: return L("engine.short.down")
        }
    }

    /// Lo que se añade a la píldora mientras se procesa (`nil` = nada que decir).
    public var pillNote: String? {
        switch self {
        case .restarting: return L("engine.short.restarting")
        default: return nil
        }
    }
}

/// Guarda el estado del motor y avisa de los cambios. Seguro entre hilos. `onChange` se llama FUERA del cerrojo y desde el hilo que
/// cambió el estado: quien lo reciba salta al hilo principal y vuelve a leer `status` (no confía en el valor que llegó).
public final class EngineHealth: @unchecked Sendable {
    private let lock = NSLock()
    private var current = EngineStatus.preparing
    private var callback: ((EngineStatus) -> Void)?

    public init() {}

    public var status: EngineStatus { lock.lock(); defer { lock.unlock() }; return current }
    public var onChange: ((EngineStatus) -> Void)? {
        get { lock.lock(); defer { lock.unlock() }; return callback }
        set { lock.lock(); callback = newValue; lock.unlock() }
    }

    func set(_ s: EngineStatus) {
        lock.lock()
        guard s != current else { lock.unlock(); return }
        current = s
        let cb = callback
        lock.unlock()
        cb?(s)
    }
}

public extension EngineError {
    /// Lo que se le dice al usuario (corto: cabe en la píldora). Distingue motor muerto, sin modelo, sin ayudante y plazo vencido.
    var userMessage: String {
        switch self {
        case .launchFailed: return L("engine.error.missingHelper")
        case .notRunning, .died: return L("engine.error.closed")
        case .timeout: return L("engine.error.timeout")
        case .tooManyRestarts: return L("engine.error.tooManyRestarts")
        case .remote(let code): return EngineError.looksLikeMissingModel(code) ? L("engine.error.missingModel") : L("engine.error.remote")
        case .badResponse: return L("engine.error.badResponse")
        case .sealBroken: return L("engine.error.tampered")
        }
    }

    /// Un código de error del ayudante que significa «no encuentro el modelo» (Python: nombre de la excepción en minúsculas).
    static func looksLikeMissingModel(_ code: String) -> Bool {
        ["hfvalidation", "notfound", "repositorynotfound", "localentrynotfound", "nomodel", "no_clean_model"].contains { code.contains($0) }
    }

    /// ¿Merece la pena volver a intentarlo tras relanzar el motor? Un ayudante que no existe, un modelo que falta o un motor que ya se
    /// relanzó demasiadas veces no se arreglan reintentando.
    var isRetryable: Bool {
        switch self {
        case .timeout, .died, .notRunning, .badResponse: return true
        case .launchFailed, .tooManyRestarts, .remote, .sealBroken: return false
        }
    }

    /// El estado del motor que corresponde a este fallo (`nil` = no dice nada nuevo del motor).
    var issue: EngineIssue? {
        switch self {
        case .launchFailed: return .missingHelper
        case .tooManyRestarts: return .tooManyRestarts
        case .remote(let c): return EngineError.looksLikeMissingModel(c) ? .missingModel : .failing
        case .died, .notRunning: return .died
        case .timeout: return .stuck
        case .badResponse: return .failing
        case .sealBroken: return .tampered
        }
    }
}

/// El mensaje final cuando un dictado no se pudo transcribir: la causa, y dónde está el audio.
public enum TranscriptionFailure {
    public static func message(for error: Error) -> String {
        let cause = (error as? EngineError)?.userMessage ?? L("engine.error.failed")
        return L("engine.failure", cause)
    }
}
