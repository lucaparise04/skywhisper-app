import SwiftUI
import SkyWhisperCore

/// Diccionario: palabras y reemplazos. Añadir arriba, editar en su sitio, borrar con deshacer. Todo se guarda por
/// `SettingsController` y el siguiente dictado lo usa.
struct DictionaryView: View {
    @ObservedObject var app: AppModel
    @StateObject private var model: DictionaryModel
    @StateObject private var voice: VoiceShortcutsModel
    @Environment(\.colorScheme) private var scheme

    private enum Field: Hashable { case newWord, newOriginal, newWith, editWord, editOriginal, editWith }
    @FocusState private var focus: Field?
    @FocusState private var searchFocused: Bool
    @State private var newWord = ""
    @State private var newOriginal = ""
    @State private var newWith = ""
    @State private var addError: DictionaryError?
    @State private var editingWord: String?
    @State private var editingRep: String?
    @State private var editText = ""
    @State private var editOriginal = ""
    @State private var editWith = ""

    init(app: AppModel) {
        self.app = app
        _model = StateObject(wrappedValue: DictionaryModel(
            settings: SettingsAccess(controller: app.settings), issues: { app.settings.issues }, historyURL: app.paths.history,
            countTokens: { text in
                guard app.engineReady, let f = app.countTokens else { throw EngineError.notRunning }     // sin motor listo no se le pregunta nada
                return try f(text)
            }))
        _voice = StateObject(wrappedValue: VoiceShortcutsModel(settings: SettingsAccess(controller: app.settings)))
    }

