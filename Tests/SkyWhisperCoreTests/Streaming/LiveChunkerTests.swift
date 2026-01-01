import XCTest
@testable import SkyWhisperCore

final class LiveChunkerTests: XCTestCase {
    private func cuts(_ spans: [ChunkSpan]) -> [ChunkSpan] { spans.filter { $0.kind == .cut } }

    /// Se corta en una pausa de ≥ 0,3 s cuando el trozo ya tiene voz y duración suficientes, en mitad de la pausa mínima.
    func testCutsAtPauseWhenChunkIsBigEnough() {
        let c = LiveChunker(config: Synth.noSpec())
        let spans = Synth.feedAll(c, Synth.audio([(true, 4), (false, 0.5), (true, 3)]))
        let cut = cuts(spans)
        XCTAssertEqual(cut.count, 1)
        XCTAssertEqual(cut[0].startSample, 0)
        XCTAssertEqual(Double(cut[0].endSample) / 16_000, 4.14, accuracy: 0.03, "corta 0,14 s dentro de la pausa")
        XCTAssertEqual(cut[0].voicedS, 4, accuracy: 0.05)
        let tail = c.finish()
        XCTAssertNotNil(tail)
        XCTAssertEqual(tail?.startSample, cut[0].endSample, "la cola empieza donde acabó el corte: ni se pierde ni se repite audio")
        XCTAssertEqual(tail?.kind, .tail)
    }

    /// Una pausa corta (< 0,3 s) no corta: es un respiro dentro de la frase. Control +: con 0,35 s sí.
    func testShortPauseDoesNotCut() {
        let short = LiveChunker(config: Synth.noSpec())
        XCTAssertEqual(cuts(Synth.feedAll(short, Synth.audio([(true, 4), (false, 0.24), (true, 3)]))).count, 0)
        let long = LiveChunker(config: Synth.noSpec())
        XCTAssertEqual(cuts(Synth.feedAll(long, Synth.audio([(true, 4), (false, 0.35), (true, 3)]))).count, 1)
    }

    /// El primer trozo pide 3 s de voz (fija el idioma): con 2 s no se corta; con 3,2 s sí.
    func testFirstChunkNeedsThreeSecondsOfVoice() {
        let few = LiveChunker(config: Synth.noSpec())
        XCTAssertEqual(cuts(Synth.feedAll(few, Synth.audio([(true, 2), (false, 0.6), (true, 3)]))).count, 0)
        let enough = LiveChunker(config: Synth.noSpec())
        XCTAssertEqual(cuts(Synth.feedAll(enough, Synth.audio([(true, 3.2), (false, 0.6), (true, 3)]))).count, 1)
    }

    /// Los trozos siguientes piden 1 s de voz: aunque ya midan más de 2 s (por el silencio), con 0,6 s de voz no se cierran aparte (Whisper
    /// inventa con trozos muy cortos). Control +: con 1,5 s de voz sí.
    func testLaterChunkNeedsOneSecondOfVoice() {
        let few = LiveChunker(config: Synth.noSpec())
        let a = cuts(Synth.feedAll(few, Synth.audio([(true, 4), (false, 0.5), (true, 0.6), (false, 2.0), (true, 2)])))
        XCTAssertEqual(a.count, 1, "solo el primer corte: el trozo de 0,6 s de voz no se cierra aparte")
        let enough = LiveChunker(config: Synth.noSpec())
        let b = cuts(Synth.feedAll(enough, Synth.audio([(true, 4), (false, 0.5), (true, 1.5), (false, 1.0), (true, 2)])))
        XCTAssertEqual(b.count, 2, "con 1,5 s de voz sí se cierra")
    }

    /// Sin una sola pausa, a los 25 s se corta donde menos se oye (entre 15 y 25 s), y ningún trozo pasa de 25 s.
    func testForcedCutAtMaxChunk() {
        var x = Synth.audio([(true, 40)])
        for i in Int(22.0 * 16_000)..<Int(22.2 * 16_000) { x[i] *= 0.1 }            // el punto más flojo, aún con voz (−37 dBFS)
        let c = LiveChunker(config: Synth.noSpec())
        let spans = cuts(Synth.feedAll(c, x))
        XCTAssertGreaterThanOrEqual(spans.count, 1)
        XCTAssertEqual(Double(spans[0].endSample) / 16_000, 22.1, accuracy: 0.15)
        for s in spans { XCTAssertLessThanOrEqual(s.durationS, 28.05) }
    }

