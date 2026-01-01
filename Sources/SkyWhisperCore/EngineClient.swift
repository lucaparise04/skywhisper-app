import Foundation
// i18n:no-archivo descripciones técnicas del ayudante para el registro y la consola; lo que ve quien usa la app sale de EngineHealth (claves engine.*)

public enum EngineError: Error, CustomStringConvertible, Equatable {
    case launchFailed(String)
    case notRunning
    case timeout(op: String)
    case died
    case tooManyRestarts
    case remote(code: String)
    case badResponse
    /// El paquete de la app no pasó la comprobación de su sello de firma: el ayudante no se lanza (M-1).
    case sealBroken
    public var description: String {
        switch self {
        case .launchFailed(let m): return "no arranca el ayudante: \(m)"
        case .notRunning: return "el ayudante no está en marcha"
        case .timeout(let op): return "el ayudante no contestó a tiempo (\(op))"
        case .died: return "el ayudante murió durante la petición"
        case .tooManyRestarts: return "el ayudante se relanzó demasiadas veces"
        case .remote(let c): return "el ayudante devolvió un error: \(c)"
        case .badResponse: return "respuesta del ayudante no válida"
        case .sealBroken: return "el paquete de la app no pasa la comprobación de su sello"
        }
    }
}

/// Cómo se lanza el ayudante: ejecutable, argumentos y entorno.
public struct EngineLaunch: Sendable {
    public var executable: URL
    public var arguments: [String]
    public var environment: [String: String]
    /// Comprobación previa a cada lanzamiento (el sello de firma del paquete): si devuelve `false`, el ayudante **no** se lanza (falla cerrado).
    /// `nil` = nada que comprobar (pruebas, ayudante de desarrollo).
    public var preflight: (@Sendable () -> Bool)?
    public init(executable: URL, arguments: [String], environment: [String: String] = [:], preflight: (@Sendable () -> Bool)? = nil) {
        self.executable = executable; self.arguments = arguments; self.environment = environment; self.preflight = preflight
    }

    /// El ayudante real: dentro de `sandbox-exec` sin red y con el Hugging Face en modo sin conexión.
    /// `-I` ignora las variables PYTHON* (también PYTHONDONTWRITEBYTECODE), así que el bytecode se desactiva con `-B`:
    /// sin él, cada ejecución dejaba ≈ 7 MB de `__pycache__` en un entorno que tiene 0,5 GB de tope.
    /// `sandbox: false` (solo la prueba de punta a punta de la bienvenida): el sandbox de macOS no se anida (`sandbox_apply: Operation not permitted`
    /// dentro de otro), así que cuando toda la app ya corre en el entorno aislado (`scripts/instalable/aislar.sh`: sin red, sin leer lo instalado a mano)
    /// el ayudante se lanza directo, sin su `sandbox-exec` propio.
    public static func real(python: URL, script: URL, whisperModel: URL, logDir: URL, watchParent: Bool = true,
                            cleanModel: URL? = nil, sandbox: Bool = true, preflight: (@Sendable () -> Bool)? = nil) -> EngineLaunch {
        var args = [python.path, "-I", "-B", script.path, "--whisper-model", whisperModel.path, "--log-dir", logDir.path]
        if let cleanModel { args += ["--clean-model", cleanModel.path] }
        if !watchParent { args.append("--no-watch") }
        let env = ["HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "PYTHONDONTWRITEBYTECODE": "1", "PATH": "/usr/bin:/bin"]
        if !sandbox { return EngineLaunch(executable: python, arguments: Array(args.dropFirst()), environment: env, preflight: preflight) }
        return EngineLaunch(executable: URL(fileURLWithPath: "/usr/bin/sandbox-exec"), arguments: ["-p", "(version 1)(allow default)(deny network*)"] + args,
                            environment: env, preflight: preflight)
    }
}

/// Habla con el ayudante por líneas de JSON (una petición, una respuesta, con `id`) por entrada y salida estándar.
/// Supervisión: relanza hasta `restartMax` veces en `restartWindowSec`; cada petición lleva su plazo.
/// (B1/I2): el ayudante es de un solo hilo y un `cancel` no corta lo que ya empezó, así que **al vencer el plazo de una petición
/// el ayudante se mata y se relanza** (salvo en `clean`, que el propio ayudante corta en su presupuesto), y el relanzado se
/// **calienta solo**. El estado (`health`) lo lee la interfaz: nadie dice «Listo» con el motor muerto (I1).
public final class EngineClient: RangeTranscriber, CleanupEngine, @unchecked Sendable {
    public struct Config: Sendable {
        public var restartMax = 3
        public var restartWindowSec: Double = 60
        /// Plazo de los calentados que el propio cliente pide al relanzar el ayudante (nadie los espera: sin plazo, uno colgado
        /// impediría matar al ayudante para siempre, porque las peticiones posteriores esperan «detrás» de él).
        public var rewarmTimeoutSec: Double = 60
        public var rewarmCleanTimeoutSec: Double = 120
        public init() {}
        public init(settings: EngineSetting) { restartMax = settings.restartMax; restartWindowSec = settings.restartWindowSec }
    }

