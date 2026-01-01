import AVFoundation
import SwiftUI
import SkyWhisperCore

/// El audio guardado de una fila: reproduce con `AVAudioPlayer`, dibuja 76 barras con los picos del WAV (Accelerate) y marca lo ya oído.
/// Se crea por fila abierta; al cerrarse la fila, para.
final class AudioPlayerModel: ObservableObject {
    let url: URL
    @Published private(set) var peaks: [Float] = []
    @Published private(set) var progress: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var seconds: Double
    private var player: AVAudioPlayer?
    private var timer: Timer?

    init(url: URL, fallbackSeconds: Double) {
        self.url = url; self.seconds = fallbackSeconds
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let r = WaveformPeaks.compute(url: url)
            DispatchQueue.main.async {
                guard let self else { return }
                self.peaks = r?.peaks ?? []
                if let r { self.seconds = r.seconds }
            }
        }
    }

    deinit { stop() }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        if player == nil { player = try? AVAudioPlayer(contentsOf: url); player?.prepareToPlay() }
        guard let player else { return }
        if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
        player.play(); isPlaying = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
    }

    func pause() { player?.pause(); isPlaying = false; timer?.invalidate(); timer = nil }

    func stop() { player?.stop(); player = nil; isPlaying = false; timer?.invalidate(); timer = nil }

    func seek(to fraction: Double) {
        if player == nil { player = try? AVAudioPlayer(contentsOf: url) }
        guard let player else { return }
        player.currentTime = max(0, min(1, fraction)) * player.duration
        progress = fraction
    }

    private func tick() {
        guard let p = player else { return }
        progress = p.duration > 0 ? p.currentTime / p.duration : 0
        if !p.isPlaying { isPlaying = false; timer?.invalidate(); timer = nil; if progress >= 0.99 { progress = 0 } }
    }
}

/// Las 76 barras: lo ya oído a opacidad 1 y lo que falta al 28 %; el color sale de la rampa de la onda.
struct WaveformView: View {
    let peaks: [Float]
    let progress: Double
    var onSeek: ((Double) -> Void)?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { geo in
            Canvas { ctx, size in
                // Solo las barras que caben (a tamaño mínimo las 76 se salían del recuadro): cada una toma el pico de su tramo.
                let total = WaveformPeaks.barCount, gap: CGFloat = 2.5
                let n = max(8, min(total, Int((size.width + gap) / (2 + gap))))
                let w = max(1.5, (size.width - gap * CGFloat(n - 1)) / CGFloat(n))
                for i in 0..<n {
                    let from = i * total / n, to = max(from + 1, (i + 1) * total / n)
                    let v = CGFloat((from..<min(to, total)).map { $0 < peaks.count ? peaks[$0] : 0.06 }.max() ?? 0.06)
                    let h = max(3, v * size.height)
                    let rect = CGRect(x: CGFloat(i) * (w + gap), y: (size.height - h) / 2, width: w, height: h)
                    let heard = Double(i) / Double(n) < progress
                    ctx.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: .color(Theme.waveColor(dark, index: i, of: n).opacity(heard || progress == 0 ? 1 : 0.28)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { g in onSeek?(Double(g.location.x / max(1, geo.size.width))) })
        }
        // VoiceOver puede mover la posición del audio con el gesto de ajustar: antes la onda estaba oculta.
        .accessibilityElement().accessibilityLabel(L("app.audio.position")).accessibilityValue(L("app.audio.percent", Int((progress * 100).rounded())))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSeek?(min(1, progress + 0.1))
            case .decrement: onSeek?(max(0, progress - 0.1))
            @unknown default: break
            }
        }
    }
}