    /// La cola sin voz no se transcribe (Whisper escribiría «Gracias.»); una racha de voz de 0,1 s (un clic) tampoco.
    func testTailIsNilWithoutVoice() {
        let silent = LiveChunker(config: Synth.noSpec())
        _ = Synth.feedAll(silent, Synth.audio([(false, 3)]))
        XCTAssertNil(silent.finish())
        let click = LiveChunker(config: Synth.noSpec())
        _ = Synth.feedAll(click, Synth.audio([(false, 1), (true, 0.1), (false, 1)]))
        XCTAssertNil(click.finish(), "0,1 s de voz < 0,2 s de racha mínima")
        let word = LiveChunker(config: Synth.noSpec())
        _ = Synth.feedAll(word, Synth.audio([(false, 1), (true, 0.3), (false, 0.3)]))
        XCTAssertNotNil(word.finish(), "una palabra suelta de 0,3 s sí")
    }

    /// Tras cortar, si solo queda silencio hasta soltar, no hay cola: todo lo dicho ya está en trozos.
    func testNoTailWhenEverythingWasCut() {
        let c = LiveChunker(config: Synth.noSpec())
        _ = Synth.feedAll(c, Synth.audio([(true, 4), (false, 0.6)]))
        XCTAssertNil(c.finish())
    }

    /// Las señales de energía del dictado entero salen de las mismas tramas que ve el motor.
    func testEnergySignals() {
        let c = LiveChunker(config: Synth.noSpec())
        _ = Synth.feedAll(c, Synth.audio([(false, 1), (true, 2), (false, 1), (true, 1)]))
        let e = c.energy
        XCTAssertEqual(e.durationS, 5, accuracy: 0.001)
        XCTAssertEqual(e.voicedS, 3, accuracy: 0.05)
        XCTAssertEqual(e.voicedRunS, 2, accuracy: 0.05)
        XCTAssertEqual(e.voicedFrac, 0.6, accuracy: 0.02)
        XCTAssertEqual(e.peakDbfs, -14, accuracy: 0.5)
    }

    /// Especulación: tras 0,2 s de pausa sale una especulativa que acaba donde acabaría el corte; si vuelve la voz, ya no es la cola.
    func testSpeculationIsEmittedAndInvalidatedByNewVoice() {
        let c = LiveChunker(config: Synth.short())
        let spans = Synth.feedAll(c, Synth.audio([(true, 2), (false, 0.25)]))
        let spec = spans.filter { $0.kind == .speculative }
        XCTAssertEqual(spec.count, 1)
        XCTAssertEqual(spec[0].startSample, 0)
        XCTAssertEqual(Double(spec[0].endSample) / 16_000, 2.14, accuracy: 0.03)
        XCTAssertEqual(c.finish()?.speculativeEnd, spec[0].endSample, "soltar durante la pausa: la cola se resuelve con la especulación")
        _ = Synth.feedAll(c, Synth.audio([(true, 1)]))
        XCTAssertNil(c.finish()?.speculativeEnd, "volvió la voz: lo especulado ya no cubre la cola")
    }

    /// La política de la app: un dictado de menos de 22 s NO se parte (se transcribe entero, como hoy); uno largo se parte en una pausa, ya con ≥ 22 s.
    func testAppPolicyDoesNotCutShortDictationsButCutsLongOnes() {
        var cfg = StreamingConfig(); cfg.speculate = false
        let short = LiveChunker(config: cfg)
        XCTAssertEqual(cuts(Synth.feedAll(short, Synth.audio([(true, 8), (false, 0.6), (true, 7), (false, 0.6), (true, 4)]))).count, 0, "20 s con 2 pausas: entero")
        let long = LiveChunker(config: cfg)
        let spans = cuts(Synth.feedAll(long, Synth.audio([(true, 12), (false, 0.5), (true, 12), (false, 0.5), (true, 6)])))
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(Double(spans[0].endSample) / 16_000, 24.64, accuracy: 0.05, "en la primera pausa pasados los 22 s")
    }