    private var launch: EngineLaunch
    private let config: Config
    private let clock: Clock
    private let log: Log?

    private let lock = NSLock()
    private var process: Process?
    private var stdin: FileHandle?
    private var pending: [Int: Pending] = [:]
    private var nextID = 1
    private var launches: [TimeInterval] = []
    private var generation = 0
    /// Lo que hay que repetir tras un relanzamiento: se apunta cuando `warm`/`warmCleanup` salen bien.
    private var plan = WarmPlan()
    private var lastIssue = EngineIssue.died
    /// Ya se lanzó alguna vez: solo entonces un arranque es un RElanzamiento (y se calienta solo).
    private var everLaunched = false
    /// Estado único del motor (preparando, listo, reiniciando, caído) para toda la interfaz.
    public let health = EngineHealth()

    private struct WarmPlan { var whisper = false; var clean: (instruction: String, languages: [String?])? }

    private final class Pending {
        let sem = DispatchSemaphore(value: 0)
        var response: [String: Any]?
        var died = false
        /// Para peticiones que nadie espera (el recalentado tras relanzar): se llama con la respuesta, o con `nil` si el ayudante murió.
        var onDone: (([String: Any]?) -> Void)?
    }

    public init(launch: EngineLaunch, config: Config = Config(), clock: Clock = SystemClock(), log: Log? = nil) {
        self.launch = launch; self.config = config; self.clock = clock; self.log = log
    }

    deinit { shutdown() }

    public var processIdentifier: Int32? { lock.lock(); defer { lock.unlock() }; return process?.isRunning == true ? process?.processIdentifier : nil }
    public var launchCount: Int { lock.lock(); defer { lock.unlock() }; return launches.count }

    // MARK: ciclo de vida

    /// Arranca el ayudante si no está en marcha (respetando el tope de relanzamientos).
    public func ensureRunning() throws {
        lock.lock(); defer { lock.unlock() }
        try ensureRunningLocked()
    }

    private func ensureRunningLocked() throws {
        if let p = process, p.isRunning { return }
        let now = clock.now
        launches.removeAll { now - $0 > config.restartWindowSec }
        guard launches.count <= config.restartMax else {
            health.set(.down(.tooManyRestarts))
            throw EngineError.tooManyRestarts
        }
        let relaunch = everLaunched && plan.whisper
        if relaunch { health.set(.restarting(lastIssue)) }
        do { try startLocked() }
        catch EngineError.sealBroken { health.set(.down(.tampered)); throw EngineError.sealBroken }
        catch { health.set(.down(.missingHelper)); throw error }
        everLaunched = true
        launches.append(now)
        if relaunch { rewarmLocked() }      // se escribe ANTES que cualquier petición: el ayudante las atiende por orden
    }

    /// El ayudante relanzado está frío. Se le pide `warm` (la voz) en cuanto arranca; cuando contesta, el estado pasa a «listo» y se
    /// le pide la limpieza (Qwen), que es lo lento, ya sin estorbar a la voz.
    private func rewarmLocked() {
        let entry = Pending()
        entry.onDone = { [weak self] r in
            guard let self, let r else { return }
            if (r["ok"] as? Bool) == true {
                self.lock.lock(); let clean = self.plan.clean; self.lock.unlock()
                if let clean {
                    // La voz ya está; la limpieza (Qwen) es lo lento. «Listo» se dice cuando también ella está cargada.
                    self.fireAndForget("warm", ["clean": true, "instruction": clean.instruction,
                                                "languages": clean.languages.map { $0 ?? NSNull() as Any }],
                                       deadline: self.config.rewarmCleanTimeoutSec) { _ in self.health.set(.ready) }
                } else { self.health.set(.ready) }
            } else {
                let code = (r["error"] as? String) ?? "unknown"
                self.health.set(.down(EngineError.remote(code: code).issue ?? .failing))
            }
        }
        writeLocked("warm", [:], entry: entry, deadline: config.rewarmTimeoutSec)
    }

