import XCTest
@testable import SkyWhisperCore

final class StreamingTranscriberTests: XCTestCase {
    private let wav = URL(fileURLWithPath: "/tmp/no-existe.wav")
    private func span(_ s: Double, _ e: Double, kind: ChunkSpan.Kind = .cut, voiced: Double? = nil, specEnd: Double? = nil) -> ChunkSpan {
        ChunkSpan(startSample: Int(s * 16_000), endSample: Int(e * 16_000), voicedS: voiced ?? (e - s), voicedRunS: e - s, kind: kind,
                  speculativeEnd: specEnd.map { Int($0 * 16_000) })
    }
    private func make(_ engine: FakeRangeEngine, language: String? = nil, bias: String? = nil) -> StreamingTranscriber {
        StreamingTranscriber(engine: engine, wav: wav, language: language, bias: bias, config: StreamingConfig(), timeoutFor: { _ in 5 })
    }
    private let energy = SpeechSignals(durationS: 10, voicedS: 8, voicedFrac: 0.8, voicedRunS: 4)

    /// Cada trozo va con lo ya dicho como contexto, en orden, y el texto sale unido y entero.
    func testChunksInOrderWithContext() throws {
        let e = FakeRangeEngine(); e.texts = ["Uno,", "dos.", "Tres."]
        let t = make(e)
        t.submit(span(0, 4)); t.submit(span(4, 8))
        let r = try XCTUnwrap(t.finish(tail: span(8, 10, kind: .tail), energy: energy))
        XCTAssertEqual(r.result.text, "Uno, dos. Tres.")
        XCTAssertEqual(e.calls.map(\.context), [nil, "Uno,", "Uno, dos."])
        XCTAssertEqual(e.calls.map(\.start), [0, 64_000, 128_000])
        XCTAssertEqual(r.chunks, 3)
    }

    /// El idioma de cada trozo se suma al de los anteriores: el siguiente lo recibe como `languagePrior` (un trozo que se confunde no arrastra).
    func testLanguagePriorAccumulates() throws {
        let e = FakeRangeEngine(); e.langProbs = ["es": 0.9, "it": 0.1]
        let t = make(e)
        t.submit(span(0, 4, voiced: 4))
        _ = t.finish(tail: span(4, 6, kind: .tail, voiced: 2), energy: energy)
        XCTAssertTrue(e.calls[0].prior.isEmpty)
        let p = e.calls[1].prior
        XCTAssertEqual(p["es"] ?? 0, 4 * log(0.9), accuracy: 1e-6)
        XCTAssertEqual(p["it"] ?? 0, 4 * log(0.1), accuracy: 1e-6)
        XCTAssertGreaterThan(p["es"] ?? -99, p["it"] ?? 0)
    }

    /// Un fallo de un trozo deja el resultado en `nil`: el controlador transcribe el archivo entero.
    func testFailureMakesFinishNil() {
        let e = FakeRangeEngine(); e.failOnCall = 1
        let t = make(e)
        t.submit(span(0, 4))
        XCTAssertNil(t.finish(tail: span(4, 6, kind: .tail), energy: energy))
    }

    func testCancelSkipsPendingAndReturnsNil() {
        let e = FakeRangeEngine(); e.delay = 0.15; e.delayFirstOnly = true
        let t = make(e)
        t.submit(span(0, 4)); t.submit(span(4, 8))
        t.cancel()
        XCTAssertNil(t.finish(tail: span(8, 10, kind: .tail), energy: energy))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertLessThanOrEqual(e.calls.count, 1, "el que estaba en el motor termina; los que no habían empezado, no")
    }

    /// Soltar durante la pausa: la cola se resuelve con la especulación y NO se vuelve a pedir nada al motor.
    func testSpeculationAdoptedAsTail() throws {
        let e = FakeRangeEngine(); e.texts = ["Todo dicho."]
        let t = make(e)
        t.submit(span(0, 2.14, kind: .speculative))
        let r = try XCTUnwrap(t.finish(tail: span(0, 2.5, kind: .tail, specEnd: 2.14), energy: energy))
        XCTAssertEqual(e.calls.count, 1)
        XCTAssertEqual(r.result.text, "Todo dicho.")
        XCTAssertTrue(r.adoptedSpeculation)
    }

    /// Control −: si volvió la voz (`speculativeEnd == nil`), la especulación se tira y la cola se transcribe entera.
    func testSpeculationDiscardedWhenSpeechResumed() throws {
        let e = FakeRangeEngine(); e.texts = ["viejo", "nuevo"]
        let t = make(e)
        t.submit(span(0, 2.14, kind: .speculative))
        let r = try XCTUnwrap(t.finish(tail: span(0, 4, kind: .tail, specEnd: nil), energy: energy))
        XCTAssertEqual(e.calls.count, 2)
        XCTAssertEqual(r.result.text, "nuevo")
        XCTAssertFalse(r.adoptedSpeculation)
    }

    /// Una especulación que el corte confirma (misma pausa, mismos límites) se reutiliza: un solo trabajo para el trozo.
    func testSpeculationReusedByCut() throws {
        let e = FakeRangeEngine(); e.texts = ["Frase."]
        let t = make(e)
        t.submit(span(0, 4.14, kind: .speculative))
        t.submit(span(0, 4.14, kind: .cut))
        let r = try XCTUnwrap(t.finish(tail: nil, energy: energy))
        XCTAssertEqual(e.calls.count, 1)
        XCTAssertEqual(r.result.text, "Frase.")
    }