    /// Una sola especulación por pausa, aunque la pausa dure mucho.
    func testOneSpeculationPerPause() {
        let c = LiveChunker()
        let spans = Synth.feedAll(c, Synth.audio([(true, 2), (false, 0.19)]))
        XCTAssertEqual(spans.filter { $0.kind == .speculative }.count, 0, "0,19 s < 0,20 s")
        let c2 = LiveChunker(config: Synth.short())
        let s2 = Synth.feedAll(c2, Synth.audio([(true, 2), (false, 3)]))
        XCTAssertEqual(s2.filter { $0.kind == .speculative }.count, 1)
    }

    func testSpeculationOffEmitsNothing() {
        let c = LiveChunker(config: Synth.noSpec())
        XCTAssertEqual(Synth.feedAll(c, Synth.audio([(true, 2), (false, 0.5)])).filter { $0.kind == .speculative }.count, 0)
    }

    /// Control − del banco de exactitud: cortar a lo bruto cada 5 s corta aunque no haya pausa.
    func testBrutalControlCutsEveryFiveSeconds() {
        var cfg = StreamingConfig(); cfg.brutalEveryS = 5; cfg.speculate = false
        let c = LiveChunker(config: cfg)
        let spans = cuts(Synth.feedAll(c, Synth.audio([(true, 12)])))
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(Double(spans[0].endSample) / 16_000, 5, accuracy: 0.05)
        let normal = LiveChunker(config: Synth.noSpec())
        XCTAssertEqual(cuts(Synth.feedAll(normal, Synth.audio([(true, 12)]))).count, 0, "sin pausas y sin el control, no corta")
    }

    /// Un trozo sin una racha de voz mínima (silencio, clic) no se manda al motor aunque el corte a lo bruto lo haya cerrado.
    func testChunkWithoutVoiceIsNotSent() {
        var cfg = StreamingConfig(); cfg.brutalEveryS = 5; cfg.speculate = false
        let c = LiveChunker(config: cfg)
        let spans = cuts(Synth.feedAll(c, Synth.audio([(false, 6), (true, 3)])))
        XCTAssertEqual(spans.count, 0, "los primeros 5 s son silencio")
        XCTAssertEqual(c.chunksEmitted, 0)
    }

    /// Voz baja (−50 dBFS, como la de dictados reales medidos): con el umbral fijo de −40 se tomaba por silencio y se perdía la cola. El umbral
    /// sigue al ruido de sala, así que la voz baja cuenta como voz, corta en su pausa y deja su cola.
    func testQuietVoiceIsStillVoice() {
        let quiet: (Double) -> [Float] = { s in (0..<Int(s * 16_000)).map { 0.0045 * sin(Float($0) * 0.05) } }
        let noise: (Double) -> [Float] = { s in (0..<Int(s * 16_000)).map { _ in Float.random(in: -0.0002...0.0002) } }
        let c = LiveChunker(config: Synth.noSpec())
        let spans = Synth.feedAll(c, noise(1) + quiet(4) + noise(0.5) + quiet(3))
        XCTAssertEqual(cuts(spans).count, 1, "corta en la pausa aunque la voz sea baja")
        XCTAssertNotNil(c.finish(), "y la cola con voz baja se transcribe")
    }

    /// Cualquier forma de partir el audio en trozos de feed da los mismos cortes (la captura real entrega trozos de tamaños raros).
    func testFeedSizeDoesNotChangeCuts() {
        let x = Synth.audio([(true, 4), (false, 0.5), (true, 3), (false, 0.5), (true, 2)])
        let a = Synth.feedAll(LiveChunker(config: Synth.noSpec()), x, step: 1600)
        let b = Synth.feedAll(LiveChunker(config: Synth.noSpec()), x, step: 777)
        XCTAssertEqual(cuts(a), cuts(b))
    }
}
