import XCTest
@testable import SkyWhisperCore

/// Puerta de voz. Los números de cada caso salen del banco sintético medido con el motor real
/// (el banco de silencios); aquí se fijan para que un cambio de umbral que rompa un caso real falle `swift test`.
final class SpeechGateTests: XCTestCase {
    private func sig(run: Double, voiced: Double? = nil, dur: Double = 1.0, logprob: Double = -0.4, nsp: Double = 1e-10,
                     lang: Double? = 0.9, top: String? = "en", topProb: Double? = 0.5) -> SpeechSignals {
        SpeechSignals(segments: [SegmentSignal(start: 0, end: dur, noSpeechProb: nsp, avgLogprob: logprob, compressionRatio: 0.6)],
                      durationS: dur, voicedS: voiced ?? run, voicedFrac: (voiced ?? run) / max(dur, 0.01), voicedRunS: run,
                      languageProb: lang, languageTop: top, languageTopProb: topProb)
    }

    // MARK: lo que NO se pega

    func testEmptyTextIsNoSpeech() {
        XCTAssertEqual(SpeechGate.decide(text: "  \n", signals: sig(run: 1.5)), .noSpeech(.empty))
        XCTAssertEqual(SpeechGate.decide(text: "", signals: nil), .noSpeech(.empty))
    }

    func testClickKeyboardAndSyllableFragmentsAreNotPasted() {
        // Medido: clic 0,02 s · teclado 0,02-0,04 s · fragmentos de sílaba 0,08-0,16 s. Whisper escribió «Thank you.», «Gracias.», «Yeah.»…
        for (text, run) in [("Thank you.", 0.02), ("Gracias.", 0.02), ("Yeah.", 0.12), ("No.", 0.16), ("Bye.", 0.08), ("vois symptoms cheg", 0.04)] {
            XCTAssertEqual(SpeechGate.decide(text: text, signals: sig(run: run, lang: 0.6)), .noSpeech(.shortVoice), text)
        }
    }

    func testBreathingAndFanWithHallucinatedThankYouAreNotPasted() {
        // Medido: ventilador (racha 0,30, idioma 0,92), respiración (0,56 / 0,89 y 0,30 / 0,84): la energía sola no basta, los frena la frase.
        for (run, lang) in [(0.30, 0.92), (0.56, 0.89), (0.30, 0.84)] {
            XCTAssertEqual(SpeechGate.decide(text: "Thank you.", signals: sig(run: run, lang: lang)), .noSpeech(.hallucination))
        }
    }

    func testGibberishWithVeryLowLogprobIsNotPasted() {
        // Medido: teclado fuerte con racha de 0,66 s (el caso extra de estrés) y avg_logprob −5 a −8.
        XCTAssertEqual(SpeechGate.decide(text: "Touchstone Fear Fear", signals: sig(run: 0.66, logprob: -5.2, lang: 0.6)), .noSpeech(.lowLogprob))
    }

    func testSubtitleCreditsAreAlwaysHallucinationWithLittleVoice() {
        let credits = "Subtítulos realizados por la comunidad de Amara.org"
        XCTAssertEqual(SpeechGate.decide(text: credits, signals: sig(run: 1.2, voiced: 1.2, dur: 2, lang: 0.99, top: "es", topProb: 0.99)), .noSpeech(.hallucination))
        XCTAssertEqual(SpeechGate.decide(text: "Sottotitoli creati dalla comunità di Amara.org", signals: sig(run: 0.5, lang: 0.9)), .noSpeech(.hallucination))
        // Con 5 s de voz sostenida ya no es una alucinación de silencio: es alguien leyendo eso en voz alta.
        XCTAssertEqual(SpeechGate.decide(text: credits, signals: sig(run: 4.5, voiced: 5, dur: 6, lang: 0.99, top: "es", topProb: 0.99)), .paste)
    }

    func testNoSpeechProbRuleOfWhisperItself() {
        XCTAssertEqual(SpeechGate.decide(text: "hola", signals: sig(run: 1.0, logprob: -1.1, nsp: 0.9)), .noSpeech(.noSpeechProb))
        XCTAssertEqual(SpeechGate.decide(text: "hola", signals: sig(run: 1.0, logprob: -0.5, nsp: 0.9)), .paste)       // seguro de su texto: se pega
    }

    // MARK: lo que SÍ se pega (control +)

