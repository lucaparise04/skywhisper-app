import Foundation

/// F3b (5.7): palabras por minuto de un dictado = palabras de lo que se pegó ÷ minutos que se estuvo hablando.
/// «Hablando» = desde la primera hasta la última ventana con voz del audio: se quita el silencio de los extremos (el tiempo de pulsar y soltar la
/// tecla, que no es habla) y se conservan las pausas de en medio. Todo sobre el WAV ya escrito, después de pegar: no frena el pegado.
public enum WordsPerMinute {
    /// Una ventana cuenta como voz si su nivel (RMS) supera esto o el 10 % del nivel más alto del audio (el mayor de los dos).
    static let floorRMS: Float = 0.004
    static let windowSamples = 320                 // 20 ms a 16 kHz
    /// Por debajo de este tiempo hablando la cifra no es fiable (una palabra suelta daría cientos): no se enseña.
    public static let minSeconds = 1.5

    public static func wordCount(_ text: String) -> Int { text.split(whereSeparator: { $0.isWhitespace }).count }

    /// Segundos entre la primera y la última ventana con voz; `nil` si no hay ninguna.
    public static func speechSeconds(samples: [Float], sampleRate: Double = 16_000) -> Double? {
        guard samples.count >= windowSamples else { return nil }
        var rms: [Float] = []
        rms.reserveCapacity(samples.count / windowSamples)
        var i = 0
        while i + windowSamples <= samples.count {
            var sum: Float = 0
            for k in i..<(i + windowSamples) { sum += samples[k] * samples[k] }
            rms.append((sum / Float(windowSamples)).squareRoot())
            i += windowSamples
        }
        let threshold = max(floorRMS, (rms.max() ?? 0) * 0.10)
        guard let first = rms.firstIndex(where: { $0 >= threshold }), let last = rms.lastIndex(where: { $0 >= threshold }) else { return nil }
        return Double(last - first + 1) * Double(windowSamples) / sampleRate
    }

    public static func speechSeconds(wav: URL) -> Double? {
        guard let r = try? WAVReader.read(wav) else { return nil }
        return speechSeconds(samples: r.samples)
    }

    /// Las palabras por minuto, redondeadas; `nil` si no hay palabras o se habló menos de `minSeconds`.
    public static func compute(words: Int, speechSeconds: Double?) -> Int? {
        guard words > 0, let s = speechSeconds, s >= minSeconds else { return nil }
        return Int((Double(words) / s * 60).rounded())
    }

    public static func compute(text: String, wav: URL) -> Int? { compute(words: wordCount(text), speechSeconds: speechSeconds(wav: wav)) }
}

/// F3b (5.7): el nivel de la onda en decibelios (respecto a 1,0), con un suelo para que el silencio exacto no dé −∞.
public enum LevelMeter {
    public static let floorDb = -80.0
    public static func db(_ level: Float) -> Double { level <= 0 ? floorDb : max(floorDb, 20 * log10(Double(level))) }
    /// Media de varios niveles, en dB de su media de potencia.
    public static func meanDb(_ levels: [Float]) -> Double {
        guard !levels.isEmpty else { return floorDb }
        let power = levels.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(levels.count)
        return power <= 0 ? floorDb : max(floorDb, 10 * log10(power))
    }
}

/// F3b (5.7): la altura de cada barra de la onda de la píldora, en puntos. Vive aquí (y no en la vista) para medirla sin pantalla:
/// con silencio todas valen `minHeight` (plana) y con voz suben según el nivel, con forma de campana (más alta en el centro).
public enum WaveShape {
    public static let minHeight = 4.0, span = 24.0

    public static func barHeight(level: Float, index i: Int, count: Int) -> Double {
        let n = Double(count), x = (Double(i) - (n - 1) / 2) / (n * 0.3)
        let bell = 0.32 + 0.68 * exp(-x * x)
        return minHeight + Double(level) * span * bell
    }

    /// Lo que se ve de una onda: la diferencia entre la barra más alta y la más baja. Plana = 0.
    public static func relief(levels: [Float]) -> Double {
        let h = levels.enumerated().map { barHeight(level: $0.element, index: $0.offset, count: levels.count) }
        return (h.max() ?? 0) - (h.min() ?? 0)
    }
}

/// Textos de la píldora (F3b · 5.7). Un solo archivo de textos para esta pantalla: la Fase 5 los traduce desde aquí.
public enum PillTexts {
    public static func pasted(words n: Int, wpm: Int?) -> String {
        let w = Lcount("pill.pasted", n)
        guard let wpm else { return w }
        return L("pill.pace", w, wpm)
    }
}
