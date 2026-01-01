import Foundation
import Accelerate

/// Picos del audio guardado para dibujar la onda de la fila abierta (76 barras). Solo lee el WAV; no reproduce nada.
public enum WaveformPeaks {
    public static let barCount = 76

    /// Cada barra es el pico (valor absoluto máximo) de su tramo, escalado a 0…1 con la barra más alta en 1 (con un suelo de 0,06
    /// para que el silencio no desaparezca). `nil` si el WAV no se puede leer (formato distinto del de SkyWhisper).
    public static func compute(url: URL, bars: Int = barCount) -> (peaks: [Float], seconds: Double)? {
        guard let wav = try? WAVReader.read(url), !wav.samples.isEmpty, bars > 0 else { return nil }
        return (peaks(samples: wav.samples, bars: bars), wav.durationSeconds)
    }

    public static func peaks(samples: [Float], bars: Int) -> [Float] {
        let n = samples.count
        var out = [Float](repeating: 0, count: bars)
        samples.withUnsafeBufferPointer { buf in
            for i in 0..<bars {
                let a = i * n / bars, b = max(a + 1, (i + 1) * n / bars)
                var m: Float = 0
                vDSP_maxmgv(buf.baseAddress! + a, 1, &m, vDSP_Length(min(b, n) - a))
                out[i] = m
            }
        }
        let top = out.max() ?? 0
        guard top > 0 else { return [Float](repeating: 0.06, count: bars) }
        return out.map { max(0.06, $0 / top) }
    }
}