    /// Para las capturas sin pantalla: un modelo ya armado.
    init(app: AppModel, model: DictionaryModel) {
        self.app = app; _model = StateObject(wrappedValue: model)
        _voice = StateObject(wrappedValue: VoiceShortcutsModel(settings: SettingsAccess(controller: app.settings)))
    }

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            SectionHeader(L("section.dictionary"), subtitle: model.counts) {
                SearchField(text: $model.search, prompt: L("common.search"), width: 210, focus: $searchFocused)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(model.warnings, id: \.self) { warning($0, dark: dark) }
                    tabs(dark: dark)
                    switch model.tab {
                    case .words: addBox(dark: dark); words(dark: dark)
                    case .replacements: addBox(dark: dark); replacements(dark: dark)
                    case .voice: VoiceShortcutsSection(model: voice)
                    }
                }
                .padding(.leading, Theme.Metrics.contentLeading).padding(.trailing, 22).padding(.bottom, 24)
            }
            if model.tab == .words, !model.vocabulary.isEmpty { quotaFooter(model.quota, dark: dark) }
        }
        .overlay(alignment: .bottom) {
            if let m = model.undoMessage { UndoStrip(message: m) { model.undo() }.padding(.bottom, 22).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.easeOut(duration: 0.2), value: model.undoMessage)
        .background(undoShortcut)
        .searchShortcut($searchFocused)
        .onReceive(app.$current) { _ in model.reload(); voice.reload() }
        .onChange(of: app.engineReady) { _, _ in model.reload() }
        .onChange(of: model.tab) { _, _ in addError = nil; cancelEdits() }
        .onAppear { model.reload() }
    }

    /// ⌘Z deshace el último borrado (salvo si se está escribiendo: ahí deshace el campo de texto).
    private var undoShortcut: some View {
        Button(L("common.undo")) { model.undo() }.keyboardShortcut("z", modifiers: .command)
            .disabled(!model.canUndo || focus != nil || searchFocused).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }

    // MARK: piezas

    private func warning(_ text: String, dark: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warningIcon(dark)).font(.system(size: 14))
            Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.warning(dark)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.warningFill(dark)))
        .accessibilityElement(children: .combine)
    }

    private func tabs(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("dictionary.list"), selection: $model.tab) {
                Text(L("dictionary.tab.words", model.vocabulary.count)).tag(DictionaryTab.words)
                Text(L("dictionary.tab.replacements", model.replacements.count)).tag(DictionaryTab.replacements)
                Text("\(VoiceShortcutsText.tabTitle)  \(voice.count)").tag(DictionaryTab.voice)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420).monospacedDigit()
            Text(model.tab == .words ? L("dictionary.help.words")
                 : model.tab == .voice ? VoiceShortcutsText.help
                 : L("dictionary.help.replacements"))
                .font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark))
            if model.tab != .voice { learnedFilter(dark: dark) }
        }
    }

    /// Lo que SkyWhisper aprendió de tus correcciones: cuántas hay y un filtro para verlas solas.
    @ViewBuilder private func learnedFilter(dark: Bool) -> some View {
        let n = model.learnedCount
        if n > 0 || model.onlyLearned {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(Theme.accentText(dark))
                Text(Lcount("dictionary.learned.count", n))
                    .font(.system(size: 12.5)).foregroundStyle(Theme.labelSecondary(dark))
                Toggle(L("dictionary.learned.filter"), isOn: $model.onlyLearned).toggleStyle(.switch).controlSize(.mini).tint(Theme.switchOn(dark))
                    .font(.system(size: 12.5)).foregroundStyle(Theme.label(dark))
            }
        }
    }

    private func fieldLabel(_ title: String, error: String?, dark: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)).accessibilityLabel(L("common.error", error)) }
        }
    }

    private func addBox(dark: Bool) -> some View {
        let isWords = model.tab == .words
        return HStack(alignment: .bottom, spacing: 10) {
            if isWords {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel(L("dictionary.field.word"), error: addError?.message, dark: dark)
                    TextField("", text: $newWord).textFieldStyle(.plain).font(.system(size: 13)).focused($focus, equals: .newWord)
                        .accessibilityLabel(L("dictionary.field.word")).fieldHint(L("dictionary.field.wordHint"), isEmpty: newWord.isEmpty)
                        .padding(.horizontal, 10).frame(height: 30).modifier(FieldBox(focused: focus == .newWord))
                        .onSubmit(add).onChange(of: newWord) { _, _ in addError = nil }
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel(L("dictionary.field.original"), error: addError == .emptyOriginal || isDuplicate ? addError?.message : nil, dark: dark)
                    TextField("", text: $newOriginal).textFieldStyle(.plain).font(.system(size: 13)).focused($focus, equals: .newOriginal)
                        .accessibilityLabel(L("dictionary.field.original")).fieldHint(L("dictionary.field.originalHint"), isEmpty: newOriginal.isEmpty)
                        .padding(.horizontal, 10).frame(height: 30).modifier(FieldBox(focused: focus == .newOriginal))
                        .onSubmit(add).onChange(of: newOriginal) { _, _ in addError = nil }
                }
                Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark)).frame(height: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    fieldLabel(L("dictionary.field.with"), error: addError == .emptyReplacement ? addError?.message : nil, dark: dark)
                    TextField("", text: $newWith).textFieldStyle(.plain).font(.system(size: 13)).focused($focus, equals: .newWith)
                        .accessibilityLabel(L("dictionary.field.with")).fieldHint("Trasmare", isEmpty: newWith.isEmpty)     // i18n:no ejemplo: un nombre propio inventado
                        .padding(.horizontal, 10).frame(height: 30).modifier(FieldBox(focused: focus == .newWith))
                        .onSubmit(add).onChange(of: newWith) { _, _ in addError = nil }
                }
            }
            Button(L("common.add"), action: add).buttonStyle(SkyActionButtonStyle(kind: .primary)).frame(height: 30)
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
        .skyBox()
    }

    private var isDuplicate: Bool { if case .duplicate = addError { return true } else { return false } }

    private func add() {
        let err: DictionaryError?
        if model.tab == .words {
            err = model.addWord(newWord)
            if err == nil { newWord = ""; focus = .newWord }
        } else {
            err = model.addReplacement(original: newOriginal, with: newWith)
            if err == nil { newOriginal = ""; newWith = ""; focus = .newOriginal }
        }
        addError = err
        if err == nil { model.search = "" }
        else if model.tab == .replacements { focus = (err == .emptyReplacement) ? .newWith : .newOriginal }
        else { focus = .newWord }
    }

    private func cancelEdits() { editingWord = nil; editingRep = nil }

    // MARK: palabras

    @ViewBuilder private func words(dark: Bool) -> some View {
        let list = model.visibleWords
        if list.isEmpty {
            if model.onlyLearned { EmptyNote(symbol: "sparkles", title: L("dictionary.empty.noLearnedWords.title"), text: L("dictionary.empty.noLearnedWords.text")) }
            else if model.search.isEmpty { EmptyNote(symbol: "character.book.closed", title: L("dictionary.empty.noWords.title"), text: L("dictionary.empty.noWords.text")) }
            else { EmptyNote(symbol: "magnifyingglass", title: L("dictionary.empty.noMatch.title", model.search), text: L("dictionary.empty.noMatch.text")) }
        } else {
            ChipFlowLayout(spacing: 8) {
                ForEach(list, id: \.self) { w in
                    if editingWord == w { editChip(w, dark: dark) } else {
                        WordChip(word: w, outside: model.isOutsideBias(w), learnedNote: model.isLearned(w) ? (model.learnedNote(word: w) ?? L("dictionary.word.learnedMark")) : nil,
                                 edit: { startEdit(word: w) }, delete: { model.deleteWord(w) })
                    }
                }
            }
        }
    }

    private func startEdit(word: String) { editText = word; editingWord = word; focus = .editWord }

    private func editChip(_ w: String, dark: Bool) -> some View {
        TextField("", text: $editText).textFieldStyle(.plain).font(.system(size: 13.5)).focused($focus, equals: .editWord)
            .frame(width: max(70, CGFloat(editText.count) * 8 + 8)).padding(.horizontal, 14).frame(height: 30)
            .background(Capsule().fill(Theme.field(dark))).overlay(Capsule().strokeBorder(Theme.focusRing(dark), lineWidth: 3))
            .accessibilityLabel(L("dictionary.chip.editField"))
            .onSubmit { commitWordEdit(w) }
            .onExitCommand { editingWord = nil; focus = nil }
            .onChange(of: focus) { _, f in if f != .editWord, editingWord == w { commitWordEdit(w) } }
    }

    private func commitWordEdit(_ w: String) {
        guard editingWord == w else { return }
        editingWord = nil
        if let e = model.editWord(w, to: editText) { addError = e; model.tab = .words }
    }

    /// El pie del cupo. Siempre ocupa su sitio (sin cupo calculado dice por qué), para que la página no cambie de forma cuando llega.
    private func quotaFooter(_ q: DictionaryQuota?, dark: Bool) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line(dark)).frame(height: 1)
            HStack(spacing: 14) {
                if let q {
                    Capsule().fill(Theme.fill(dark)).frame(width: 120, height: 5)
                        .overlay(alignment: .leading) { Capsule().fill(q.overflows ? Theme.warningIcon(dark) : Theme.control(dark)).frame(width: 120 * q.fraction, height: 5) }
                    Text(q.sentence).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(L("dictionary.quota.waiting")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Theme.Metrics.contentLeading).padding(.vertical, 12).frame(minHeight: 50)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: reemplazos

    @ViewBuilder private func replacements(dark: Bool) -> some View {
        let list = model.visibleReplacements
        if list.isEmpty {
            if model.onlyLearned { EmptyNote(symbol: "sparkles", title: L("dictionary.empty.noLearnedReplacements.title"), text: L("dictionary.empty.noLearnedWords.text")) }
            else if model.search.isEmpty { EmptyNote(symbol: "character.book.closed", title: L("dictionary.empty.noReplacements.title"), text: L("dictionary.empty.noReplacements.text")) }
            else { EmptyNote(symbol: "magnifyingglass", title: L("dictionary.empty.noMatch.title", model.search), text: L("dictionary.empty.noMatch.text")) }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { Rectangle().fill(Theme.lineSoft(dark)).frame(height: 1) }
                    if editingRep == r.id { editRow(r, dark: dark) }
                    else { ReplacementRow(item: r, learnedNote: model.isLearnedReplacement(r.id) ? (model.learnedNote(replacementId: r.id) ?? L("dictionary.replacement.learnedMark")) : nil,
                                          edit: { startEdit(rep: r) }, delete: { model.deleteReplacement(id: r.id) }) }
                }
            }
        }
    }

    private func startEdit(rep r: Replacement) { editOriginal = r.original; editWith = r.with; editingRep = r.id; focus = .editOriginal; addError = nil }

    private func editRow(_ r: Replacement, dark: Bool) -> some View {
        HStack(spacing: 10) {
            TextField(L("dictionary.field.original"), text: $editOriginal).textFieldStyle(.plain).accessibilityLabel(L("dictionary.field.original")).font(.system(size: 13)).focused($focus, equals: .editOriginal)
                .padding(.horizontal, 10).frame(width: 230, height: 28).modifier(FieldBox(focused: focus == .editOriginal))
            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark)).accessibilityHidden(true)
            TextField(L("dictionary.field.with"), text: $editWith).textFieldStyle(.plain).accessibilityLabel(L("dictionary.field.with")).font(.system(size: 13)).focused($focus, equals: .editWith)
                .padding(.horizontal, 10).frame(height: 28).modifier(FieldBox(focused: focus == .editWith))
            Button(L("common.save")) { saveRep(r) }.buttonStyle(SkyActionButtonStyle(kind: .primary))
            Button(L("common.cancel")) { editingRep = nil; focus = nil }.buttonStyle(SkyActionButtonStyle())
            if let e = addError, editingRep == r.id { Text(e.message).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)) }
        }
        .onSubmit { saveRep(r) }.onExitCommand { editingRep = nil; focus = nil }
        .padding(.vertical, 6).frame(minHeight: 40)
    }

    private func saveRep(_ r: Replacement) {
        if let e = model.editReplacement(id: r.id, original: editOriginal, with: editWith) { addError = e; return }
        editingRep = nil; addError = nil; focus = nil
    }
}

