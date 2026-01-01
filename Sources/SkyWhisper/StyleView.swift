import SwiftUI
import SkyWhisperCore

/// Estilo: limpieza sí o no, instrucción de limpieza editable (de fábrica, la de la app anterior o propia), «Mis idiomas», estilos por app y nombres.
struct StyleView: View {
    @ObservedObject var app: AppModel
    @StateObject private var model: StyleModel
    @Environment(\.colorScheme) private var scheme
    @FocusState private var editorFocused: Bool

    init(app: AppModel) {
        self.app = app
        _model = StateObject(wrappedValue: StyleModel(settings: SettingsAccess(controller: app.settings),
                                                      importedPrompt: { [weak app] in app?.settings.settings.importedCleanupPrompt },
                                                      cleanerAvailable: { [weak app] in app?.cleanerInstalled ?? true }))
    }

    /// Para las capturas sin pantalla: un modelo ya armado.
    init(app: AppModel, model: StyleModel) { self.app = app; _model = StateObject(wrappedValue: model) }

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            SectionHeader(L("section.style"), subtitle: L("style.subtitle"))
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Metrics.boxGap) {
                    cleanupBox(dark: dark)
                    if app.cleanupSlow { slowCleanupNote(dark: dark) }
                    Text(L("style.instruction.heading")).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.label(dark))
                        .padding(.leading, 16).padding(.top, 4).accessibilityAddTraits(.isHeader)
                    // La de fábrica se queda en español a propósito: es lo que recibe el modelo. Se dice aquí, en el idioma de la interfaz.
                    Text(L("style.instruction.sent")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                        .padding(.leading, 16).padding(.top, -6).fixedSize(horizontal: false, vertical: true)
                    editorBox(dark: dark)
                    languageBox
                    CategoryStylesBox(model: CategoryStyleModel(settings: SettingsAccess(controller: app.settings)))
                    writingBox
                    if model.saveFailed {
                        Text(L("common.saveFailedChange")).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)).padding(.leading, 16)
                    }
                }
                .padding(.leading, Theme.Metrics.contentLeading).padding(.trailing, 22).padding(.bottom, 28)
            }
        }
        .overlay(alignment: .bottom) {
            if let m = model.undoMessage { UndoStrip(message: m) { model.undoReplace() }.padding(.bottom, 22).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.easeOut(duration: 0.2), value: model.undoMessage)
        .onReceive(app.$current) { _ in model.reload() }
        .onDisappear { model.flush() }
    }

    // MARK: limpieza y ejemplo

    private func cleanupBox(dark: Bool) -> some View {
        VStack(spacing: 0) {
            // Sin el modelo de limpieza instalado el interruptor sale apagado y desactivado, con el motivo: antes decía «Limpiar» y no limpiaba.
            FormRow(title: L("style.cleanup.title"),
                    subtitle: model.cleanerInstalled ? L("style.cleanup.subtitle") : L("style.cleanup.missing")) {
                Toggle(L("style.cleanup.title"), isOn: Binding(get: { model.cleanupActive }, set: { model.setCleanupEnabled($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.switchOn(dark)).disabled(!model.cleanerInstalled)
            }
            Rectangle().fill(Theme.line(dark)).frame(height: 1)
            HStack(alignment: .center, spacing: 18) {
                exampleColumn(title: L("style.said")) { Text(saidText(dark: dark)).font(.system(size: 15)).lineSpacing(5) }
                Image(systemName: "arrow.right").font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark)).accessibilityHidden(true)
                exampleColumn(title: L("style.pasted")) {
                    Text(model.examplePasteResult).font(.system(size: 15, weight: model.cleanupActive ? .semibold : .regular)).lineSpacing(5)
                        .foregroundStyle(Theme.label(dark))
                }
            }
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
            .accessibilityElement(children: .combine)
        }
        .skyBox()
    }

    /// La limpieza con el modelo no llega a tiempo y SkyWhisper dejó de esperarla. Se dice aquí, nunca en silencio.
    private func slowCleanupNote(dark: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hourglass").foregroundStyle(Theme.warningIcon(dark))
            Text(L("style.slow"))
                .font(.system(size: 12.5)).foregroundStyle(Theme.warning(dark)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(RoundedRectangle(cornerRadius: 10).fill(Theme.warningFill(dark)))
        .accessibilityElement(children: .combine)
    }

    private func exampleColumn<C: View>(title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(scheme == .dark))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// «Dices»: las muletillas que quita la limpieza, tachadas en `voice`; apagada, todo normal.
    private func saidText(dark: Bool) -> AttributedString {
        var out = AttributedString()
        for seg in StyleModel.exampleSaid {
            var a = AttributedString(seg.text)
            if seg.removed && model.cleanupActive {
                a.foregroundColor = Theme.voice(dark); a.backgroundColor = Theme.voiceFill(dark); a.strikethroughStyle = .single
            } else { a.foregroundColor = Theme.label(dark) }
            out += a
        }
        return out
    }

    // MARK: instrucción

    private func editorBox(dark: Bool) -> some View {
        VStack(spacing: 0) {
            TextEditor(text: Binding(get: { model.draft }, set: { model.edit($0) }))
                .font(.system(size: 13)).lineSpacing(3).scrollContentBackground(.hidden).focused($editorFocused)
                .foregroundStyle(model.editorEnabled ? Theme.label(dark) : Theme.labelSecondary(dark))
                .disabled(!model.editorEnabled)
                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 12).frame(height: 175)
                .accessibilityLabel(L("style.instruction.heading"))
            Rectangle().fill(Theme.line(dark)).frame(height: 1)
            // Si en una línea no caben el estado y los dos botones (en italiano o en inglés con la ventana al mínimo), el estado pasa arriba y los botones debajo: nada se corta.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { statusLine; Spacer(minLength: 8); instructionButtons }
                VStack(alignment: .leading, spacing: 8) { statusLine; HStack(spacing: 10) { Spacer(minLength: 0); instructionButtons } }
            }
            .padding(.horizontal, 16).padding(.vertical, 9)
        }
        .skyBox()
        .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius + 2).strokeBorder(editorFocused ? Theme.focusRing(dark) : .clear, lineWidth: 3).padding(-1))
    }

    private var statusLine: some View {
        Text(model.statusText).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(scheme == .dark)).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var instructionButtons: some View {
        if model.importedAvailable {
            Button(L("style.useImported")) { model.useImported() }.buttonStyle(SkyActionButtonStyle()).disabled(!model.canUseImported).fixedSize()
        }
        Button { model.resetToFactory() } label: { Label(L("style.resetFactory"), systemImage: "arrow.counterclockwise") }
            .buttonStyle(SkyActionButtonStyle()).disabled(!model.canResetToFactory).fixedSize()
    }

    // MARK: nombres y rectificaciones

    private var writingBox: some View {
        VStack(spacing: 0) {
            FormRow(title: L("style.names.title"), subtitle: L("style.names.subtitle")) {
                Toggle(L("style.names.title"), isOn: Binding(get: { model.fixNames }, set: { model.setFixNames($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.switchOn(scheme == .dark))
            }
            Rectangle().fill(Theme.line(scheme == .dark)).frame(height: 1)
            FormRow(title: L("style.keepLast.title"), subtitle: L("style.keepLast.subtitle")) {
                Toggle(L("style.keepLast.title"), isOn: Binding(get: { model.keepLast }, set: { model.setKeepLast($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.switchOn(scheme == .dark))
            }
        }
        .skyBox()
    }

    // MARK: idioma

    private var languageBox: some View { MyLanguagesBox(model: model) }
}
