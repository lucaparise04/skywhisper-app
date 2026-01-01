import SwiftUI
import Combine
import SkyWhisperCore
import SkyWhisperInstall

/// Las fases de «Traer mis datos de WhisperMax» (mirar, vista previa, traer, hecho, rechazado). La usan la bienvenida y la caja de Ajustes:
/// el modelo y los textos son los mismos; solo cambia dónde se pone el título.
struct ImportWhisperMaxView: View {
    @ObservedObject var model: ImportModel
    /// En Ajustes el título va en la fila de arriba; en la bienvenida, el de cada fase va dentro (con la letra de marca).
    var showsHeading = false
    @Environment(\.colorScheme) private var scheme
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            if showsHeading, let title = heading { Text(title).font(Theme.brandFont(size: 26)).foregroundStyle(Theme.navy(dark)).padding(.bottom, 4) }
            switch model.phase {
            case .idle: EmptyView()
            case .looking: progress(L("import.looking"), dark: dark)
            case .bringing: progress(L("import.bringing"), dark: dark)
            case .preview(let p): preview(p, dark: dark)
            case .done(let r): done(r, dark: dark)
            case .rejected(let r): rejected(r, dark: dark)
            }
        }
        .onReceive(tick) { _ in model.refreshRunning() }
    }

    private var heading: String? {
        switch model.phase {
        case .idle: return nil
        case .looking, .preview, .bringing: return L("import.preview.title")
        case .done: return L("import.done.title")
        case .rejected: return L("import.rejected.title")
        }
    }

    private func progress(_ text: String, dark: Bool) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: vista previa

    @ViewBuilder private func preview(_ p: ImportPreview, dark: Bool) -> some View {
        ForEach(ImportText.rows(p), id: \.part) { row in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle(isOn: binding(row.part)) { EmptyView() }.labelsHidden().disabled(!row.enabled).accessibilityLabel(ImportText.partTitle(row.part))
                Text(ImportText.partTitle(row.part)).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                Spacer(minLength: 10)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(row.value).font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.labelSecondary(dark)).multilineTextAlignment(.trailing)
                    if let d = row.detail {
                        Text(d).font(.system(size: 12)).foregroundStyle(row.enabled ? Theme.labelSecondary(dark) : Theme.warning(dark)).multilineTextAlignment(.trailing)
                    }
                }
            }
        }
        if let left = ImportText.leftOut(p) { note(left, dark: dark) }
        note(L("import.preview.note"), dark: dark)
        HStack(spacing: 10) {
            Button { model.dismiss() } label: { Text(L("import.action.cancel")).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle())
            Spacer()
            Button { model.bring() } label: { Text(L("import.action.bring")).lineLimit(1).fixedSize() }
                .buttonStyle(SkyActionButtonStyle(kind: .primary)).disabled(!model.hasSelection)
        }
    }

    private func binding(_ part: ImportText.Part) -> Binding<Bool> {
        switch part {
        case .dictionary: return $model.bringDictionary
        case .cleanup: return $model.bringCleanupPrompt
        case .history: return $model.bringHistory
        case .audios: return $model.bringAudios
        }
    }

    // MARK: hecho y rechazado

    @ViewBuilder private func done(_ r: ImportReport, dark: Bool) -> some View {
        ForEach(Array(ImportText.doneLines(r).enumerated()), id: \.offset) { _, line in
            Text(line).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(Array(ImportText.whisperMaxNote(open: model.whisperMaxOpen, sameKey: model.sharesKeyWithWhisperMax).enumerated()), id: \.offset) { _, line in
            note(line, dark: dark)
        }
        // En la bienvenida el pie ya trae «Cerrar»: dos botones seguidos que hacen lo mismo sobran. En Ajustes, «Listo» es el único.
        if !showsHeading { HStack { Spacer(); closeButton(L("import.action.done")) } }
    }

    @ViewBuilder private func rejected(_ r: ImportRejection, dark: Bool) -> some View {
        Text(ImportText.rejectedText(r)).font(.system(size: 13)).foregroundStyle(Theme.errorText(dark)).fixedSize(horizontal: false, vertical: true)
        HStack { Spacer(); closeButton(L("import.action.close")) }
    }

    private func closeButton(_ title: String) -> some View {
        Button { model.dismiss() } label: { Text(title).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle(kind: .primary))
    }

    private func note(_ text: String, dark: Bool) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
    }
}

/// La tarjeta de la bienvenida (último paso): el botón, mientras no se haya pulsado.
struct ImportCard: View {
    @ObservedObject var model: ImportModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        WelcomeCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("import.card.title")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
                Text(L("import.card.body")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                Button { model.begin() } label: { Text(L("import.button")).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle())
            }
        }
    }
}

/// El último paso de la bienvenida con la tarjeta: sin datos de la otra app no cambia nada; con ellos, la tarjeta bajo lo de siempre y,
/// tras pulsar, las fases ocupan el lugar del paso (caben a 640 × 540 sin recortar nada).
struct WelcomeImportSlot<Ready: View>: View {
    @ObservedObject var model: ImportModel
    @ViewBuilder var ready: () -> Ready

    var body: some View {
        if !model.isAvailable { ready() }
        else if model.phase == .idle { VStack(alignment: .leading, spacing: 10) { ready(); ImportCard(model: model) } }
        else { ImportWhisperMaxView(model: model, showsHeading: true) }
    }
}