/// Ficha de una palabra: cápsula de 30; al pasar el ratón sale la ⓧ. Borde de puntos si no cabe en el sesgo del motor.
private struct WordChip: View {
    let word: String
    let outside: Bool
    /// Si la aprendió la app: cuándo y de qué (marca y ayuda). `nil` = la puso el usuario.
    var learnedNote: String?
    let edit: () -> Void
    let delete: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 6) {
            if learnedNote != nil { Image(systemName: "sparkles").font(.system(size: 10)).foregroundStyle(Theme.accentText(dark)).accessibilityHidden(true) }
            Button(action: edit) { Text(word).font(.system(size: 13.5)).foregroundStyle(outside ? Theme.labelSecondary(dark) : Theme.label(dark)) }
                .buttonStyle(.plain).accessibilityLabel(L("dictionary.a11y.edit", word))
                // Borrar sin ratón: la ⓧ solo existe con el ratón encima. VoiceOver tiene la acción «Borrar» y, con el teclado, Supr.
                .accessibilityAction(named: learnedNote == nil ? L("common.delete") : L("common.remove"), delete)
                .onDeleteCommand(perform: delete)
            if hovering {
                Button(action: delete) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.labelSecondary(dark)) }
                    .buttonStyle(.plain).accessibilityLabel(learnedNote == nil ? L("dictionary.a11y.delete", word) : L("dictionary.a11y.removeLearned", word))
            }
        }
        .padding(.horizontal, 14).frame(height: 30)
        .background(Capsule().fill(Theme.group(dark)))
        .overlay(Capsule().strokeBorder(outside ? Theme.labelSecondary(dark) : Theme.lineSoft(dark),
                                        style: StrokeStyle(lineWidth: 1, dash: outside ? [3] : [])))
        .onHover { hovering = $0 }
        .help(learnedNote.map { L("dictionary.help.learned", $0) } ?? (outside ? L("dictionary.help.outside") : ""))
    }
}

