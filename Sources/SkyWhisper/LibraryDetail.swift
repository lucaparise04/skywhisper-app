import SwiftUI
import SkyWhisperCore

/// La fila abierta: cuándo y cómo se dictó, el texto, Volver a pegar / Copiar, el audio, lo que dijiste y los datos.
struct LibraryDetail: View {
    let row: RecordingRow
    @ObservedObject var app: AppModel
    let format: LibraryFormat
    let audio: AudioPlayerModel?
    @Environment(\.colorScheme) private var scheme
    @State private var copied = false
    @State private var rawCopied = false
    @State private var repasteNote: String?
    /// «Reintentar»: qué pasó la última vez en esta pantalla.
    @State private var retryNote: String?
    /// Nombres a los que el usuario ya dijo «No corregir esto» en esta pantalla (para dar la respuesta al instante).
    @State private var excepted: Set<String> = []
    /// Corregir el texto aquí mismo. `draft` es lo que se escribe; al guardar, el texto transcrito no se pierde.
    @State private var editing: Bool
    @State private var draft = ""
    @State private var learnedNote: String?
    @FocusState private var editorFocused: Bool

    init(row: RecordingRow, app: AppModel, format: LibraryFormat, audio: AudioPlayerModel?) {
        self.row = row; self.app = app; self.format = format; self.audio = audio
        let asked = app.editRequestId == row.id
        _editing = State(initialValue: asked)
        _draft = State(initialValue: asked ? AppModel.finalText(row) : "")
    }

