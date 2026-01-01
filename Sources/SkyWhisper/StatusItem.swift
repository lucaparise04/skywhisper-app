import AppKit
import SkyWhisperCore
import SkyWhisperInstall
import SkyWhisperPlatform

/// Icono y menú de la barra: estado, permisos que faltan (con su enlace), «Abrir carpeta de datos» y «Salir».
/// El icono es el rayo de Scalas como plantilla monocroma, en tres estados: reposo, grabando (mini píldora con barras) y procesando
/// (un tramo recorre el contorno). Origen: `glyph()` de `design/d0-direcciones/direcciones.html`.
final class StatusController: NSObject, NSMenuDelegate {
    /// Solo la app del usuario (ruta fija) crea icono en la barra; una instancia de prueba (`InstanceKind.isTest`) NO: el usuario llegó a ver dos (15-dic 20:52).
    private let item: NSStatusItem?
    var hasIcon: Bool { item != nil }
    /// Ancho fijo del hueco en la barra: solo el rayo, sin texto, ≤ 24 pt en los tres estados (la barra del usuario va llena y macOS esconde
    /// los huecos anchos; medido el 15-dic: un hueco de 118 pt desaparecía). El icono se centra dentro.
    static let barLength: CGFloat = 24
    private let app: AppModel
    private var paths: AppPaths { app.paths }
    private let microphoneRequired: Bool
    private(set) var tapRunning = false
    private enum Visual { case idle, recording, processing, error, inserted }
    private var visual = Visual.idle
    private var spinner: Timer?
    /// F3b (6.5): el error y «último dictado insertado» duran un minuto en el icono; pasado ese tiempo vuelve a «listo» (no afirma nada viejo).
    private var staleTimer: Timer?
    static let resultIconSeconds: TimeInterval = 60

    init(app: AppModel, microphoneRequired: Bool, showIcon: Bool = true) {
        self.app = app; self.microphoneRequired = microphoneRequired
        item = showIcon ? NSStatusBar.system.statusItem(withLength: StatusController.barLength) : nil
        super.init()
        item?.menu = NSMenu(); item?.menu?.delegate = self
        item?.button?.imagePosition = .imageOnly; item?.button?.title = ""
        render()
    }

    var buttonFrame: NSRect? { item?.button?.window?.frame }
    var itemLength: CGFloat { item?.length ?? 0 }

    func setTapRunning(_ r: Bool) { tapRunning = r }
    /// Vuelve a dibujar el icono (cambió un aviso de datos).
    func refreshIcon() { DispatchQueue.main.async { self.render() } }

    func update(_ s: DictationState) {
        switch s {
        case .idle: visual = .idle
        case .listening: visual = .recording
        case .processing: visual = .processing
        case .pasted: visual = .inserted
        case .noSpeech: visual = .idle
        case .secureInput: visual = .idle
        case .clipboardChanged: visual = .inserted
        case .error: visual = .error
        }
        DispatchQueue.main.async { self.armStaleTimer(); self.render() }
    }

    private func armStaleTimer() {
        staleTimer?.invalidate(); staleTimer = nil
        guard visual == .error || visual == .inserted else { return }
        staleTimer = Timer.scheduledTimer(withTimeInterval: Self.resultIconSeconds, repeats: false) { [weak self] _ in
            self?.visual = .idle; self?.render()
        }
    }

    /// Dibuja el icono del estado actual (hilo principal). El tramo de «procesando» se anima con un temporizador solo mientras dura.
    private func render() {
        guard item != nil else { return }
        defer { item?.button?.toolTip = item?.button?.image?.accessibilityDescription }
        let missing = !Permissions.missing(microphoneRequired: microphoneRequired).isEmpty || !app.notices.isEmpty     // un aviso de datos también marca el icono
        spinner?.invalidate(); spinner = nil
        switch visual {
        case .idle: item?.button?.image = BarGlyph.image(.idle, attention: missing)
        case .recording: item?.button?.image = BarGlyph.image(.recording)
        case .error: item?.button?.image = BarGlyph.image(.error)
        case .inserted: item?.button?.image = BarGlyph.image(.inserted)
        case .processing:
            let t0 = Date()
            let draw = { [weak self] in
                let phase = Date().timeIntervalSince(t0) / 1.4
                self?.item?.button?.image = BarGlyph.image(.processing(phase: phase), attention: missing)
            }
            draw()
            spinner = Timer.scheduledTimer(withTimeInterval: 1.0 / 20, repeats: true) { _ in draw() }
        }
    }