/// Fila de un reemplazo (40 de alto): «cuando dices» (230) → «escribe» (semibold); al pasar el ratón, lápiz y papelera.
private struct ReplacementRow: View {
    let item: Replacement
    var learnedNote: String?
    let edit: () -> Void
    let delete: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 10) {
            Text(item.original).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).lineLimit(1).frame(width: 230, alignment: .leading)
            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark)).accessibilityHidden(true)
            Text(item.with).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark)).lineLimit(1)
            if let n = learnedNote {
                Label(n, systemImage: "sparkles").font(.system(size: 11.5)).foregroundStyle(Theme.accentText(dark)).lineLimit(1).padding(.leading, 6)
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                Button(action: edit) { Image(systemName: "pencil").font(.system(size: 14)) }.accessibilityLabel(L("common.edit"))
                Button(action: delete) { Image(systemName: learnedNote == nil ? "trash" : "xmark.circle").font(.system(size: 15)) }
                    .accessibilityLabel(learnedNote == nil ? L("common.delete") : L("dictionary.a11y.removeLearnedReplacement"))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.accentText(dark)).opacity(hovering ? 1 : 0)
        }
        .frame(height: 40).contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: edit)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: L("common.edit"), edit).accessibilityAction(named: L("common.delete"), delete)
    }
}
