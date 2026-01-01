import SwiftUI
import SkyWhisperCore
import SkyWhisperInstall

/// La caja «Datos de WhisperMax» de Ajustes: solo existe si la carpeta de WhisperMax está en esta Mac.
struct ImportBox: View {
    @StateObject private var model: ImportModel

    init(app: AppModel) { _model = StateObject(wrappedValue: ImportRuntime.makeModel(app: app)) }
    /// Para las capturas sin pantalla: un modelo ya armado.
    init(model: ImportModel) { _model = StateObject(wrappedValue: model) }

    var body: some View {
        Group {
            if model.isAvailable {
                VStack(spacing: 0) {
                    FormRow(title: L("import.row.title"), subtitle: L("import.row.subtitle")) {
                        if model.phase == .idle {
                            Button { model.begin() } label: { Text(L("import.button")).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle())
                        }
                    }
                    if model.phase != .idle {
                        BoxDivider()
                        ImportWhisperMaxView(model: model).padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
                    }
                }
                .skyBox()
            }
        }
        .onAppear { model.refreshAvailability() }
    }
}