    /// Lo que dice el menú ahora mismo (sin AppKit; la prueba compara sus títulos y su orden con la lista acordada).
    func menuSpec() -> StatusMenuSpec {
        let missing = Permissions.missing(microphoneRequired: microphoneRequired).map { (code: $0.rawValue, title: $0.title) }
        let recent = app.recent(StatusMenuSpec.maxRecent).map { StatusMenuSpec.Recent(id: $0.id, text: AppModel.finalText($0)) }
        let tapNotListening = missing.isEmpty && !tapRunning
        return StatusMenuSpec.make(stateText: app.menuStateText(permissionMissing: !missing.isEmpty || tapNotListening), missing: missing, tapNotListening: tapNotListening,
                                   escUnavailable: app.escUnavailable, recent: recent, cleanupEnabled: app.current.cleanupEnabled && app.cleanerInstalled).withInstallEntries().localizingInstallEntries()
    }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }

    /// Rellena `menu` con el menú del rayo de ahora (también lo usa `capturar --menu` para volcar el menú real sin abrirlo).
    func fill(_ menu: NSMenu) {
        menu.removeAllItems(); menu.autoenablesItems = false
        for item in menuSpec().items { menu.addItem(makeItem(item)) }
    }

    private func makeItem(_ it: StatusMenuSpec.Item) -> NSMenuItem {
        if it.isSeparator { return .separator() }
        let mi = NSMenuItem(title: it.title, action: nil, keyEquivalent: it.key)
        mi.isEnabled = it.enabled; mi.state = it.checked ? .on : .off
        if it.action != .none { mi.action = #selector(performItem(_:)); mi.target = self; mi.representedObject = ActionBox(it.action) }
        if !it.children.isEmpty {
            let sub = NSMenu(title: it.title); sub.autoenablesItems = false
            for c in it.children { sub.addItem(makeItem(c)) }
            mi.submenu = sub
        }
        return mi
    }

    private final class ActionBox: NSObject { let action: StatusMenuSpec.Action; init(_ a: StatusMenuSpec.Action) { action = a } }

    @objc private func performItem(_ sender: NSMenuItem) {
        if let box = sender.representedObject as? ActionBox { perform(box.action) }
    }

    /// Cada entrada del menú del rayo; también la llaman las pruebas.
    func perform(_ action: StatusMenuSpec.Action) {
        switch action {
        case .none: break
        case .openApp: app.openWindow?(nil)
        case .copyLast: if let r = app.recent(1).first { app.copy(AppModel.finalText(r)) }
        case .pasteLast: if let r = app.recent(1).first { app.pasteIntoFront(AppModel.finalText(r)) }
        case .correctLast: if let r = app.recent(1).first { app.correct(rowId: r.id) }
        case .copyRecent(let id): if let r = app.row(id: id) { app.copy(AppModel.finalText(r)) }
        case .open(let section): app.show(section)
        case .toggleCleanup: try? app.settings.update { $0.cleanupEnabled.toggle() }
        case .openDataFolder: app.willOpenOtherApp(); NSWorkspace.shared.open(paths.root)
        case .quit: NSApp.terminate(nil)
        case .openWelcome: app.openWelcome?()
        case .checkUpdates: if let u = UpdatesLink.url { NSWorkspace.shared.open(u) }
        case .openPermissionPanel(let raw): if let k = PermissionKind(rawValue: raw) { app.willOpenOtherApp(); Permissions.openPanel(k) }
        }
    }
}
