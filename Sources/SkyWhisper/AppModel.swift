import AppKit
import SwiftUI
import SkyWhisperCore
import SkyWhisperPlatform

/// Lo que comparten la ventana, el menú del rayo y los apartados: historial, ajustes vivos, estado del dictado y las dos acciones
/// que repiten todos (copiar y volver a pegar). Vive en el hilo principal; los datos de fondo llegan por `AppDelegate`.
final class AppModel: ObservableObject {
    enum RepasteResult: Equatable { case pasted(app: String), copiedOnly, failed }

    let paths: AppPaths
    let history: HistoryStore?
    /// Único escritor de `settings.json`. Los apartados cambian ajustes **solo** por aquí (`settings.update { … }`).
    let settings: SettingsController
    /// La Biblioteca (vive aquí para que la búsqueda y la fila elegida sobrevivan al cambiar de apartado).
    let library: LibraryModel

    @Published var selection: AppSection = .home
    @Published var state: DictationState = .idle
    @Published var permissions: [PermissionKind: PermissionStatus] = Permissions.snapshot()
    @Published var tapRunning = false
    @Published var engineReady = false
    /// El estado único del motor (I1): el menú, Inicio, la barra lateral y la píldora cuentan lo mismo. `engineReady` sigue ahí para quien
    /// solo necesita el sí o el no.
    @Published var engineStatus: EngineStatus = .preparing { didSet { engineReady = engineStatus.isReady } }
    /// La parte que lee Esc no existe (falta Accesibilidad): Esc no cancela el dictado y el menú lo dice.
    @Published var escUnavailable = false
    /// La limpieza con el modelo no llega a tiempo y se dejó de esperarla (se dice en Estilo).
    @Published var cleanupSlow = false
    /// Dictados que se están reintentando ahora mismo (para que la Biblioteca enseñe «Transcribiendo…»).
    @Published private(set) var retrying: Set<String> = []
    /// Resumen del último dictado de esta sesión (sin texto).
    @Published var last: LastDictation?
    /// La fila más nueva de la Biblioteca (sin filas `bench`); `nil` si no hay ninguna.
    @Published private(set) var latest: RecordingRow?
    /// Sube cada vez que el historial cambia (un dictado nuevo): las vistas que lo muestran se refrescan.
    @Published private(set) var historyRevision = 0
    /// Avisos de datos para el usuario (algo no se pudo guardar, se recuperó o espera): los enseña la ventana. Los publican el historial y los ajustes.
    let noticeCenter: NoticeCenter
    @Published private(set) var notices: [DataNotice] = []
    /// Los ajustes vivos, publicados en el hilo principal tras cada cambio.
    @Published private(set) var current: SkyWhisperCore.Settings
    /// Dónde habría pegado el usuario: la app que estaba delante antes de activar SkyWhisper.
    @Published private(set) var previousAppName: String?
    /// Cuenta de tokens del motor (para el cupo del Diccionario); `nil` mientras el motor no está listo.
    var countTokens: ((String) throws -> Int)?
    /// Pega un texto en la app que tenga el foco (`Paster`); lo pone `AppDelegate`.
    var pasteIntoFrontApp: ((String) -> PasteOutcome)?
    /// Avance de la descarga de la limpieza (0…1) mientras baja; `nil` si no hay descarga. Lo pone `AppDelegate`.
    @Published var cleanupDownload: Double?
    /// «Primeros pasos…» del menú: reabre la bienvenida; lo pone `AppDelegate`.
    var openWelcome: (() -> Void)?
    /// Abre la ventana principal (en un apartado, si se indica); lo pone `AppDelegate`.
    var openWindow: ((AppSection?) -> Void)?
    /// Vuelve a transcribir el audio guardado de una fila (`DictationController.retryTranscription`); lo pone `AppDelegate`.
    var retryTranscription: ((String, @escaping @Sendable (RetryOutcome) -> Void) -> Void)?

    /// Arranque al encender (4.8): el real en la app; las capturas ponen uno inerte.
    var loginItem: LoginItemService = SystemLoginItem()
    /// Borrado del audio viejo (4.6); `nil` sin historial.
    let retention: AudioRetentionService?
    /// Mientras Ajustes escucha una tecla nueva, la de siempre no empieza un dictado; lo pone `AppDelegate`.
    var suspendHotkey: ((Bool) -> Void)?
    /// F3a · 5.4: mientras Ajustes escucha una combinación nueva, la de «Pegar el último» no debe saltar.
    var suspendPasteLast: ((Bool) -> Void)?

