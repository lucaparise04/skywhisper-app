import Foundation
// i18n:no-archivo identificadores de cabecera WAV y mensajes de diagnóstico: no salen en pantalla

public enum WAVError: Error, Equatable {
    case notWAV, unsupportedFormat(String), truncated
}

/// WAV PCM de 16 bits, 16 kHz, mono. Se escribe mientras se graba. La cabecera se corrige al cerrar **y cada segundo de audio** (I12):
/// un `kill -9` o un corte de luz a mitad de un dictado largo deja un archivo que cualquier lector entiende hasta el último segundo.
public final class WAVWriter {
    public static let sampleRate = 16_000
    /// Cada cuántos bytes de audio nuevos se refresca la cabecera (1 s = 32.000 bytes).
    static let headerRefreshBytes: UInt32 = 32_000
    private let handle: FileHandle
    private var dataBytes: UInt32 = 0
    private var headerBytes: UInt32 = 0
    private var closed = false
    public let url: URL

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: WAVWriter.header(dataBytes: 0))
    }

    /// Cabecera canónica de 44 bytes.
    static func header(dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 &+ dataBytes)
        d.append(contentsOf: Array("WAVE".utf8)); d.append(contentsOf: Array("fmt ".utf8))
        u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }

    public func append(samples: [Float]) throws {
        var pcm = Data(capacity: samples.count * 2)
        for s in samples {
            let v = Int16((max(-1, min(1, s)) * 32767).rounded())
            var le = v.littleEndian
            pcm.append(Data(bytes: &le, count: 2))
        }
        try handle.write(contentsOf: pcm)
        dataBytes &+= UInt32(pcm.count)
        refreshHeaderIfDue()
    }

    public func append(pcm16: Data) throws {
        try handle.write(contentsOf: pcm16)
        dataBytes &+= UInt32(pcm16.count)
        refreshHeaderIfDue()
    }

    /// Escribe la cabecera con `pwrite`: no mueve la posición de escritura, así que un fallo (disco lleno) no puede hacer que el audio
    /// siguiente se escriba encima de la cabecera.
    private func writeHeader() throws {
        let h = WAVWriter.header(dataBytes: dataBytes)
        let n = h.withUnsafeBytes { pwrite(handle.fileDescriptor, $0.baseAddress, $0.count, 0) }
        guard n == h.count else { throw CocoaError(.fileWriteUnknown) }
        headerBytes = dataBytes
    }

    private func refreshHeaderIfDue() {
        if dataBytes &- headerBytes >= WAVWriter.headerRefreshBytes { try? writeHeader() }
    }

    public func close() throws {
        guard !closed else { return }
        closed = true
        defer { try? handle.close() }
        try writeHeader()
    }

    deinit { if !closed { try? close() } }
}

public enum WAVReader {
    /// Lee un WAV PCM 16 bits mono de 16 kHz (el de SkyWhisper y el de otras apps de dictado). Recorre los trozos hasta `data`.
    public static func read(_ url: URL) throws -> (samples: [Float], durationSeconds: Double) {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        guard d.count >= 12, d.prefix(4) == Data("RIFF".utf8), d[8..<12] == Data("WAVE".utf8) else { throw WAVError.notWAV }
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        var pos = 12
        var fmtOK = false
        while pos + 8 <= d.count {
            let id = String(decoding: d[pos..<pos + 4], as: UTF8.self)
            var size = u32(pos + 4)
            let body = pos + 8
            if id == "fmt " {
                guard body + 16 <= d.count else { throw WAVError.truncated }
                let fmt = u16(body), ch = u16(body + 2), rate = u32(body + 4), bits = u16(body + 14)
                guard fmt == 1, ch == 1, rate == 16_000, bits == 16 else {
                    throw WAVError.unsupportedFormat("fmt=\(fmt) canales=\(ch) hz=\(rate) bits=\(bits)")
                }
                fmtOK = true
            } else if id == "data" {
                guard fmtOK else { throw WAVError.unsupportedFormat("data antes de fmt") }
                // WAV a medio escribir (caída antes de cerrarlo): la cabecera dice 0 o más de lo que hay; vale lo que haya (I12).
                size = (size == 0) ? d.count - body : min(size, d.count - body)
                let n = size / 2
                var out = [Float](repeating: 0, count: n)
                d.withUnsafeBytes { raw in
                    for i in 0..<n {
                        let lo = UInt16(raw[body + 2 * i]), hi = UInt16(raw[body + 2 * i + 1])
                        out[i] = Float(Int16(bitPattern: lo | hi << 8)) / 32768
                    }
                }
                return (out, Double(n) / 16_000)
            }
            pos = body + size + (size & 1)
        }
        throw WAVError.truncated
    }
}

/// `AudioSource` desde un WAV: a ritmo real (pruebas con tecla) o de golpe (banco).
public final class FileAudioSource: AudioSource {
    public let sampleRate: Double = 16_000
    private let samples: [Float]
    private let chunk: Int
    private let realTime: Bool
    private var cursor = 0
    private var startedAt: TimeInterval = 0
    private let clock: Clock

    public init(url: URL, realTime: Bool, chunkSamples: Int = 1_600, clock: Clock = SystemClock()) throws {
        samples = try WAVReader.read(url).samples
        self.realTime = realTime; chunk = chunkSamples; self.clock = clock
    }

    public func start() throws { cursor = 0; startedAt = clock.now }
    public func stop() { cursor = samples.count }

    public func nextChunk() -> [Float]? {
        guard cursor < samples.count else { return nil }
        if realTime {
            let due = startedAt + Double(cursor) / sampleRate
            let wait = due - clock.now
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        }
        let end = min(cursor + chunk, samples.count)
        defer { cursor = end }
        return Array(samples[cursor..<end])
    }
}

/// Arregla la cabecera de un WAV nuestro (44 bytes canónicos) cuyo cierre no llegó. No toca los datos de audio.
public enum WAVRepair {
    /// Mira la cabecera sin escribir nada: `true` si es un WAV nuestro cuya cabecera no dice lo que hay en el archivo.
    /// Lanza si el archivo no es un WAV canónico de SkyWhisper.
    public static func needsRepair(_ url: URL) throws -> Bool {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        return try inspect(h).declared != inspect(h).real
    }

    private static func inspect(_ h: FileHandle) throws -> (declared: UInt32, real: UInt32) {
        try h.seek(toOffset: 0)
        let head = try h.read(upToCount: 44) ?? Data()
        guard head.count == 44, head.prefix(4) == Data("RIFF".utf8), head[8..<12] == Data("WAVE".utf8),
              head[12..<16] == Data("fmt ".utf8), head[36..<40] == Data("data".utf8) else { throw WAVError.notWAV }
        let size = Int(try h.seekToEnd())
        let declared = head[40..<44].withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        return (declared, UInt32((size - 44) & ~1))       // muestras de 2 bytes: un byte suelto de un corte no cuenta
    }

    /// `true` si tuvo que corregir algo. Lanza si el archivo no es un WAV canónico de SkyWhisper (no se toca).
    @discardableResult
    public static func repairIfNeeded(_ url: URL) throws -> Bool {
        let h = try FileHandle(forUpdating: url)
        defer { try? h.close() }
        let (declared, real) = try inspect(h)
        guard declared != real else { return false }
        let fixed = WAVWriter.header(dataBytes: real)
        let n = fixed.withUnsafeBytes { pwrite(h.fileDescriptor, $0.baseAddress, $0.count, 0) }
        guard n == fixed.count else { throw CocoaError(.fileWriteUnknown) }
        return true
    }
}