    /// Solo vale la última especulación: con el motor ocupado, las pausas intermedias no apilan trabajo inútil.
    func testOnlyLatestSpeculationRuns() throws {
        let e = FakeRangeEngine(); e.delay = 0.2; e.delayFirstOnly = true
        let t = make(e)
        t.submit(span(0, 1, kind: .speculative))                // entra al motor y tarda
        Thread.sleep(forTimeInterval: 0.05)
        t.submit(span(0, 2, kind: .speculative)); t.submit(span(0, 3, kind: .speculative)); t.submit(span(0, 4, kind: .speculative))
        _ = t.finish(tail: nil, energy: energy)
        XCTAssertEqual(e.calls.count, 2, "la primera (ya en el motor) y solo la última")
        XCTAssertEqual(e.calls.last?.count, 64_000)
    }

    /// La puerta de voz se aplica a cada trozo: «Thank you.» con casi nada de voz no entra en el texto.
    func testHallucinatedChunkIsDropped() throws {
        let e = FakeRangeEngine(); e.texts = ["Hola, qué tal.", "Thank you."]
        e.signals = { n in
            n == 1 ? SpeechSignals(segments: [SegmentSignal(start: 0, end: 1, noSpeechProb: 0, avgLogprob: -0.3)], durationS: 1, voicedS: 0.3,
                                   voicedFrac: 0.3, voicedRunS: 0.3, languageProb: 0.8)
                   : SpeechSignals(segments: [SegmentSignal(start: 0, end: 4, noSpeechProb: 0, avgLogprob: -0.2)], durationS: 4, voicedS: 4, voicedFrac: 1,
                                   voicedRunS: 4, languageProb: 0.99)
        }
        let t = make(e)
        t.submit(span(0, 4))
        let r = try XCTUnwrap(t.finish(tail: span(4, 5, kind: .tail, voiced: 0.25), energy: energy))
        XCTAssertEqual(r.result.text, "Hola, qué tal.")
        XCTAssertEqual(r.droppedChunks, 1)
    }

    /// Los segmentos de cada trozo se desplazan a su sitio en el dictado (la puerta mira `start`/`end` absolutos).
    func testSegmentsAreShiftedAndSignalsAggregated() throws {
        let e = FakeRangeEngine()
        let t = make(e)
        t.submit(span(0, 4))
        let r = try XCTUnwrap(t.finish(tail: span(4, 6, kind: .tail), energy: energy))
        let segs = try XCTUnwrap(r.result.signals).segments
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[1].start, 4, accuracy: 1e-9)
        XCTAssertEqual(segs[1].end, 6, accuracy: 1e-9)
        XCTAssertEqual(r.result.signals?.voicedRunS, 4)
        XCTAssertEqual(r.result.signals?.languageProb ?? 0, 0.99, accuracy: 1e-9)
    }

    /// El contexto lleva punto final si le falta (Whisper imita el estilo del texto previo); el texto final solo se repara si el siguiente trozo
    /// empieza con mayúscula (frase nueva), nunca si sigue en minúscula (misma frase).
    func testContextAndJoinPunctuation() {
        XCTAssertEqual(StreamingTranscriber.punctuated("Hola qué tal"), "Hola qué tal.")
        XCTAssertEqual(StreamingTranscriber.punctuated("Hola, qué tal?"), "Hola, qué tal?")
        XCTAssertEqual(StreamingTranscriber.join(["I forgot it", "What matters"]), "I forgot it. What matters")
        XCTAssertEqual(StreamingTranscriber.join(["first", "but finishing"]), "first but finishing", "minúscula: misma frase, no se toca")
        XCTAssertEqual(StreamingTranscriber.join(["Uno.", "", "Dos"]), "Uno. Dos")
        XCTAssertEqual(StreamingTranscriber.join(["a,", "Because"]), "a, Because")
    }

    /// Un trozo con confianza baja (dictado real con ruido) NO se tira: lo decide la puerta sobre el dictado entero. Un «...» al borde del trozo se quita al unir.
    func testLowConfidenceChunkIsKeptAndEllipsisAtBordersRemoved() throws {
        let e = FakeRangeEngine(); e.texts = ["Primera parte...", "... y la cola."]
        e.signals = { n in SpeechSignals(segments: [SegmentSignal(start: 0, end: 2, noSpeechProb: 0, avgLogprob: -2.0)], durationS: 2, voicedS: 2, voicedFrac: 1, voicedRunS: 2, languageProb: 0.99) }
        let t = make(e)
        t.submit(span(0, 4))
        let r = try XCTUnwrap(t.finish(tail: span(4, 6, kind: .tail), energy: energy))
        XCTAssertEqual(r.result.text, "Primera parte y la cola.")
        XCTAssertEqual(r.droppedChunks, 0)
    }

    func testContextTailKeepsWholeWords() {
        let long = String(repeating: "palabra ", count: 200)
        let c = StreamingTranscriber.contextTail(long, max: 600)
        XCTAssertLessThanOrEqual(c.count, 600)
        XCTAssertTrue(c.hasPrefix("palabra"), "no empieza a mitad de una palabra")
        XCTAssertEqual(StreamingTranscriber.contextTail("corto", max: 600), "corto")
    }
}
