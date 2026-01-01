import Foundation

/// Cómo acaba un «Reintentar» de la Biblioteca.
public enum RetryOutcome: Equatable, Sendable {
    /// Transcrito: el texto ya está en la fila. NO se pegó (el usuario puede estar en otra app): quien lo pidió lo copia al portapapeles.
    case done(String)
    /// El audio no tenía voz: la fila deja de pedir reintento.
    case noSpeech
    /// El motor volvió a fallar: la fila sigue igual, con su audio.
    case failed(String)
    /// La fila o su audio ya no existen.
    case missing
}

extension DictationController {
    /// Transcribe otra vez el audio guardado de una fila «Sin transcribir». Deja el texto en la fila y **no lo pega**.
    /// `completion` se llama en un hilo de fondo.
    public func retryTranscription(id: String, completion: @escaping @Sendable (RetryOutcome) -> Void) {
        lock.lock(); let cfg = config; lock.unlock()
        guard let history, let row = try? history.fetch(id: id), let rel = row.audioPath else { completion(.missing); return }
        let wav = paths.root.appendingPathComponent(rel)
        guard FileManager.default.fileExists(atPath: wav.path) else { completion(.missing); return }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            defer { group.leave() }
            do {
                try? WAVRepair.repairIfNeeded(wav)                         // un audio cortado a la fuerza: la cabecera no dice lo que hay
                let r = try transcribeWithRetry(wav: wav, durationMs: row.durationMs, cfg: cfg)
                let raw = SpeechGate.filtered(r).text
                var refined = refine(raw: raw, cfg: cfg, wav: wav, language: r.language)
                refined.text = VoiceShortcutApplier.apply(refined.text, shortcuts: cfg.voiceShortcuts).text      // F3a · 5.3
                var fixed = row
                fixed.language = r.language; fixed.processingMs = r.engineMs
                fixed.rawResult = raw; fixed.wordCount = raw.split(whereSeparator: { $0.isWhitespace }).count
                if refined.text.isEmpty {
                    fixed.result = ""; fixed.pasteOutcome = PasteOutcome.none.rawValue
                } else {
                    fixed.result = refined.text; fixed.cleanupOutcome = "off"; fixed.pasteOutcome = PasteOutcome.none.rawValue
                    fixed.correctionsJson = Corrections.encode(refined.fixes.filter { $0.kind == .rectification || refined.text.contains($0.to) })
                }
                try history.replace(fixed)
                log?.info("retry_done", ["empty": .int(refined.text.isEmpty ? 1 : 0)])
                completion(refined.text.isEmpty ? .noSpeech : .done(refined.text))
            } catch {
                log?.error("retry_failed", ["error": .code(String(describing: error).prefix(40).description)])
                completion(.failed(TranscriptionFailure.message(for: error)))
            }
        }
    }

    /// Al abrir la app, cada carpeta de `recordings/` con audio y SIN fila (una caída a mitad de un dictado, un corte de luz) recibe
    /// una fila «Sin transcribir» para poder reintentarla. No se borra ni se mueve ningún audio. Devuelve cuántas filas creó
    /// (con `dryRun` solo las cuenta: no escribe nada, ni siquiera arregla cabeceras).
    @discardableResult
    public func recoverOrphanAudio(dryRun: Bool = false) -> Int {
        guard let history, let refs = try? history.audioReferences() else { return 0 }
        lock.lock(); let cfg = config; lock.unlock()
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: paths.recordings.path)) ?? []
        var created = 0
        for name in names.sorted() where !refs.ids.contains(name) {
            let rel = "recordings/\(name)/output.wav"
            guard !refs.audioPaths.contains(rel) else { continue }
            let dirURL = paths.recordings.appendingPathComponent(name, isDirectory: true)
            if fm.fileExists(atPath: dirURL.appendingPathComponent(Self.privateMarker).path) {      // era un dictado privado: se borra, no se recupera
                if !dryRun { try? fm.removeItem(at: dirURL); log?.info("private_orphan_removed", [:]) }
                continue
            }
            if cfg.noSave { continue }                                                              // modo privado encendido ahora: no se crea ninguna fila (el audio no se toca)
            let wav = paths.root.appendingPathComponent(rel)
            guard let size = (try? fm.attributesOfItem(atPath: wav.path)[.size] as? Int), size > 44 else { continue }   // solo cabecera: no es audio
            if dryRun { if (try? WAVRepair.needsRepair(wav)) != nil { created += 1 }; continue }     // el ensayo no escribe nada
            do { try WAVRepair.repairIfNeeded(wav) } catch { log?.error("recover_header_failed", [:]); continue }       // no es un WAV nuestro: no se toca
            let started = Int(name).map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? Date()
            let row = RecordingRow(id: name, createdAt: started, durationMs: max(0, (size - 44) / 32), modelName: cfg.modelName,
                                   rawResult: "", audioPath: rel, source: cfg.recordingSource, pasteOutcome: PasteOutcome.failed.rawValue)
            if (try? history.insert(row)) != nil { created += 1 }
        }
        if created > 0 { log?.info("audio_recovered", ["rows": .int(created)]) }
        return created
    }
}