    private var dark: Bool { scheme == .dark }
    private var finalText: String { AppModel.finalText(row) }
    private var words: Int { finalText.split(whereSeparator: { $0.isWhitespace }).count }
    private var hasCleanup: Bool { !(row.llmResult ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            // Franja fija: las acciones no se van abajo con un dictado largo ni quedan fuera de la vista a tamaño mínimo.
            header
            Rectangle().fill(Theme.lineSoft(dark)).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if row.pasteOutcome == "secure_input" { secureNote }
                    if row.awaitsTranscription || row.wasSilent { pendingBlock }
                    else if editing { editor } else {
                        Text(finalText).font(.system(size: words > 48 ? 15 : 18)).lineSpacing(words > 48 ? 8 : 9)
                            .foregroundStyle(Theme.label(dark)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        editedNote
                    }
                    audioBlock
                    corrected
                    said
                    Rectangle().fill(Theme.lineSoft(dark)).frame(height: 1)
                    dataColumns
                }
                // Ancho de lectura: a 1680 de ancho las líneas llegaban a ≈ 180 caracteres y la onda se estiraba.
                .frame(maxWidth: Theme.Metrics.readingWidth, alignment: .leading)
                .padding(.horizontal, 30).padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { consumeEditRequest() }
        .onChange(of: app.editRequestId) { _, _ in consumeEditRequest() }
    }

    // MARK: corregir

    private func consumeEditRequest() {
        guard app.editRequestId == row.id else { return }
        app.editRequestId = nil
        if !editing { startEditing() } else { editorFocused = true }
    }

    private func startEditing() { draft = finalText; learnedNote = nil; editing = true; DispatchQueue.main.async { editorFocused = true } }

    private func saveEditing() {
        let learned = app.saveCorrection(row: row, text: draft)
        editing = false
        if let first = learned.first {
            learnedNote = learned.count == 1 ? L("library.learned.one", first.word) : L("library.learned.more", first.word, learned.count - 1)
        } else { learnedNote = nil }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $draft).font(.system(size: 16)).lineSpacing(6).scrollContentBackground(.hidden).focused($editorFocused)
                .padding(10).frame(minHeight: 140).modifier(FieldBox(radius: 10, focused: editorFocused))
                .accessibilityLabel(L("library.editor.a11y"))
            Text(app.current.learnFromCorrections ? L("library.editor.hint.learn") : L("library.editor.hint.noLearn"))
                .font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(L("library.saveCorrection")) { saveEditing() }.buttonStyle(SkyActionButtonStyle(kind: .primary, large: true))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.return, modifiers: .command)
                Button(L("common.cancel")) { editing = false }.buttonStyle(SkyActionButtonStyle(large: true)).keyboardShortcut(.cancelAction)
            }
        }
    }

    /// Bajo el texto: que está corregido a mano, lo que se aprendió y cómo volver al texto pegado.
    @ViewBuilder private var editedNote: some View {
        if let learnedNote {
            Label(learnedNote, systemImage: "sparkles").font(.system(size: 12.5)).foregroundStyle(Theme.accentText(dark))
        }
        if row.editedResult != nil {
            HStack(spacing: 8) {
                Text(L("library.edited.note")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                Button(L("library.edited.revert")) { app.revertCorrection(row: row); learnedNote = nil }.buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentText(dark))
            }
        }
    }

    // MARK: piezas

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(format.when(row.createdAt)).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.label(dark))
            Text(format.origin(source: row.source)).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: la franja de arriba: cuándo, las acciones y dónde se pega

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            // De más a menos sitio: todo en una línea · título arriba y botones enteros debajo · título y botones compactos en una línea ·
            // título arriba y botones compactos debajo. Cada variante se usa solo si cabe: nunca se parte un botón letra a letra.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) { titleBlock; Spacer(minLength: 8); actions(compact: false) }
                VStack(alignment: .leading, spacing: 10) { titleBlock; actions(compact: false) }
                HStack(alignment: .top, spacing: 16) { titleBlock; Spacer(minLength: 8); actions(compact: true) }
                VStack(alignment: .leading, spacing: 10) { titleBlock; actions(compact: true) }
            }
            if let note = headerNote {
                Text(note).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
            }
        }
        // Mismo ancho de lectura que el contenido: a 1680 los botones no se van al otro extremo de la ventana, lejos del texto.
        .frame(maxWidth: Theme.Metrics.readingWidth, alignment: .leading)
        .padding(.horizontal, 30).padding(.top, 20).padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// La línea pequeña bajo los botones: dónde se pega, lo que acaba de pasar o qué hace «Reintentar».
    private var headerNote: String? {
        if row.awaitsTranscription { return retryNote ?? L("library.retry.note") }
        if row.wasSilent || editing { return nil }
        return repasteNote ?? destination
    }

    @ViewBuilder private func actions(compact: Bool) -> some View {
        if editing {
            HStack(spacing: 10) {
                Button(L("library.saveCorrection")) { saveEditing() }.buttonStyle(SkyActionButtonStyle(kind: .primary, large: true))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.return, modifiers: .command).fixedSize()
                Button(L("common.cancel")) { editing = false }.buttonStyle(SkyActionButtonStyle(large: true)).keyboardShortcut(.cancelAction).fixedSize()
            }
        } else if row.awaitsTranscription {
            let busy = app.retrying.contains(row.id)
            Button { retry() } label: { Label(busy ? L("library.transcribing") : L("library.row.retry"), systemImage: "arrow.clockwise").lineLimit(1) }
                .buttonStyle(SkyActionButtonStyle(kind: .primary, large: true)).disabled(busy).fixedSize()
        } else if !row.wasSilent {
            HStack(spacing: 10) {
                Button { repaste() } label: {
                    Label(L("library.repaste"), systemImage: "doc.on.clipboard.fill").font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).fixedSize().padding(.horizontal, 16).frame(height: Theme.Metrics.bigButtonHeight)
                }
                .buttonStyle(.plain).foregroundStyle(.white).background(Capsule().fill(Theme.accent(dark)))
                secondaryButton(copied ? L("common.copied") : L("common.copy"), symbol: copied ? "checkmark" : "doc.on.doc", compact: compact, hint: L("library.copyText"), sizing: L("common.copied")) {
                    app.copy(finalText); copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                }
                secondaryButton(L("library.fix"), symbol: "pencil", compact: compact, hint: L("library.fix.hint")) { startEditing() }
            }
        }
    }

    /// Botón en cápsula de 32; `compact` = solo el icono (con su ayuda y su nombre para VoiceOver), para cuando el ancho no da para los tres.
    /// `sizing`: el texto más largo que puede tener el botón; se reserva su ancho para que «Copiar» → «Copiado» no cambie el reparto de la franja.
    private func secondaryButton(_ title: String, symbol: String, compact: Bool, hint: String, sizing: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if compact { Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: Theme.Metrics.bigButtonHeight) }
                else {
                    ZStack {
                        if let sizing { Label(sizing, systemImage: symbol).hidden() }
                        Label(title, systemImage: symbol)
                    }
                    .labelStyle(.titleAndIcon).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize().padding(.horizontal, 16)
                }
            }
            .frame(height: Theme.Metrics.bigButtonHeight)
        }
        .buttonStyle(.plain).foregroundStyle(Theme.label(dark)).background(Capsule().fill(Theme.fill(dark)))
        .help(hint).accessibilityLabel(title)
    }

    /// Un dictado con audio y sin texto: dice por qué. «Reintentar» está arriba, en la franja de acciones. El texto, al acabar, queda aquí y en
    /// el portapapeles (no se pega solo).
    private var pendingBlock: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: row.wasSilent ? "speaker.slash" : "exclamationmark.triangle.fill").foregroundStyle(Theme.warningIcon(dark))
            Text(row.wasSilent ? L("library.row.silent") : L("library.pending.unwritten"))
                .font(.system(size: 13)).foregroundStyle(Theme.warning(dark)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 10).fill(Theme.warningFill(dark)))
    }

    private func retry() {
        retryNote = nil
        app.retry(id: row.id) { outcome in
            switch outcome {
            case .done: retryNote = L("library.retry.done")
            case .noSpeech: retryNote = nil
            case .failed(let m): retryNote = "\(m)"
            case .missing: retryNote = L("library.retry.missing")
            }
        }
    }

    private var secureNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warningIcon(dark))
            Text(L("library.secure.note")).font(.system(size: 13)).foregroundStyle(Theme.warning(dark))
        }
        .padding(.horizontal, 12).padding(.vertical, 9).background(RoundedRectangle(cornerRadius: 10).fill(Theme.warningFill(dark)))
    }

    private var destination: String {
        if let n = app.previousAppName { return L("library.destination.app", n) }
        return L("library.destination.unknown")
    }

    private func repaste() {
        app.repaste(finalText) { r in
            switch r {
            case .pasted(let a): repasteNote = L("library.repaste.done", a)
            case .copiedOnly: repasteNote = L("library.repaste.copied")
            case .failed: app.copy(finalText); repasteNote = L("library.repaste.failed")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { repasteNote = nil }
        }
    }

    @ViewBuilder private var audioBlock: some View {
        if let audio {
            AudioBar(player: audio)
            if row.source == "recovered" {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.labelSecondary(dark))
                    Text(saidNote(nil)).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "speaker.slash").foregroundStyle(Theme.labelSecondary(dark))
                Text(format.missingAudioNote(source: row.source, createdAt: row.createdAt))
                    .font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: lo que se corrigió

    @ViewBuilder private var corrected: some View {
        let items = Corrections.decode(row.correctionsJson)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    switch item.kind {
                    case .name:
                        let key = NameCorrector.heardKey(item.from)
                        let done = excepted.contains(key) || app.current.nameExceptions.contains(where: { NameCorrector.heardKey($0) == key })
                        // En una línea si cabe; si no (italiano o inglés al ancho mínimo), el botón pasa debajo: nunca se corta.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { fixedNote(item); fixedAction(done: done, key: key, item: item) }
                            VStack(alignment: .leading, spacing: 6) { fixedNote(item); fixedAction(done: done, key: key, item: item) }
                        }
                    case .rectification:
                        Text(L("library.fixed.rectified", item.from)).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func fixedNote(_ item: CorrectionItem) -> some View {
        Text(L("library.fixed.name", item.from, item.to)).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func fixedAction(done: Bool, key: String, item: CorrectionItem) -> some View {
        if done {
            Text(L("library.fixed.noMore")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        } else {
            Button(L("library.fixed.dont")) {
                try? app.settings.update { $0.addNameException(heard: item.from) }
                excepted.insert(key)
            }
            .buttonStyle(SkyActionButtonStyle()).fixedSize()
        }
    }

    // MARK: lo que dijiste

    @ViewBuilder private var said: some View {
        if !row.rawResult.isEmpty, row.source != "recovered" {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(L("library.said.title")).font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.label(dark))
                    Button { app.copy(row.rawResult); rawCopied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { rawCopied = false } } label: {
                        Image(systemName: rawCopied ? "checkmark" : "doc.on.doc").font(.system(size: 12)).foregroundStyle(Theme.accentText(dark))
                    }
                    .buttonStyle(.plain).help(L("library.said.copy")).accessibilityLabel(L("library.said.copy"))
                }
                let diff = hasCleanup ? LibraryDiff.compare(raw: row.rawResult, final: finalText) : nil
                Text(styled(diff)).font(.system(size: 13)).lineSpacing(5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Text(saidNote(diff)).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func styled(_ diff: LibraryDiff.Result?) -> AttributedString {
        guard let diff else { var a = AttributedString(row.rawResult); a.foregroundColor = Theme.labelSecondary(dark); return a }
        // Las palabras quitadas seguidas son UN tramo y los espacios van fuera de la raya: «o sea,» y no «o» «sea,» con cajas sueltas.
        var out = AttributedString()
        for t in LibraryDiff.runs(diff.tokens) {
            var piece = AttributedString(t.text)
            if t.removed { piece.strikethroughStyle = .single; piece.foregroundColor = Theme.voice(dark); piece.backgroundColor = Theme.voiceFill(dark) }
            else { piece.foregroundColor = Theme.labelSecondary(dark) }
            out += piece
        }
        return out
    }

    private func saidNote(_ diff: LibraryDiff.Result?) -> String {
        if row.source == "recovered" { return L("library.said.recovered") }
        guard let diff else { return L("library.said.raw") }
        return LibraryDiff.cleanedNote(removed: diff.removedCount)
    }

    // MARK: datos

    private var dataColumns: some View {
        let datos = [(L("library.data.duration"), format.duration(ms: row.durationMs)), (L("library.data.words"), format.count(row.wordCount)), (L("library.data.language"), LibraryFormat.languageTag(row.language)),
                     (L("library.data.pasteDelay"), format.pasteDelay(source: row.source, timingsJson: row.timingsJson))]
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(datos.enumerated()), id: \.offset) { i, d in
                    if i > 0 { Spacer(minLength: 12) }
                    dato(d.0, d.1)
                }
            }
            Grid(alignment: .topLeading, horizontalSpacing: 28, verticalSpacing: 12) {
                GridRow { dato(datos[0].0, datos[0].1); dato(datos[1].0, datos[1].1) }
                GridRow { dato(datos[2].0, datos[2].1); dato(datos[3].0, datos[3].1) }
            }
        }
    }

    private func dato(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
            Text(value).font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(Theme.label(dark))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// Reproductor: botón redondo de 36, las 76 barras y la duración `m:ss`.
struct AudioBar: View {
    @ObservedObject var player: AudioPlayerModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 14) {
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 14)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(Circle().fill(Theme.accent(dark)))
            }
            .buttonStyle(.plain).accessibilityLabel(player.isPlaying ? L("library.audio.pause") : L("library.audio.play"))
            WaveformView(peaks: player.peaks, progress: player.progress) { player.seek(to: $0) }.frame(height: 36)
            Text(LibraryFormat.clock(player.seconds)).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.labelSecondary(dark))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(Theme.group(dark)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.lineSoft(dark), lineWidth: 1))
    }
}