    func testRealShortWordsArePasted() {
        // Medido (palabras sueltas 0,5-1 s): sí 0,32 · ok 0,24 · vale 0,44 (sale como francés 0,77) · claro 0,30 · perfecto 0,22.
        let cases: [(String, Double, String, Double)] = [("Sí.", 0.32, "es", 0.93), ("Oh", 0.24, "en", 0.63), ("Vale.", 0.44, "fr", 0.77),
                                                           ("Claro.", 0.30, "es", 0.97), ("perfecto", 0.22, "es", 0.96)]
        for (text, run, top, topProb) in cases {
            XCTAssertEqual(SpeechGate.decide(text: text, signals: sig(run: run, dur: 0.7, logprob: -0.6, lang: 0.7, top: top, topProb: topProb)), .paste, text)
        }
    }

    func testValeDetectedAsFrenchIsNotEatenByDefault() {
        // Un caso medido: la regla de idioma ajeno está apagada porque se comía este «vale» real.
        let s = sig(run: 0.44, dur: 0.75, logprob: -0.47, lang: 0.50, top: "fr", topProb: 0.77)
        XCTAssertEqual(SpeechGate.decide(text: "Vale.", signals: s), .paste)
        var cfg = SpeechGateConfig.standard; cfg.foreignEnabled = true
        XCTAssertEqual(SpeechGate.decide(text: "Vale.", signals: s, config: cfg), .noSpeech(.foreignLanguage))
    }

    func testRealThankYouWithClearEnglishIsPasted() {
        // Medido: «Thank you.» dicho por una voz inglesa → racha 0,60, idioma 0,97. Una alucinación de silencio: idioma 0,55-0,92.
        XCTAssertEqual(SpeechGate.decide(text: "Thank you.", signals: sig(run: 0.60, dur: 0.94, lang: 0.97, top: "en", topProb: 0.71)), .paste)
    }

    func testRealShortPhrasesArePasted() {
        XCTAssertEqual(SpeechGate.decide(text: "Nos vemos mañana a las 10.", signals: sig(run: 1.28, dur: 1.73, logprob: -0.18, lang: 1.0, top: "es", topProb: 0.99)), .paste)
        XCTAssertEqual(SpeechGate.decide(text: "Debo llamar a la gente.", signals: sig(run: 1.42, dur: 1.81, logprob: -0.92, lang: 0.59, top: "es", topProb: 0.28)), .paste)
    }

    func testWhatLooksLikeAHallucinationButWithRealVoiceIsPasted() {
        // Frase de la lista dentro de un dictado largo y claro: se pega (la lista solo cuenta con poca evidencia).
        XCTAssertEqual(SpeechGate.decide(text: "Gracias por ver", signals: sig(run: 2.5, voiced: 2.8, dur: 3.2, logprob: -0.2, lang: 0.99, top: "es", topProb: 0.99)), .paste)
    }

    // MARK: apagada, sin señales, enganche

    func testDisabledGatePastesAnythingWithText() {
        var cfg = SpeechGateConfig.standard; cfg.enabled = false
        XCTAssertEqual(SpeechGate.decide(text: "Thank you.", signals: sig(run: 0.0), config: cfg), .paste)
        XCTAssertEqual(SpeechGate.decide(text: "", signals: sig(run: 0.0), config: cfg), .noSpeech(.empty))      // vacío no se pega nunca
    }

    func testNoSignalsPastesText() {
        XCTAssertEqual(SpeechGate.decide(text: "Thank you.", signals: nil), .paste)       // motor antiguo o falso: como antes
    }

    func testFilteredEmptiesTextWhenNoSpeechAndKeepsEverythingElse() {
        let silent = TranscriptionResult(text: "Thank you.", language: "en", engineMs: 590, biasTokens: 3, signals: sig(run: 0.0, lang: 0.6))
        let f = SpeechGate.filtered(silent)
        XCTAssertEqual(f.text, ""); XCTAssertEqual(f.language, "en"); XCTAssertEqual(f.engineMs, 590); XCTAssertEqual(f.biasTokens, 3)
        XCTAssertEqual(f.signals, silent.signals)
        let voice = TranscriptionResult(text: "Nos vemos mañana.", language: "es", engineMs: 590, signals: sig(run: 1.4, lang: 0.99))
        XCTAssertEqual(SpeechGate.filtered(voice), voice)
    }

    func testHallucinationListIsNormalizedAndDocumented() {
        XCTAssertEqual(Hallucinations.classify("  THANK YOU!  "), .common)
        XCTAssertEqual(Hallucinations.classify("¡Gracias por ver el vídeo!"), .common)
        XCTAssertEqual(Hallucinations.classify("Subtítulos en español de Amara.org"), .credits)
        XCTAssertEqual(Hallucinations.classify("Thank you for the report, I will send it today"), .none)   // solo frases ENTERAS
        XCTAssertEqual(Hallucinations.classify(""), .none)
    }