    /// Escribe una petición que nadie espera. Toma el cerrojo (no llamar con él tomado).
    private func fireAndForget(_ op: String, _ params: [String: Any], deadline: TimeInterval? = nil, done: (([String: Any]?) -> Void)? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard process?.isRunning == true else { return }
        var entry: Pending?
        if let done { entry = Pending(); entry?.onDone = done }
        writeLocked(op, params, entry: entry, deadline: deadline)
    }

    private func writeLocked(_ op: String, _ params: [String: Any], entry: Pending?, deadline: TimeInterval? = nil) {
        let id = nextID; nextID += 1
        var msg = params; msg["op"] = op; msg["id"] = id
        guard let h = stdin, let data = try? JSONSerialization.data(withJSONObject: msg) else { return }
        if let entry { pending[id] = entry }
        do { try h.write(contentsOf: data + Data([0x0a])) } catch { pending.removeValue(forKey: id); return }
        if entry != nil, let deadline {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + deadline) { [weak self] in self?.expire(id: id, op: op) }
        }
    }

    /// Vence una petición que nadie espera (un calentado): si sigue sin contestar, el ayudante está colgado y se relanza.
    private func expire(id: Int, op: String) {
        lock.lock(); let stillPending = pending.removeValue(forKey: id) != nil; let busyWithEarlier = pending.keys.contains { $0 < id }; lock.unlock()
        guard stillPending else { return }
        if busyWithEarlier { sendCancel(id) } else { abandonStuckEngine(op: op) }
    }

