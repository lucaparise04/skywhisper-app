import AVFoundation
import CoreAudio
import SkyWhisperCore

public enum MicError: Error, CustomStringConvertible, UserFacingError {
    case noInputDevice
    case notAuthorized
    /// El micrófono desapareció o cambió a mitad de la grabación y no se pudo rehacer.
    case lost
    public var description: String { userMessage }
    public var userMessage: String {
        switch self {
        case .noInputDevice: return L("platform.mic.noDevice")
        case .notAuthorized: return L("platform.mic.notAuthorized")
        case .lost: return L("platform.mic.lost")
        }
    }
}

/// Micrófono real: `AVAudioEngine` con un tap en `inputNode` y UN SOLO `AVAudioConverter` a 16 kHz mono conservado entre
/// buffers y vaciado con `.endOfStream` (si no, se pierden ≈ 15 ms por segmento). `prepare()` al arrancar y tras cada
/// cambio de configuración; `start()` en la bajada de la tecla. El micrófono NUNCA queda abierto de forma permanente.
/// Mide `micStartMs`: de `start()` al primer buffer entregado.
public final class MicAudioSource: AudioSource, @unchecked Sendable {
    public let sampleRate: Double = 16_000
    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private let cond = NSCondition()
    private var chunks: [[Float]] = []
    private var finished = false
    private var running = false
    private var observer: NSObjectProtocol?
    private var startedAt: TimeInterval = 0
    public private(set) var firstBufferMs: Int?
    public var onRebuilt: (() -> Void)?
    /// El micrófono se perdió a mitad de la grabación y no se pudo rehacer (I13): la captura termina con lo que hay y esto lo dice.
    public var onFailure: ((String) -> Void)?
    private let log: Log?
    private let probe: () -> Bool
    /// Cuántas veces se tocó `engine.inputNode` (las pruebas comprueban que sin micrófono no se toca: bloquea el hilo, I13).
    public private(set) var inputTouches = 0

    /// `hasInputDevice` se inyecta solo en pruebas (sin micrófono físico).
    public init(log: Log? = nil, hasInputDevice: @escaping () -> Bool = MicAudioSource.hasInputDevice) {
        self.log = log; self.probe = hasInputDevice
    }

    private func touchInput() -> AVAudioInputNode { inputTouches += 1; return engine.inputNode }

    /// ¿Hay un dispositivo de entrada por omisión? Tocar `engine.inputNode` sin ninguno BLOQUEA el hilo (medido en una Mac mini,
    /// que no tiene micrófono): se comprueba con CoreAudio antes.
    public static func hasInputDevice() -> Bool {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let rc = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return rc == noErr && id != kAudioObjectUnknown
    }

    /// Tocar `engine.inputNode` sin el permiso concedido BLOQUEA el hilo (medido en una Mac mini: con el permiso en «notDetermined»
    /// colgó el hilo principal al arrancar): sin permiso no se toca. Si aún no se ha decidido, se pide en segundo plano.
    private func configure(requestIfNeeded: Bool = false) throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: break
        case .notDetermined:
            if requestIfNeeded { AVCaptureDevice.requestAccess(for: .audio) { _ in } }   // el aviso del sistema solo al dictar de verdad
            throw MicError.notAuthorized
        default: throw MicError.notAuthorized
        }
        guard probe() else { throw MicError.noInputDevice }
        let input = touchInput()
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { throw MicError.noInputDevice }   // una Mac mini no tiene micrófono
        inputFormat = fmt
        converter = AVAudioConverter(from: fmt, to: target)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in self?.handle(buf) }
        engine.prepare()
    }

    /// Reserva recursos (acorta el arranque real). No abre el indicador del micrófono.
    public func prepare() throws {
        try configure()
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                self?.rebuild()
            }
        }
    }

    private func rebuild() {
        // En reposo (AirPods que se conectan, otro micrófono por omisión): se vuelve a preparar con el dispositivo nuevo, para que el
        // siguiente `start()` no use el formato viejo (instalar el tap con un formato que no es el del hardware cierra la app, I13).
        guard running else { _ = try? configure(); return }
        // El motor se detiene solo al cambiar de dispositivo: rehacer una vez con el formato nuevo (gancho del spike).
        engine.stop()
        do { try configure(); try engine.start(); log?.info("mic_rebuilt", [:]); onRebuilt?() }
        catch {
            log?.error("mic_rebuild_failed", [:])
            // Sin esto la píldora seguía en «escuchando» sin audio y sin aviso: la captura acaba con lo que haya y se dice.
            cond.lock(); running = false; finished = true; cond.broadcast(); cond.unlock()
            onFailure?(MicError.lost.userMessage)
        }
    }

    /// Solo para pruebas: simula el aviso de «cambió el dispositivo» con la grabación en marcha (`true`) o en reposo (`false`).
    func rebuildForTesting(running r: Bool) { cond.lock(); running = r; cond.unlock(); rebuild() }

    public func start() throws {
        guard probe() else { throw MicError.noInputDevice }        // sin micrófono: al momento, sin tocar el motor de audio (I13)
        cond.lock(); chunks = []; finished = false; running = true; firstBufferMs = nil; cond.unlock()
        startedAt = SystemClock().now
        do {
            if inputFormat == nil { try configure(requestIfNeeded: true) }
            else if touchInput().outputFormat(forBus: 0) != inputFormat { try configure() }       // el dispositivo cambió en reposo
            try engine.start()
        } catch {
            cond.lock(); running = false; cond.unlock()
            throw error
        }
    }

    private func handle(_ buf: AVAudioPCMBuffer) {
        guard let conv = converter, running else { return }
        let ratio = 16_000 / (inputFormat?.sampleRate ?? 16_000)
        let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: cap) else { return }
        var given = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return buf
        }
        guard out.frameLength > 0, let p = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))
        cond.lock()
        if firstBufferMs == nil { firstBufferMs = Int(((SystemClock().now - startedAt) * 1000).rounded()) }
        chunks.append(samples); cond.signal(); cond.unlock()
    }

    public func stop() {
        // Tocar `inputNode` sin dispositivo bloquea el hilo (y con él la cola de la tecla): si el micrófono desapareció, no se toca (I13).
        if probe() { touchInput().removeTap(onBus: 0) }
        engine.stop()
        // Vaciado del convertidor con fin de flujo: recupera los ≈ 15 ms que se perderían.
        if let conv = converter {
            let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 2048)!
            var err: NSError?
            conv.convert(to: out, error: &err) { _, status in status.pointee = .endOfStream; return nil }
            if out.frameLength > 0, let p = out.floatChannelData?[0] {
                cond.lock(); chunks.append(Array(UnsafeBufferPointer(start: p, count: Int(out.frameLength)))); cond.unlock()
            }
        }
        cond.lock(); running = false; finished = true; cond.broadcast(); cond.unlock()
        try? configure()       // deja el motor listo (prepare) para el siguiente dictado, sin abrir el micrófono
    }

    public func nextChunk() -> [Float]? {
        cond.lock(); defer { cond.unlock() }
        while chunks.isEmpty && !finished { cond.wait() }
        return chunks.isEmpty ? nil : chunks.removeFirst()
    }
}