    // MARK: lectura de las señales y con el ayudante (falso)

    func testSignalsParseFromEngineJSONAndRejectMissingBasics() {
        let ok: [String: Any] = ["duration_s": 1.5, "voiced_s": 0.0, "voiced_run_s": 0.0, "language_prob": 0.79, "language_top": "en",
                                 "segments": [["start": 0.0, "end": 1.5, "no_speech_prob": 6.4e-11, "avg_logprob": -0.22, "compression_ratio": 0.556]]]
        let s = SpeechSignals(json: ok)
        XCTAssertEqual(s?.voicedRunS, 0.0); XCTAssertEqual(s?.segments.count, 1); XCTAssertEqual(s?.avgLogprob ?? 0, -0.22, accuracy: 1e-9)
        XCTAssertEqual(s?.languageTop, "en")
        XCTAssertNil(SpeechSignals(json: ["duration_s": 1.0]))
    }

    func testAvgLogprobIsDurationWeighted() {
        let s = SpeechSignals(segments: [SegmentSignal(start: 0, end: 9, noSpeechProb: 0, avgLogprob: -0.1), SegmentSignal(start: 9, end: 10, noSpeechProb: 0, avgLogprob: -5)],
                              durationS: 10, voicedS: 9, voicedFrac: 0.9, voicedRunS: 8)
        XCTAssertEqual(s.avgLogprob ?? 0, -0.59, accuracy: 1e-9)
    }

    func testEngineClientDeliversSignalsAndGateFiltersHallucination() throws {
        let dir = try makeTempDir("gate"); defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.wav"); try writeTestWAV(u, seconds: 0.3)
        let silent = EngineClient(launch: fakeEngineLaunch(mode: "halluc-silence")); defer { silent.shutdown() }
        let r = try silent.transcribe(wav: u, language: nil, bias: nil, timeout: 10)
        XCTAssertEqual(r.text, "Thank you."); XCTAssertNotNil(r.signals)
        XCTAssertEqual(SpeechGate.decide(r), .noSpeech(.shortVoice))
        XCTAssertEqual(SpeechGate.filtered(r).text, "")
        let voice = EngineClient(launch: fakeEngineLaunch(mode: "voice-signals")); defer { voice.shutdown() }
        let v = try voice.transcribe(wav: u, language: nil, bias: nil, timeout: 10)
        XCTAssertEqual(SpeechGate.filtered(v).text, "Nos vemos mañana a las diez.")
        // El control del banco: sin pedir señales, el ayudante no las manda y la puerta no decide nada.
        silent.requestSignals = false
        let old = try silent.transcribe(wav: u, language: nil, bias: nil, timeout: 10)
        XCTAssertNil(old.signals); XCTAssertEqual(SpeechGate.filtered(old).text, old.text)
    }

    // MARK: los bancos de audio están completos y son lo que dicen ser

    func testFixtureBanksAreComplete() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: root.appendingPathComponent("silencio").path),
                          "sin los audios de prueba (no se reparten: se generan con scripts/banco/generar-audios.sh; ver Tests/Fixtures/LEEME.md)")
        let sil = try wavFiles(root.appendingPathComponent("silencio")), cort = try wavFiles(root.appendingPathComponent("cortas"))
        XCTAssertEqual(sil.count, 20)
        for f in sil { let d = try WAVReader.read(f).durationSeconds; XCTAssertTrue((0.29...4.01).contains(d), "\(f.lastPathComponent) dura \(d)") }
        let frases = cort.filter { $0.lastPathComponent.hasPrefix("es-") || $0.lastPathComponent.hasPrefix("it-") }
        XCTAssertEqual(frases.count, 20)
        for f in frases { let d = try WAVReader.read(f).durationSeconds; XCTAssertTrue((1.5...3.0).contains(d), "\(f.lastPathComponent) dura \(d)") }
        let text = try String(contentsOf: root.appendingPathComponent("cortas/frases.txt"), encoding: .utf8)
        for f in cort { XCTAssertTrue(text.contains(f.deletingPathExtension().lastPathComponent + "|"), "falta en frases.txt: \(f.lastPathComponent)") }
    }

    private func wavFiles(_ dir: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".wav") }.sorted().map { dir.appendingPathComponent($0) }
    }
}