    private var previousApp: NSRunningApplication?
    /// Decide qué app cuenta como «donde estabas»: las que SkyWhisper abre él mismo (Finder, Ajustes del Sistema) no.
    private var frontTracker = FrontAppTracker()
    private var subscription: SettingsController.Subscription?
    private var noticeSubscription: NoticeCenter.Subscription?
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "skywhisper.appmodel", qos: .userInitiated)

    /// Aprender de las correcciones: lo usa el botón «Corregir» de la Biblioteca. `nil` en las capturas sin motor de palabras.
    let learning: LearningService?
    /// La fila que se abrió para corregir («Corregir el último dictado…»): la Biblioteca la abre ya en edición y lo borra.
    @Published var editRequestId: String?

    init(paths: AppPaths, history: HistoryStore?, settings: SettingsController, learning: LearningService? = nil,
         notices: NoticeCenter = NoticeCenter()) {
        self.paths = paths; self.history = history; self.settings = settings; self.current = settings.settings; self.learning = learning
        self.noticeCenter = notices; self.notices = notices.items
        self.library = LibraryModel(history: history)
        self.retention = history.map { AudioRetentionService(paths: paths, history: $0) }
        subscription = settings.subscribe { [weak self] s in DispatchQueue.main.async { self?.current = s } }
        noticeSubscription = notices.observe { [weak self] list in DispatchQueue.main.async { self?.notices = list } }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let front = FrontAppTracker.App(pid: a.processIdentifier, name: a.localizedName)
            if self.frontTracker.activated(front, ownPid: ProcessInfo.processInfo.processIdentifier, now: Date()) {
                self.previousApp = a; self.previousAppName = a.localizedName
            }
        }
        reloadLatest()
    }

    deinit { if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) } }

    // MARK: estado

    var hotkeyName: String { current.hotkey.displayName }
    var missingPermissions: [PermissionKind] { PermissionKind.allCases.filter { permissions[$0] != .granted } }
    var hasMissingPermission: Bool { !missingPermissions.isEmpty || !tapRunning }
    /// Algo que el usuario debe mirar (un permiso o el motor): el pie de la barra lateral se pone en aviso.
    var needsAttention: Bool { hasMissingPermission || engineStatus.isProblem }

    /// ¿Está instalado el modelo de limpieza? Sin él no se limpia, diga lo que diga el ajuste.
    var cleanerInstalled: Bool { cleanerReady?() ?? FileManager.default.fileExists(atPath: paths.cleanModel.path) }
    /// «la limpieza está lista de verdad» (descargada y cargada); lo pone `AppDelegate`. Sin él, la carpeta del modelo decide, como siempre.
    var cleanerReady: (() -> Bool)?
    /// Avisa a las vistas de que la limpieza acaba de quedar disponible.
    func cleanerAvailabilityChanged() { objectWillChange.send() }

    /// SkyWhisper va a abrir otra app (un panel de Ajustes del Sistema, el Finder): esa app no es «donde estabas». Llamar justo antes de abrirla.
    func willOpenOtherApp() { frontTracker.willOpenOtherApp(now: Date()) }

    /// Línea de estado del menú del rayo. `permissionMissing`: lo que dice la lista de permisos del propio menú (la misma que pinta las entradas
    /// «Falta el permiso de…»), para que la línea de arriba y las de abajo nunca se contradigan.
    func menuStateText(permissionMissing: Bool) -> String {
        switch state {
        case .idle, .pasted, .noSpeech, .clipboardChanged:
            return StatusMenuSpec.idleStateText(engine: engineStatus, hotkeyName: hotkeyName, missingPermission: permissionMissing)
        case .listening(let free): return free ? L("app.state.listeningFree") : L("app.state.listening")
        case .processing: return L("app.state.processing")
        case .secureInput: return L("app.state.secureInput")
        case .error(let m): return L("common.error", m)
        }
    }

    /// Línea de estado del pie de la barra lateral: «Listo: ⌘ derecho» · «Preparando…» · «Falta un permiso».
    var sidebarStateText: String {
        if hasMissingPermission { return L("app.sidebar.missingPermission") }
        if !notices.isEmpty { return L("app.sidebar.notice") }
        return engineStatus.isReady ? L("app.sidebar.ready", hotkeyName) : engineStatus.short
    }

    func dismissNotice(_ key: String) { noticeCenter.dismiss(key: key) }

    func refreshPermissions() { permissions = Permissions.snapshot() }

    // MARK: historial

    func reloadLatest() {
        guard let history else { return }
        queue.async { [weak self] in
            let row = (try? history.page(limit: 1, filter: .library))?.rows.first
            DispatchQueue.main.async { self?.latest = row; self?.historyRevision += 1 }
        }
    }

    /// Los últimos `n` dictados de la Biblioteca (sin `bench`), más nuevos primero. Síncrono: son filas del índice por fecha.
    func recent(_ n: Int) -> [RecordingRow] {
        (try? history?.page(limit: n, filter: .library))?.rows ?? []
    }

    func row(id: String) -> RecordingRow? { try? history?.fetch(id: id) }

    /// «Reintentar» de la Biblioteca: transcribe el audio guardado, deja el texto en la fila y en el portapapeles, y NO lo pega
    /// (el usuario puede estar ya en otra app). `completion` llega en el hilo principal.
    func retry(id: String, completion: @escaping (RetryOutcome) -> Void) {
        guard let run = retryTranscription, !retrying.contains(id) else { return }
        retrying.insert(id)
        run(id) { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.retrying.remove(id)
                if case .done(let text) = outcome { self.copy(text) }
                self.reloadLatest()                 // sube `historyRevision`: la Biblioteca (si está a la vista) se recarga sola
                completion(outcome)
            }
        }
    }

    // MARK: acciones compartidas

    /// El texto final de una fila: lo que el usuario corrigió, si lo hay; si no, lo limpiado; si no, lo transcrito.
    static func finalText(_ r: RecordingRow) -> String { r.finalText }

    func copy(_ text: String) {
        let b = NSPasteboard.general
        b.clearContents(); b.setString(text, forType: .string)
    }

    /// «Volver a pegar»: activa la app donde estabas y pega ahí. Si no se sabe cuál era, solo copia (y la vista lo dice).
    func repaste(_ text: String, completion: @escaping (RepasteResult) -> Void) {
        guard let app = previousApp, !app.isTerminated, let paste = pasteIntoFrontApp else {
            copy(text); completion(.copiedOnly); return
        }
        let name = app.localizedName ?? L("app.otherApp")
        app.activate()
        queue.asyncAfter(deadline: .now() + 0.35) {
            let out = paste(text)
            DispatchQueue.main.async { completion(out == .pasted || out == .clipboardChanged ? .pasted(app: name) : .failed) }
        }
    }

    /// «Pegar el último dictado» del menú: el menú ya se cerró y la app de delante no cambió; pega ahí.
    func pasteIntoFront(_ text: String) {
        guard let paste = pasteIntoFrontApp else { copy(text); return }
        // Si SkyWhisper es la app de delante (ventana abierta), «delante» no es donde el usuario quiere pegar: va a la que tenía antes.
        if NSApp.isActive, previousApp != nil { repaste(text) { _ in }; return }
        queue.asyncAfter(deadline: .now() + 0.25) { _ = paste(text) }
    }

    /// «Corregir el último dictado…» y el botón «Corregir»: abre la Biblioteca en esa fila, lista para editar el texto.
    func correct(rowId: String) { editRequestId = rowId; openInLibrary(id: rowId) }

    /// Guarda la corrección que el usuario hizo a mano en la Biblioteca (el texto transcrito no se pierde) y aprende de ella.
    /// Devuelve lo aprendido (puede ser nada). Un texto vacío no se guarda: borrar todo no es corregir.
    @discardableResult
    func saveCorrection(row: RecordingRow, text: String) -> [LearnedEntry] {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = AppModel.finalText(row)
        guard let history, !new.isEmpty, new != before else { return [] }
        do { try history.saveEdit(id: row.id, text: new) }
        catch { return [] }
        reloadLatest()
        return learning?.learn(pasted: before, corrected: new) ?? []
    }

    /// Vuelve al texto que se pegó (quita la corrección guardada).
    func revertCorrection(row: RecordingRow) {
        try? history?.saveEdit(id: row.id, text: nil); reloadLatest()
    }

    func show(_ section: AppSection) { selection = section; openWindow?(section) }

    /// Abre la Biblioteca con esa fila elegida («Ver en la Biblioteca» de Inicio).
    var revealRequest: String?
    func openInLibrary(id: String) { revealRequest = id; show(.library) }
}