    private func startLocked() throws {
        if let preflight = launch.preflight, !preflight() {
            log?.error("engine_seal_invalid", [:])
            throw EngineError.sealBroken
        }
        let p = Process()
        p.qualityOfService = .userInteractive      // El usuario está esperando el texto: que no compita de igual a igual con trabajos de fondo
        p.executableURL = launch.executable
        p.arguments = launch.arguments
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "HF_HOME")
        for (k, v) in launch.environment { env[k] = v }
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe()
        // Escribirle a un ayudante que ya murió mandaba SIGPIPE y mataba la app: en esta tubería, un error normal.
        _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        p.standardInput = inPipe; p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        generation += 1
        let gen = generation
        p.terminationHandler = { [weak self] _ in self?.handleTermination(generation: gen) }
        do { try p.run() } catch { throw EngineError.launchFailed("\(error)") }
        process = p; stdin = inPipe.fileHandleForWriting
        let reader = outPipe.fileHandleForReading
        let t = Thread { [weak self] in
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0a) {
                    let line = buffer.subdata(in: buffer.startIndex..<nl)
                    buffer.removeSubrange(buffer.startIndex...nl)
                    self?.handleLine(line)
                }
            }
        }
        t.name = "skywhisper.engine-reader"
        t.start()
        log?.info("engine_started", ["pid": .int(Int(p.processIdentifier))])
    }

    private func handleTermination(generation gen: Int) {
        lock.lock()
        guard gen == generation else { lock.unlock(); return }
        let dying = pending
        pending.removeAll()
        process = nil; stdin = nil
        lastIssue = .died
        lock.unlock()
        for (_, p) in dying { p.died = true; p.sem.signal(); p.onDone?(nil) }
        health.set(.down(.died))
        log?.info("engine_exited", [:])
    }

    private func handleLine(_ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let id = obj["id"] as? Int else { return }
        lock.lock()
        let p = pending.removeValue(forKey: id)
        lock.unlock()
        p?.response = obj
        p?.sem.signal()
        p?.onDone?(obj)
    }

    public func shutdown() {
        lock.lock()
        let p = process; let h = stdin
        process = nil; stdin = nil; generation += 1
        let dying = pending; pending.removeAll()
        lock.unlock()
        for (_, d) in dying { d.died = true; d.sem.signal() }
        try? h?.close()
        if let p, p.isRunning {
            let deadline = Date().addingTimeInterval(1.5)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            if p.isRunning { p.terminate() }
        }
    }

    /// El ayudante solo carga la limpieza si se lanza con `--clean-model`. Al terminar de bajarla se relanza con ella: se apunta el
    /// argumento, se cierra el ayudante de ahora (su aviso de muerte se ignora: sube la generación) y el siguiente `warm`/`request` lo arranca.
    /// Bloquea hasta 1,5 s esperando que el viejo salga: llamar fuera del hilo principal.
    public func relaunch(cleanModel: URL) {
        lock.lock()
        var args = launch.arguments
        if let i = args.firstIndex(of: "--clean-model") { args.removeSubrange(i...min(i + 1, args.count - 1)) }
        args += ["--clean-model", cleanModel.path]
        launch.arguments = args
        let p = process, h = stdin
        process = nil; stdin = nil; generation += 1
        let dying = pending; pending.removeAll()
        lock.unlock()
        for (_, d) in dying { d.died = true; d.sem.signal(); d.onDone?(nil) }
        health.set(.preparing)
        try? h?.close()
        if let p, p.isRunning {
            let deadline = Date().addingTimeInterval(1.5)
            while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            if p.isRunning { p.terminate() }
        }
        log?.info("engine_relaunch_with_cleanup", [:])
    }

    /// Mata el ayudante a la fuerza (lo usa el vigilante de disco).
    public func kill() {
        lock.lock(); let p = process; lock.unlock()
        if let p, p.isRunning { Darwin.kill(p.processIdentifier, SIGKILL) }
    }

    // MARK: peticiones

    /// Una petición con su plazo. Lanza `.timeout` si vence, `.died` si el ayudante muere, `.remote` si contesta `ok:false`.
    @discardableResult
    public func request(_ op: String, params: [String: Any] = [:], timeout: TimeInterval) throws -> [String: Any] {
        try ensureRunning()
        let entry = Pending()
        lock.lock()
        let id = nextID; nextID += 1
        pending[id] = entry
        let handle = stdin
        lock.unlock()

        var msg = params
        msg["op"] = op; msg["id"] = id
        guard let data = try? JSONSerialization.data(withJSONObject: msg), let handle else {
            lock.lock(); pending.removeValue(forKey: id); lock.unlock()
            throw EngineError.notRunning
        }
        do { try handle.write(contentsOf: data + Data([0x0a])) } catch {
            lock.lock(); pending.removeValue(forKey: id); lock.unlock()
            throw EngineError.died
        }
        if entry.sem.wait(timeout: .now() + timeout) == .timedOut {
            lock.lock(); pending.removeValue(forKey: id); let busyWithEarlier = pending.keys.contains { $0 < id }; lock.unlock()
            // Un trabajo abandonado sigue ocupando al ayudante (un solo hilo; `cancel` solo vale si no ha empezado). Se mata y se
            // relanza. Dos excepciones, en las que solo se cancela: la limpieza (`clean`: el ayudante la corta él mismo en su presupuesto
            // y matarlo a mitad de cargar Qwen lo dejaría sin cargarlo nunca) y una petición que espera DETRÁS de otra más antigua
            // (el ayudante está ocupado con la de delante, no colgado: matarlo destruiría un trabajo que va bien, p. ej. el recuento
            // de tokens del Diccionario pedido mientras se transcriben 10 minutos).
            if op == "clean" || busyWithEarlier { sendCancel(id) } else { abandonStuckEngine(op: op) }
            throw EngineError.timeout(op: op)
        }
        if entry.died { throw EngineError.died }
        guard let r = entry.response else { throw EngineError.badResponse }
        if (r["ok"] as? Bool) != true { throw EngineError.remote(code: (r["error"] as? String) ?? "unknown") }
        return r
    }

    /// Mata el ayudante atascado y lo relanza enseguida (en segundo plano, calentándolo). La generación sube ANTES de matar: el aviso de
    /// muerte del proceso viejo se ignora y la petición siguiente no puede caer en un ayudante que ya se está muriendo.
    private func abandonStuckEngine(op: String) {
        lock.lock()
        let p = process, h = stdin
        process = nil; stdin = nil; generation += 1
        let gen = generation
        let dying = pending; pending.removeAll()
        lastIssue = .stuck
        lock.unlock()
        for (_, d) in dying { d.died = true; d.sem.signal(); d.onDone?(nil) }
        health.set(.restarting(.stuck))
        try? h?.close()
        if let p, p.isRunning { Darwin.kill(p.processIdentifier, SIGKILL) }
        log?.error("engine_killed_deadline", ["op": .code(op)])
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            guard self.generation == gen, self.process == nil else { return }       // nadie lo relanzó ni se apagó el cliente
            try? self.ensureRunningLocked()
        }
    }

    private func sendCancel(_ id: Int) {
        lock.lock(); let h = stdin; lock.unlock()
        guard let h, let d = try? JSONSerialization.data(withJSONObject: ["op": "cancel", "id": 0, "target": id]) else { return }
        try? h.write(contentsOf: d + Data([0x0a]))
    }

    public func hello(timeout: TimeInterval = 30) throws -> [String: Any] { try request("hello", timeout: timeout) }

    /// Carga la voz. Si sale bien, el motor está listo y, tras un relanzamiento, se vuelve a calentar solo (I2).
    /// `markReady: false` deja el estado en «preparando» (la app lo marca al acabar también el calentado de la limpieza, `markReady()`).
    /// Que se quiera calentado se apunta ANTES de pedirlo: si el plazo vence y el ayudante se relanza, se vuelve a calentar.
    public func warm(timeout: TimeInterval = 60, markReady ready: Bool = true) throws {
        lock.lock(); plan.whisper = true; lock.unlock()
        do { try request("warm", timeout: timeout) } catch { noteFailure(error); throw error }
        if ready { health.set(.ready) }
    }

    /// El motor ya puede dictar: solo pasa de «preparando» a «listo» (un problema, un reinicio o un caído no se tapan).
    public func markReady() { if health.status == .preparing { health.set(.ready) } }

    /// Un error del ayudante cambia el estado visible (sin modelo, con fallos…); el plazo y la muerte ya lo cambiaron.
    private func noteFailure(_ error: Error) {
        guard case EngineError.remote = error, let issue = (error as? EngineError)?.issue else { return }
        health.set(.down(issue))
    }

    /// Carga también el modelo de limpieza y precalienta la caché del prefijo para cada idioma.
    @discardableResult
    public func warmCleanup(instruction: String, languages: [String?], timeout: TimeInterval = 120) throws -> [String: Any] {
        let r = try request("warm", params: ["clean": true, "instruction": instruction,
                                             "languages": languages.map { $0 ?? NSNull() as Any }], timeout: timeout)
        lock.lock(); plan.clean = (instruction, languages); lock.unlock()
        return r
    }

    /// Solo para controles del banco («sin ejemplos»): sin los ejemplos del prefijo el modelo traduce más. En producción siempre `true`.
    public var fewShot = true

    /// Limpia `text` con el modelo del ayudante dentro de `budgetMs` (el ayudante corta la generación al pasarse: `.remote("budget")`).
    public func clean(text: String, language: String?, instruction: String, budgetMs: Int, useCache: Bool = true,
                      maxTokens: Int? = nil, hint: Bool = true) throws -> EngineCleanResult {
        var p: [String: Any] = ["text": text, "instruction": instruction, "budget_ms": budgetMs, "cache": useCache, "hint": hint]
        if !fewShot { p["fewshot"] = false }
        if let language, !language.isEmpty, language != "auto" { p["language"] = language }
        if let maxTokens { p["max_tokens"] = maxTokens }
        // El ayudante se corta solo en `budgetMs`; el plazo del cliente deja margen para su respuesta y evita un cuelgue.
        let r = try request("clean", params: p, timeout: Double(budgetMs) / 1000 + 0.6)
        guard let out = r["text"] as? String else { throw EngineError.badResponse }
        return EngineCleanResult(text: out, cleanMs: (r["clean_ms"] as? Int) ?? 0, cacheHit: (r["cache_hit"] as? Bool) ?? false,
                                 promptTokens: (r["prompt_tokens"] as? Int) ?? 0, genTokens: (r["gen_tokens"] as? Int) ?? 0)
    }

    /// Pide las señales de la puerta de voz (y la detección de idioma acotada a es/it/en). Solo se apaga en el banco, para medir
    /// el control − de la latencia y del idioma; en producción siempre `true`.
    public var requestSignals = true

    /// F2 «Mis idiomas»: entre cuáles decide el motor el idioma de cada dictado y de cada tramo. `nil` = los que trae el motor (es, it, en).
    public var languages: [String]? {
        get { lock.lock(); defer { lock.unlock() }; return allowedLanguages }
        set { lock.lock(); allowedLanguages = newValue?.isEmpty == false ? newValue : nil; lock.unlock() }
    }
    private var allowedLanguages: [String]?

    /// Solo para el banco de pruebas: `true` pide el camino de antes (`mlx_whisper.transcribe` tal cual, dos codificaciones por ventana) para medir «hoy».
    public var legacyTranscribe = false

    public func transcribe(wav: URL, language: String?, bias: String?, timeout: TimeInterval) throws -> TranscriptionResult {
        var p: [String: Any] = ["wav": wav.path]
        if legacyTranscribe { p["legacy"] = true }
        if !requestSignals { p["signals"] = false }
        // «es+it» es lo que informó un dictado mezclado, no un idioma que se pueda imponer (la segunda escucha lo reenvía): se deja al motor.
        if let language, language != "auto", !language.contains("+") { p["language"] = language }
        if let allowed = languages { p["languages"] = allowed }
        if let bias, !bias.isEmpty { p["bias"] = bias }
        let r = try request("transcribe", params: p, timeout: timeout)
        guard let text = r["text"] as? String else { throw EngineError.badResponse }
        if !health.status.isReady { health.set(.ready) }          // contestó: el motor funciona, sea cual fuera el estado anterior
        return TranscriptionResult(text: text, language: r["language"] as? String, engineMs: (r["engine_ms"] as? Int) ?? 0,
                                   biasTokens: r["bias_tokens"] as? Int, biasTruncated: (r["bias_truncated"] as? Bool) ?? false,
                                   signals: (r["signals"] as? [String: Any]).flatMap(SpeechSignals.init(json:)))
    }

    /// Transcribe solo el tramo `[startSample, startSample + sampleCount)` del WAV, que puede seguir abierto por la grabación.
    public func transcribeRange(wav: URL, startSample: Int, sampleCount: Int, language: String?, bias: String?, context: String?,
                                languagePrior: [String: Double], weight: Double, timeout: TimeInterval) throws -> RangeTranscription {
        var p: [String: Any] = ["wav": wav.path, "start": startSample, "count": sampleCount, "weight": weight]
        if !requestSignals { p["signals"] = false }
        if let language, language != "auto" { p["language"] = language }
        if let bias, !bias.isEmpty { p["bias"] = bias }
        if let context, !context.isEmpty { p["context"] = context }
        if !languagePrior.isEmpty { p["lang_prior"] = languagePrior }
        let r = try request("transcribe", params: p, timeout: timeout)
        guard let text = r["text"] as? String else { throw EngineError.badResponse }
        if !health.status.isReady { health.set(.ready) }
        let probs = (r["lang_probs"] as? [String: Any])?.compactMapValues { ($0 as? NSNumber)?.doubleValue } ?? [:]
        let result = TranscriptionResult(text: text, language: r["language"] as? String, engineMs: (r["engine_ms"] as? Int) ?? 0,
                                         biasTokens: r["bias_tokens"] as? Int, biasTruncated: (r["bias_truncated"] as? Bool) ?? false,
                                         signals: (r["signals"] as? [String: Any]).flatMap(SpeechSignals.init(json:)))
        return RangeTranscription(result: result, languageProbs: probs, encodeMs: (r["encode_ms"] as? Int) ?? 0, decodeMs: (r["decode_ms"] as? Int) ?? 0)
    }

    /// Tokens que ocuparía `text` como sesgo (mismo codificador que el modelo). Lo usa `BiasBuilder`.
    public func countTokens(_ text: String, timeout: TimeInterval = 30) throws -> Int {
        guard let n = try request("count_tokens", params: ["text": text], timeout: timeout)["tokens"] as? Int else { throw EngineError.badResponse }
        return n
    }
}
