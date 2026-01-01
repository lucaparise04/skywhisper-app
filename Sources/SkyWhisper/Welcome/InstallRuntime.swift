import AppKit
import SkyWhisperCore
import SkyWhisperInstall

/// Une la instalación (manifiesto, descarga, estado, bienvenida) con la app. Todo lo de la Fase 2 que `AppDelegate` necesita cuelga de aquí,
/// para que el delegado solo añada unas líneas. Sin manifiesto (una copia de desarrollo suelta) no hace nada y la app abre como siempre.
final class InstallRuntime {
    let paths: AppPaths
    let isDev: Bool
    let manifest: ModelManifest?
    let probe: InstallProbe?
    private(set) var coordinator: InstallCoordinator?
    private(set) var welcomeModel: WelcomeModel?
    private var welcome: WelcomeWindowController?
    private var env: WelcomeEnvironment?
    private let log: Log
    /// Lo que pasó con los datos al abrir (una versión nueva encima de la vieja migra con copia previa; una más nueva que la app no se toca).
    let dataMigration: DataMigration.Outcome
    /// Se llama cuando se crea el coordinador (para que la app enganche sus avisos).
    var onCoordinator: ((InstallCoordinator) -> Void)?

    init(paths: AppPaths, isDev: Bool, log: Log) {
        self.paths = paths; self.isDev = isDev; self.log = log
        dataMigration = DataMigration.run(root: paths.root)
        log.info("data_migration", ["outcome": .code(String("\(dataMigration)".prefix(60)))])
        manifest = Self.loadManifest()
        probe = manifest.map { InstallProbe(manifest: $0, modelsRoot: paths.models) }
    }

    /// `Resources/Models.json` del paquete; en una copia de desarrollo, el de `assets/modelos/` de la carpeta de trabajo.
    static func loadManifest() -> ModelManifest? {
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Models.json")) }
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("assets/modelos/Models.json"))
        for u in candidates where FileManager.default.fileExists(atPath: u.path) { if let m = try? ModelManifest.load(url: u) { return m } }
        return nil
    }

    var stateURL: URL { paths.root.appendingPathComponent("install.json") }
    var saved: InstallState? { InstallStateStore.load(url: stateURL) }

    /// Con manifiesto, por el tamaño de los archivos; sin él, la carpeta del modelo (lo de siempre).
    var voiceReady: Bool { probe?.voiceReady ?? FileManager.default.fileExists(atPath: paths.whisperModel.path) }
    var cleanupReady: Bool { probe?.cleanupReady ?? FileManager.default.fileExists(atPath: paths.cleanModel.path) }

    /// ¿se abre la bienvenida al arrancar? Función pura sobre el disco: no escribe nada (la app de siempre abre igual que hoy).
    var needsWelcome: Bool { manifest != nil && WelcomeDecision.shouldShow(voiceReady: voiceReady, saved: saved) }

    func source() -> ModelSource {
        #if SW_E2E
        // Solo la variante de pruebas puede apuntar a un espejo local (`scripts/instalable/espejo.py`); la final no lleva esta línea.
        if let s = ProcessInfo.processInfo.environment["SW_ESPEJO"], let u = URL(string: s), u.host == "127.0.0.1" { return ModelSource(base: u) }
        #endif
        return .huggingFace
    }

    /// Crea (una vez) el coordinador de descargas. `nil` si no hay manifiesto.
    @discardableResult
    func ensureCoordinator() -> InstallCoordinator? {
        if let coordinator { return coordinator }
        guard let manifest else { return nil }
        let dl = ModelDownloader(manifest: manifest, source: source(), modelsRoot: paths.models)
        let c = InstallCoordinator(downloader: dl, stateURL: stateURL, tier: MemoryTier.current)
        coordinator = c
        onCoordinator?(c)
        return c
    }

    // MARK: la ventana

    /// Abre la bienvenida (en el paso guardado, o en el primero si se pide «Primeros pasos…»).
    @MainActor
    func showWelcome(settings: SettingsController, loginItem: LoginItemService, restart: Bool = false) {
        guard let c = ensureCoordinator() else { return }
        if welcome == nil {
            let start = restart ? 1 : WelcomeDecision.resumeStep(saved: saved, voiceReady: voiceReady)
            let model = WelcomeModel(coordinator: c, permissions: AppPermissionProvider(),
                                     snapshot: { [paths] in SystemSnapshot.current(modelsRoot: paths.models) }, resumeAt: start)
            let access = SettingsAccess(controller: settings)
            let e = WelcomeEnvironment(hotkey: HotkeyPickerModel(settings: access), launchAtLogin: LaunchAtLoginModel(service: loginItem))
            welcomeModel = model; env = e
            welcome = WelcomeWindowController(model: model, env: e)
        } else if restart { welcomeModel?.go(to: 1) }
        welcome?.show()
    }

    @MainActor var environment: WelcomeEnvironment? { env }
    @MainActor var welcomeVisible: Bool { welcome?.isVisible ?? false }

    /// «Descargar» sin clic: lo usa el canal de pruebas (la prueba de punta a punta no puede pulsar nada).
    @MainActor
    func startDownloadFromControl(withCleanup: Bool, settings: SettingsController, loginItem: LoginItemService) {
        showWelcomeModelOnly(settings: settings, loginItem: loginItem)
        welcomeModel?.wantsLocalCleanup = withCleanup
        welcomeModel?.startDownload()
    }

    /// El modelo de la bienvenida sin enseñar la ventana (las pruebas no abren ventanas).
    @MainActor
    private func showWelcomeModelOnly(settings: SettingsController, loginItem: LoginItemService) {
        guard welcomeModel == nil, let c = ensureCoordinator() else { return }
        let model = WelcomeModel(coordinator: c, permissions: AppPermissionProvider(),
                                 snapshot: { [paths] in SystemSnapshot.current(modelsRoot: paths.models) }, resumeAt: 1)
        let e = WelcomeEnvironment(hotkey: HotkeyPickerModel(settings: SettingsAccess(controller: settings)), launchAtLogin: LaunchAtLoginModel(service: loginItem))
        welcomeModel = model; env = e
        welcome = WelcomeWindowController(model: model, env: e)
    }
}
