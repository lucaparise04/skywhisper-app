import Foundation

public enum OfflineStreaming {
    /// Transcribe un WAV ya entero con EL MISMO troceo y la misma cola que en vivo, sin reloj ni micrófono: el comparador («hoy» contra «lo nuevo»)
    /// y las pruebas lo usan. `nil` si algún trozo falló (en vivo se transcribiría el archivo entero).
    public static func run(engine: RangeTranscriber, wav: URL, language: String?, bias: String?, config: StreamingConfig = StreamingConfig(),
                           timeoutFor: @escaping (Int) -> TimeInterval = { 30 + Double($0) / 3000 },
                           onSpan: ((ChunkSpan) -> Void)? = nil) throws -> StreamedTranscription? {
        let (samples, _) = try WAVReader.read(wav)
        let chunker = LiveChunker(config: config)
        let stream = StreamingTranscriber(engine: engine, wav: wav, language: language, bias: bias, config: config, timeoutFor: timeoutFor)
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + 1600)
            for span in chunker.feed(Array(samples[i..<end])) { onSpan?(span); stream.submit(span) }
            i = end
        }
        let tail = chunker.finish()
        if let tail { onSpan?(tail) }
        return stream.finish(tail: tail, energy: chunker.energy)
    }
}
