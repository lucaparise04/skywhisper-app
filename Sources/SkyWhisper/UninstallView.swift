import SwiftUI
import AppKit
import SkyWhisperCore
import SkyWhisperInstall

/// Une el desinstalador con la app: de dónde salen las rutas y qué pasa al terminar. Todo lo que hace daño pasa por `Uninstaller`.
enum UninstallRuntime {
    /// La casa de prueba y la «Papelera» de la casa (solo en la variante de pruebas; la final no lee ninguna variable).
    static func environment(paths: AppPaths) -> UninstallEnvironment {
        var env = UninstallEnvironment(home: URL(fileURLWithPath: NSHomeDirectory()), dataRoot: paths.root,
                                       bundleID: Bundle.main.bundleIdentifier ?? "com.scalasai.skywhisper", appBundle: Bundle.main.bundleURL)
        #if SW_E2E
        // Una copia de desarrollo o de pruebas NUNCA desinstala nada si no se declara una casa de prueba (se niega).
        env.requireHouse = true
        let vars = ProcessInfo.processInfo.environment
        if let h = vars["SW_CASA_PRUEBA"], !h.isEmpty {
            let house = URL(fileURLWithPath: h)
            env.house = house; env.trashDirectory = house.appendingPathComponent(".Trash", isDirectory: true)
            env.appBundle = vars["SW_APP_A_PAPELERA"].map { URL(fileURLWithPath: $0) }
        } else { env.appBundle = nil }
        #endif
        return env
    }

    static func permissionMode(_ wanted: Bool) -> PermissionReset {
        #if SW_E2E
        return wanted ? .simulate : .skip       // en pruebas nunca se ejecuta tccutil: solo se escribe el comando exacto
        #else
        return wanted ? .run : .skip
        #endif
    }

    static func makeModel(app: AppModel) -> UninstallModel {
        let paths = app.paths
        #if SW_E2E
        let login: LoginItemService? = nil          // las copias de desarrollo y de pruebas nunca tocan el arranque al encender (SMAppService) de nadie
        #else
        let login: LoginItemService? = app.loginItem
        #endif
        let m = UninstallModel(makeUninstaller: { Uninstaller(env: environment(paths: paths), loginItem: login) },
                               permissionMode: permissionMode, work: DispatchQueue.global(qos: .userInitiated))
        m.onFinished = { DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { exit(0) } }    // sin `applicationWillTerminate`: no vuelve a escribir en lo que se quitó
        return m
    }

    static func makeModelsRow(app: AppModel, install: InstallRuntime?) -> ModelsRowModel {
        let paths = app.paths
        return ModelsRowModel(modelsRoot: paths.models, probe: { install?.probe.map { (voice: $0.voiceReady, cleanup: $0.cleanupReady) } }, work: DispatchQueue.global(qos: .utility))
    }
}

/// La fila «Modelos» y la fila «Desinstalar SkyWhisper…» de Ajustes (H4).
struct UninstallBox: View {
    let app: AppModel
    @StateObject private var models: ModelsRowModel
    @StateObject private var uninstall: UninstallModel
    @State private var showing = false
    @Environment(\.colorScheme) private var scheme

    init(app: AppModel) {
        self.app = app
        let install = (NSApp.delegate as? AppDelegate)?.install
        _models = StateObject(wrappedValue: UninstallRuntime.makeModelsRow(app: app, install: install))
        _uninstall = StateObject(wrappedValue: UninstallRuntime.makeModel(app: app))
    }

    var body: some View {
        VStack(spacing: 0) {
            FormRow(title: ModelsRowModel.title, subtitle: ModelsRowModel.subtitle) {
                Text(models.summary).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(scheme == .dark)).multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 230, alignment: .trailing)
            }
            BoxDivider()
            FormRow(title: L("uninstall.row.title"), subtitle: L("uninstall.row.subtitle")) {
                Button { uninstall.begin(); showing = true } label: { Text(L("uninstall.button")).lineLimit(1).fixedSize() }
                    .buttonStyle(SkyActionButtonStyle())
            }
        }
        .skyBox()
        .onAppear { models.refresh() }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in models.refresh() }
        .sheet(isPresented: $showing, onDismiss: { uninstall.cancel() }) { UninstallSheet(model: uninstall, close: { showing = false }) }
    }
}

/// El diálogo: lo que se quita con su tamaño, la casilla de conservar los dictados y los dos botones.
struct UninstallSheet: View {
    @ObservedObject var model: UninstallModel
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 14) {
            Text(L("uninstall.dialog.title")).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.label(dark))
            switch model.phase {
            case .idle, .reviewing: reviewing(dark: dark)
            case .working: Text(L("uninstall.working")).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark))
            case .finished(let modelsOnly, let trashFailed, let failed): finished(modelsOnly, trashFailed, failed, dark: dark)
            case .refused: Text(L("uninstall.refused")).font(.system(size: 13)).foregroundStyle(Theme.errorText(dark))
                Button(L("uninstall.close")) { close() }.buttonStyle(SkyActionButtonStyle())
            }
        }
        .padding(22).frame(width: 580)
    }

    @ViewBuilder private func reviewing(dark: Bool) -> some View {
        Text(L("uninstall.dialog.intro")).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark))
        VStack(spacing: 0) {
            ForEach(Array((model.plan?.items.filter(\.present) ?? []).enumerated()), id: \.offset) { i, item in
                if i > 0 { BoxDivider() }
                HStack {
                    Text(UninstallFormat.title(item.kind)).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                    Spacer(minLength: 10)
                    Text(item.kind == .loginItem ? L("uninstall.item.loginItem.size") : UninstallFormat.size(item.bytes))
                        .font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.labelSecondary(dark))
                }
                .padding(EdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14))
            }
        }
        .skyBox()
        Toggle(isOn: $model.keepDictations) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("uninstall.keep.title")).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                Text(L("uninstall.keep.help", UninstallFormat.size(model.plan?.keptBytes ?? 0))).font(.system(size: 12))
                    .foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
            }
        }
        Text(L("uninstall.permissions.note")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
        Toggle(L("uninstall.permissions.reset"), isOn: $model.resetPermissions).font(.system(size: 12))
        HStack(spacing: 10) {
            Button { model.cancel(); close() } label: { Text(L("common.cancel")).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle())
            Spacer()
            Button { model.removeModelsOnly() } label: { Text(L("uninstall.action.models")).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle())
            Button { model.removeEverything() } label: { Text(L("uninstall.action.all")).lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle(kind: .primary))
        }
    }

    @ViewBuilder private func finished(_ modelsOnly: Bool, _ trashFailed: Bool, _ failed: Int, dark: Bool) -> some View {
        Text(modelsOnly ? L("uninstall.done.models") : L("uninstall.done.all")).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).fixedSize(horizontal: false, vertical: true)
        if trashFailed { Text(L("uninstall.done.trashFailed")).font(.system(size: 12)).foregroundStyle(Theme.warning(dark)) }
        if failed > 0 { Text(L("uninstall.done.failed", failed)).font(.system(size: 12)).foregroundStyle(Theme.warning(dark)) }
    }
}
