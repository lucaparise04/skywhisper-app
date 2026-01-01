import AppKit
import Combine
import AVFoundation
import SkyWhisperCore
import SkyWhisperPlatform
import SkyWhisperInstall

/// La app de barra de menú: une tecla, audio, motor, pegado, píldora y menú.
final class AppDelegate: NSObject, NSApplicationDelegate, DictationObserver {
    let paths: AppPaths
    let isDev: Bool
    let log: Log
    /// Único escritor de `settings.json`; los cambios llegan al dictado, a la tecla y al sesgo por `applySettings` (sin reiniciar).
    let settingsController: SettingsController
    var settings: Settings { settingsController.settings }
    var history: HistoryStore?
    /// Avisos de datos para el usuario: el historial y los ajustes publican aquí lo que no se pudo guardar o se recuperó.
    let notices = NoticeCenter()
    /// Una sola copia de la app por carpeta de datos; se suelta sola al salir o morir el proceso.
    private let instanceGuard: InstanceGuard
    private var noticeSubscription: NoticeCenter.Subscription?
    private var showWindowObserver: NSObjectProtocol?
    let pillModel = PillModel()
    var pill: PillController!
    var status: StatusController!
    var appModel: AppModel!
    var mainWindow: MainWindowController!
    private var modelCleaner: ModelCleaner?
    private(set) var cleanerAvailable = false
    /// Manifiesto, descarga de modelos y bienvenida; relevo del ayudante cuando llega la limpieza.
    var install: InstallRuntime!
    private(set) var handoff: CleanerHandoff?
    private var handoffTimer: Timer?
    private var warmupStarted = false
    private(set) var cleanupPrimed = false
    /// El ayudante lleva su `sandbox-exec` salvo en la prueba de punta a punta dentro del entorno aislado (los sandbox no se anidan): `SW_YA_AISLADO=1`, solo en la variante de pruebas.
    private var engineSandbox: Bool {
        #if SW_E2E
        if ProcessInfo.processInfo.environment["SW_YA_AISLADO"] == "1" { return false }
        #endif
        return true
    }
    private var installBag = Set<AnyCancellable>()
    private var settingsSubscription: SettingsController.Subscription?
    private var lastBiasKey = ""
    private let biasQueue = DispatchQueue(label: "skywhisper.bias", qos: .utility)
    private var tracker = LastDictationTracker()
    private var cleanupInstruction = CleanupInstruction.default
    /// Corrector ortográfico del sistema (castellano, italiano e inglés, sin red): decide qué es una palabra corriente. Se calienta al arrancar.
    private let lexicon = SpellLexicon()
    /// Las palabras corrientes que el usuario dice mucho (de su historial): el corrector de nombres y la segunda escucha no desconfían de ellas.
    private var frequentWords: FrequentWords?
    /// Aprender de las correcciones: decide qué enseña una corrección y lo guarda; el observador mira el campo donde se pegó.
    private var learning: LearningService!
    private var watcher: CorrectionWatcher?
    var client: EngineClient!
    var transcriber: Transcriber!
    var controller: DictationController!
    var driver: HotkeyDriver!
    var tap: HotkeyTap!
    private var tapSupervisor: TapSupervisor!
    private var tapTimer: Timer?
    var paster: Paster!
    var pasteLast: PasteLastBinding!      // F3a · 5.4
    let pasteMode = PasteModeBox()
    var mic: MicAudioSource!
    var gestureScheduler: DispatchGestureScheduler!
    var lastState: DictationState = .idle
    /// Sonidos del dictado (5.6): solo suenan con el interruptor de Ajustes encendido.
    private var sounds: SoundCenter!
    private var retentionTimer: Timer?
    private(set) var engineWarm = false
    #if SW_E2E
    var e2e: E2EState!
    var control: DevControl?
    #endif

    override init() {
        // Solo el paquete con el identificador exacto de la variante instalada usa su carpeta; todo lo demás (dev, sin paquete) usa la de desarrollo.
        isDev = Bundle.main.bundleIdentifier != "com.scalasai.skywhisper"
        if let d = ProcessInfo.processInfo.environment["SW_DATOS"], isDev {
            paths = AppPaths(root: URL(fileURLWithPath: d))
        } else {
            paths = AppPaths.applicationSupport(dev: isDev)
        }
        try? paths.ensureDirectories()
        log = Log(category: .app, directory: paths.logs)
        // Dos copias con los mismos datos = dos taps de teclado (pegado doble) y dos motores: la segunda trae delante a la primera y se cierra.
        // Las copias de prueba (`SW_DATOS` distinto) usan otra carpeta y conviven.
        switch InstanceGuard.acquire(root: paths.root) {
        case .acquired(let g): instanceGuard = g
        case .other(let pid):
            DistributedNotificationCenter.default().postNotificationName(InstanceGuard.showWindowNotification(for: paths.root), object: nil,
                                                                         userInfo: nil, deliverImmediately: true)
            if let pid, let other = NSRunningApplication(processIdentifier: pid) { other.activate(options: [.activateIgnoringOtherApps]) }
            FileHandle.standardError.write(Data("SkyWhisper: ya hay una copia abierta con estos datos; la traigo delante y esta se cierra.\n".utf8))   // i18n:no mensaje a la consola, no sale en pantalla
            exit(0)
        }
        settingsController = SettingsController(url: paths.settings, notices: notices)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.info("launch", ["dev": .code(isDev ? "1" : "0"), "build": .code(BuildStamp.value)])
        // Un historial ilegible se aparta con su fecha, se crea uno nuevo y se dice en la ventana; nunca se borra.
        history = HistoryStore.openOrRepair(url: paths.history, notices: notices).store
        SyntheticInput.markDirectory = isDev ? paths.root : nil
        SyntheticInput.trimMarks()

        pill = PillController(model: pillModel)
        learning = LearningService(settings: settingsController, lexicon: lexicon, log: Log(category: .pipeline, directory: paths.logs))
        learning.onLearned = { [weak self] entries in
            DispatchQueue.main.async { self?.pill.showNotice(words: entries.map(\.word)) }
        }
        appModel = AppModel(paths: paths, history: history, settings: settingsController, learning: learning, notices: notices)
        pill.onMisplaced = { [weak self] dx, dy in self?.log.error("pill_misplaced", ["dx": .int(dx), "dy": .int(dy)]) }
        status = StatusController(app: appModel, microphoneRequired: true,
                                  showIcon: !InstanceKind.isTest(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment))
        mainWindow = MainWindowController(app: appModel)
        install = InstallRuntime(paths: paths, isDev: isDev, log: Log(category: .app, directory: paths.logs))
        appModel.cleanerReady = { [weak self] in self?.cleanerAvailable ?? false }
        appModel.openWelcome = { [weak self] in self?.openWelcome(restart: true) }
        noticeSubscription = notices.observe { [weak self] _ in self?.status?.refreshIcon() }
        if !CommandLine.arguments.contains("--sin-ventana") {
            showWindowObserver = DistributedNotificationCenter.default().addObserver(
                forName: InstanceGuard.showWindowNotification(for: paths.root), object: nil, queue: .main) { [weak self] _ in self?.mainWindow.show() }
        }
        sounds = SoundCenter(player: SoundPlayer(), isEnabled: { [unowned self] in self.settings.sounds.enabled })
        appModel.openWindow = { [weak self] section in self?.mainWindow.show(section) }
        installMainMenu()

        // M-1: la variante final comprueba el sello de su propio paquete antes de lanzar el motor (la de desarrollo y el binario de pruebas, no).
        let seal: BundleSeal? = isDev ? nil : BundleSeal()
        let launch = EngineLaunch.real(python: paths.enginePython, script: engineScript(), whisperModel: paths.whisperModel, logDir: paths.logs,
                                   cleanModel: install.cleanupReady ? paths.cleanModel : nil, sandbox: engineSandbox,
                                   preflight: seal.map { s in { s.allowsLaunch() } })
        client = EngineClient(launch: launch, config: .init(settings: settings.engine), log: Log(category: .asr, directory: paths.logs))
        client.languages = settings.languages          // F2: «Mis idiomas»
        // El estado del motor es uno solo. Se vuelve a leer en el hilo principal (los avisos pueden llegar desordenados).
        client.health.onChange = { [weak self] _ in
            DispatchQueue.main.async { guard let self else { return }; self.appModel.engineStatus = self.client.health.status }
        }
        transcriber = client
        #if SW_E2E
        e2e = E2EState(environment: ProcessInfo.processInfo.environment)
        transcriber = e2e.wrap(client)
        #endif

        let pasteMode = self.pasteMode      // F3b: el pegado mira el modo de la app de delante (`ContextSink` lo apunta antes de pegar)
        paster = Paster(constants: PasteConstants(), postPaste: { SyntheticInput.postPaste(mode: pasteMode.mode) },
                        log: Log(category: .insertion, directory: paths.logs))
        mic = MicAudioSource(log: Log(category: .audio, directory: paths.logs))
        // Si hay micrófono y nadie ha decidido todavía, el aviso del sistema sale UNA vez, con la app en primer plano (lanzada con un clic;
        // desde una sesión ssh el sistema lo deniega solo). Sin micrófono (una Mac mini) no se pide nada.
        // Una instancia de prueba nunca saca el aviso del sistema (quedaría un cuadro de diálogo delante de quien vuelva al Mac).
        if Permissions.status(.microphone) == .notDetermined, AVCaptureDevice.default(for: .audio) != nil,
           !InstanceKind.isTest(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment) {
            NSApp.activate(ignoringOtherApps: true)
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
        DispatchQueue.global(qos: .utility).async { [mic] in try? mic?.prepare() }     // nunca en el hilo principal: puede colgarse
        var cfg = DictationController.Config()
        cfg.requestTimeout = settings.engine.requestTimeoutSec
        cfg.language = settings.language == "auto" ? nil : settings.language
        // Limpieza local con presupuesto (fase 4): solo si el modelo de limpieza está instalado; si no, se pega lo transcrito (`off`).
        cleanerAvailable = install.cleanupReady
        cfg.cleanupEnabled = cleanerAvailable && settings.cleanupEnabled
        cfg.cleanupOnlyIfNeeded = CleanupNeed.canSkip(settings)
        cfg.cleanup = settings.cleanup
        cfg.keepAudio = settings.audioRetention.keepsNewAudio
        cfg.startCueMs = settings.sounds.enabled ? SoundCue.start.durationMs : 0
        cfg.noSave = settings.privateMode; cfg.readContext = settings.readAppContext                  // F3b (5.5)
        cfg.categoryInstructions = StyleInstructions.table(from: settings.categoryPrompts)        // F3b (5.9)
        cfg.categoryEndings = StyleInstructions.endings(from: settings.categoryEndings)
        cfg.replacements = settings.replacements       // diccionario del usuario: sustituciones antes de la limpieza
        DispatchQueue.global(qos: .utility).async { [lexicon] in lexicon.warmUp() }
        cfg.names = NameCorrector.make(settings: settings, lexicon: lexicon)      // nombres bien escritos
        cfg.secondListen = SecondListener.make(settings: settings, lexicon: lexicon)     // la segunda escucha
        cfg.selfCorrect = settings.keepLast                                       // quedarse con lo último al rectificarse
        // Las instancias de prueba (`--sin-ventana` o carpeta de datos propia) escriben `bench`: no se mezclan con los dictados reales.
        if InstanceKind.isTest(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment) { cfg.recordingSource = "bench" }
        var cleanCfg = CleanupConfig()
        cleanCfg.onlyFor = settings.cleanup.onlyFor; cleanCfg.usePrefixCache = settings.cleanup.prefixCache
        cleanCfg.instruction = SettingsApplier.instructionSent(settings); cleanCfg.rectification = SettingsApplier.guardRelaxed(settings)
        cleanupInstruction = cleanCfg.instruction
        // El limpiador existe siempre; `cfg.cleanupEnabled` (cleanerAvailable) decide si se usa. Así la limpieza puede entrar sin reiniciar la app.
        let cleaner: Cleaner? = ModelCleaner(engine: client, config: cleanCfg, log: Log(category: .asr, directory: paths.logs))
        modelCleaner = cleaner as? ModelCleaner
        #if SW_E2E
        e2e.apply(to: &cfg, paster: paster)
        #endif
        var textSink: TextSink = paster
        #if SW_E2E
        textSink = e2e.wrapSink(paster)
        #endif
        let contextSink = ContextSink(inner: textSink, box: pasteMode, frontBundleID: { FrontApp.bundleID },
                                      enabled: { [weak self] in self?.settings.readAppContext ?? true })
        textSink = contextSink
        controller = DictationController(paths: paths, history: history, transcriber: transcriber, sink: textSink,
                                         makeSource: { [unowned self] in try self.makeSource() },
                                         log: Log(category: .pipeline, directory: paths.logs), config: cfg, cleaner: cleaner)
        controller.observer = self
        controller.frontBundleID = { FrontApp.bundleID }       // F3b (5.9): de qué app es cada dictado (solo con «Leer el contexto de la app»)
        // Se dice en Estilo cuando la limpieza dejó de esperarse por lenta.
        controller.cleanupBreaker.onChange = { [weak self] open in DispatchQueue.main.async { self?.appModel.cleanupSlow = open } }
        // B3/I3/I12: «Reintentar» de la Biblioteca, y las filas de los audios que quedaron sin ellas tras una caída.
        appModel.retryTranscription = { [weak self] id, done in self?.controller.retryTranscription(id: id, completion: done) }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self, self.controller.recoverOrphanAudio() > 0 else { return }
            DispatchQueue.main.async { self.appModel.reloadLatest() }
        }
        mic.onFailure = { [weak self] message in self?.dictationNotice(message) }
        DispatchQueue.global(qos: .utility).async { [self] in       // las palabras frecuentes, en cuanto se leen del historial (sin frenar el arranque)
            guard let rows = try? history?.allRaw() else { return }
            let fw = FrequentWords.build(from: rows.filter { $0.source != "bench" }.map(\.rawResult), lexicon: lexicon)
            DispatchQueue.main.async { [self] in frequentWords = fw; applySettings(settings) }
        }
        // Palabras del dictado para «Pegado · N palabras» de la píldora (solo el recuento; el texto no se guarda). Llega antes que `.pasted`.
        let pipelineLog = Log(category: .pipeline, directory: paths.logs)
        controller.onResult = { [weak self] r in
            let n = r.text.split(whereSeparator: { $0.isWhitespace }).count
            if n > 0 { DispatchQueue.main.async { self?.pillModel.words = n; self?.pillModel.wpm = r.wordsPerMinute } }
            // Un dictado que salió bien deja su línea «Dictado pegado» con los tiempos y sin texto: Registros sirve para ver que todo fue bien.
            if r.outcome == .pasted || r.outcome == .clipboardChanged {
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    guard let row = try? self?.history?.fetch(id: r.id) else { return }
                    pipelineLog.info("dictation_done", DictationLog.fields(for: row))
                }
            }
            #if SW_E2E
            self?.e2e.record(r)
            #endif
        }

        // Tras pegar, mira el campo hasta 60 s por si el usuario corrige un nombre. Las instancias de prueba no leen campos de otras apps.
        if !InstanceKind.isTest(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment) {
            let w = CorrectionWatcher(access: GatedFieldAccess(inner: AXFieldAccess(), enabled: { [weak self] in self?.settings.readAppContext ?? false }),
                                      enabled: { [weak self] in (self?.settings.learnFromCorrections ?? false) && !(self?.settings.privateMode ?? true) },
                                      log: Log(category: .pipeline, directory: paths.logs)) { [weak self] pasted, corrected in
                self?.learning.learn(pasted: pasted, corrected: corrected)
            }
            watcher = w
            controller.onPasted = { [weak self, weak w] text in
                if case .listening = self?.lastState { return }          // si ya está dictando otra vez, no se mira el campo
                w?.begin(pasted: text)
            }
        }

        gestureScheduler = DispatchGestureScheduler()
        driver = HotkeyDriver(gesture: KeyGesture(), controller: controller, scheduler: gestureScheduler)
        #if SW_E2E
        e2e.apply(to: driver.gesture)
        #endif
        tap = HotkeyTap(hotkey: settings.hotkey, log: Log(category: .hotkey, directory: paths.logs)) { [weak self] ev in self?.driver.feed(ev) }
        driver.onCapturingChanged = { [weak self] capturing in
            DispatchQueue.main.async { self?.tap.setCapturing(capturing) }
        }
        // Una grabación que acaba sola (tope de 10 min): la máquina de la tecla vuelve a reposo.
        controller.onCaptureEnded = { [weak self] in self?.driver.captureEndedExternally() }
        appModel.suspendHotkey = { [weak self] on in self?.tap?.isSuspended = on }
        // La tecla se vuelve a intentar mientras no escuche (el permiso puede llegar después de abrir la app).
        tapSupervisor = TapSupervisor(start: { [weak self] in self?.tap.start() ?? false },
                                      escAvailable: { [weak self] in self?.tap.escAvailable ?? false }) { [weak self] st in
            guard let self else { return }
            self.status.setTapRunning(st.running); self.appModel.tapRunning = st.running
            self.appModel.escUnavailable = st.running && !st.esc
            self.pillModel.missingPermissions = st.running ? nil : L("platform.permission.inputMonitoring")
            if !st.running { self.log.error("tap_not_started", [:]) }
            else { self.log.info("tap_started", ["esc": .int(st.esc ? 1 : 0)]) }
            self.appModel.refreshPermissions()
        }
        tapSupervisor.poll()
        tapTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tapSupervisor.poll() }
        appModel.pasteIntoFrontApp = { [paster] text in paster!.insert(text) }
        // F3a · 5.4: «Pegar el último dictado» con un atajo global.
        pasteLast = PasteLastBinding(lastText: { [weak self] in self?.appModel.history.flatMap { PasteLast.latestText(in: $0) } }, sink: textSink,
                                     say: { [weak self] msg in self?.pill.update(.error(msg)) }, log: Log(category: .insertion, directory: paths.logs))
        pasteLast.apply(settings)
        appModel.suspendPasteLast = { [weak self] on in guard let self else { return }; if on { self.pasteLast.suspend(true) } else { self.pasteLast.apply(self.settings) } }
        appModel.countTokens = { [client] text in try client!.countTokens(text) }

        // Calienta el motor en segundo plano para que el primer dictado no pague la carga en frío (1,2-1,5 s).
        // Sin el modelo de voz (primera apertura) no hay nada que calentar: lo hace la bienvenida cuando la voz termina de bajar (H2).
        if install.voiceReady { startEngineWarmup() } else { wireFirstRun() }
        // La app es visible SIEMPRE (Dock + ventana), aunque la barra de menús esté llena y macOS esconda su icono.
        // Las pruebas de punta a punta la abren con `--sin-ventana` para que no robe el primer plano al fixture.
        if !CommandLine.arguments.contains("--sin-ventana") {
            if !isDev && Translocation.isTranslocated() { showTranslocationNotice() }      // H2: macOS la abrió desde una ruta de solo lectura
            else if install.needsWelcome { openWelcome(restart: false) }                    // H2: sin voz (o a medias) se abre la bienvenida, no el motor
            else { mainWindow.show() }
        }
        installHandoff()
        startRetentionSweeps()
        settingsSubscription = settingsController.subscribe { [weak self] s in self?.applySettings(s) }
        #if SW_E2E
        control = DevControl(app: self)
        control?.start(at: paths.root.appendingPathComponent("control.sock"))
        #endif
    }

    // MARK: Bienvenida, descarga de modelos y relevo de la limpieza

    func openWelcome(restart: Bool) {
        MainActor.assumeIsolated {
            install.showWelcome(settings: settingsController, loginItem: appModel.loginItem, restart: restart)
            guard let env = install.environment else { return }
            if env.importModel == nil { env.importModel = ImportRuntime.makeModel(app: appModel) }
            env.afterFinish = { [weak self] in self?.mainWindow.show() }
            env.onReopenApp = { [weak self] in self?.reopenApp() }
            install.welcomeModel?.resumeIfWasDownloading()
        }
    }

    /// El relevo del ayudante: espera a que no haya un dictado en curso y lo relanza con la limpieza.
    private func installHandoff() {
        install.onCoordinator = { [weak self] c in self?.wireCoordinator(c) }
        if let c = install.coordinator { wireCoordinator(c) }
        let h = CleanerHandoff(isDictating: { [weak self] in self?.isBusyDictating ?? false }, relaunch: { [weak self] in self?.relaunchEngineWithCleanup() })
        handoff = h
        handoffTimer = Timer.scheduledTimer(withTimeInterval: h.pollInterval, repeats: true) { _ in h.tick() }
    }

    /// Sin voz (primera apertura) no hay motor que calentar: lo hace la bienvenida al terminar de bajarla.
    private func wireFirstRun() { _ = install.ensureCoordinator() }

    private func wireCoordinator(_ c: InstallCoordinator) {
        c.onVoiceReady = { [weak self] in self?.startEngineWarmup() }
        c.onCleanupReady = { [weak self] in self?.handoff?.cleanupDownloaded() }
        c.$cleanup.receive(on: DispatchQueue.main).sink { [weak self] phase in
            switch phase {
            case .downloading(let p): self?.appModel.cleanupDownload = p.fraction
            case .waitingForNetwork, .paused: break                  // la cinta se queda donde estaba
            default: self?.appModel.cleanupDownload = nil
            }
        }.store(in: &installBag)
    }

    var isBusyDictating: Bool {
        if case .listening = lastState { return true }
        if case .processing = lastState { return true }
        return controller?.isCapturing ?? false
    }

    /// La limpieza no se carga en caliente, así que se relanza el ayudante con `--clean-model`, se calientan voz y limpieza y recién entonces se activa.
    private func relaunchEngineWithCleanup() {
        DispatchQueue.global(qos: .utility).async { [self] in
            client.relaunch(cleanModel: paths.cleanModel)
            // Una sola petición carga la voz (que el ayudante nuevo tiene fría) y la limpieza, y precalienta el prefijo del idioma del usuario; la limpieza
            // entra en cuanto contesta. Los otros idiomas se precalientan después, de uno en uno y nunca encima de un dictado (el ayudante es de un solo
            // hilo: una petición que llegue durante un precalentado espera detrás de él).
            let first: [String?] = [settings.language == "auto" ? nil : settings.language]
            do { _ = try client.warmCleanup(instruction: cleanupInstruction, languages: first) }
            catch { log.error("engine_relaunch_failed", ["step": .code("clean")]); client.markReady(); return }
            client.markReady()
            DispatchQueue.main.async { [self] in
                cleanerAvailable = true
                applySettings(settings)
                appModel.cleanerAvailabilityChanged()
                log.info("cleanup_available", [:])
            }
            let all: [String?] = ["es", "en", "it", nil]
            for lang in all where lang != first[0] {
                while isBusyDictating { Thread.sleep(forTimeInterval: 0.5) }
                _ = try? client.warmCleanup(instruction: cleanupInstruction, languages: [lang])
            }
            _ = try? client.warmCleanup(instruction: cleanupInstruction, languages: all)      // todo en caché: solo deja anotado qué recalentar si el ayudante se relanza
            cleanupPrimed = true
        }
    }

    private func showTranslocationNotice() {
        let alert = NSAlert()
        alert.messageText = WelcomeStrings.translocatedTitle
        alert.informativeText = WelcomeStrings.translocatedBody
        alert.addButton(withTitle: WelcomeStrings.close)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        quitConfirmed = true; NSApp.terminate(nil)
    }

    /// «Reabrir SkyWhisper» (algunos permisos de macOS solo se activan al reabrir la app).
    private func reopenApp() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]   // i18n:no orden de shell, no es texto
        try? p.run()
        quitConfirmed = true; NSApp.terminate(nil)
    }

    /// El calentado del motor (antes inline en `applicationDidFinishLaunching`): voz y, si ya está, la limpieza.
    private func startEngineWarmup() {
        guard !warmupStarted else { return }
        warmupStarted = true
        // «Listo» solo si el motor contestó de verdad. Antes se declaraba listo pasara lo que pasara (sin modelo, sin ayudante, muerto).
        DispatchQueue.global(qos: .utility).async { [client, self] in
            _ = try? client?.hello()
            do { try client?.warm(markReady: !cleanerAvailable) }
            catch { log.error("engine_warm_failed", ["error": .code(String(describing: error).prefix(40).lowercased().replacingOccurrences(of: " ", with: "_"))]); return }
            // Carga Qwen y precalienta la caché del prefijo (fuera del camino crítico: ≈ 2,7 s en la mini, ≈ 12 s en el Air).
            if cleanerAvailable { _ = try? client?.warmCleanup(instruction: cleanupInstruction, languages: ["es", "en", "it", nil]) }
            client?.markReady()
            self.biasQueue.sync { self.rebuildBias() }
            self.engineWarm = true
        }
    }

    /// Retención del audio (4.6): al abrir y cada 6 horas se borra el audio que pasó del plazo. Con «Siempre» no hace nada.
    private func startRetentionSweeps() {
        let sweep: () -> Void = { [weak self] in
            guard let self, let service = self.appModel.retention else { return }
            let retention = self.settings.audioRetention
            guard retention.days != nil else { return }
            DispatchQueue.global(qos: .utility).async {
                if let out = try? service.apply(retention) {
                    self.log.info("audio_retention", ["deleted": .int(out.deleted), "refused": .int(out.refused)])
                }
            }
        }
        sweep()
        retentionTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in sweep() }
    }

    /// Pulsar el icono del Dock abre la ventana (la app ya no es LSUIElement).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        mainWindow.show(); return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Salir por el Dock, ⌘Q o el menú pide confirmación (si no, un clic de más deja al usuario sin dictado: 15-dic 20:04). El sistema al
    /// apagar o cerrar sesión, y el canal de pruebas, salen sin preguntar. Decisión en `QuitPolicy` (probada en el núcleo).
    var quitFromControlChannel = false
    private var quitConfirmed = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let reason = AEKeyword(0x7768793F)   // kAEQuitReason «why?»: solo lo trae el apagado, el reinicio y el cierre de sesión
        let hasReason = event?.paramDescriptor(forKeyword: reason) != nil || event?.attributeDescriptor(forKeyword: reason) != nil
        var origin = QuitPolicy.origin(quitReasonPresent: hasReason, controlChannel: quitFromControlChannel)
        if quitConfirmed { origin = .confirmed }
        guard QuitPolicy.decide(origin) == .askFirst else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = L("menu.quitDialog.title")
        alert.informativeText = L("menu.quitDialog.text")
        alert.addButton(withTitle: L("menu.quitDialog.keep")); alert.addButton(withTitle: L("menu.quitDialog.quit"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn { quitConfirmed = true; return .terminateNow }
        return .terminateCancel
    }

    /// Sesgo de vocabulario recortado al tope del motor por frecuencia de uso (nunca en silencio: el registro lleva las cifras).
    /// Se llama al arrancar y cuando cambia el vocabulario; fuera del hilo principal.
    private func rebuildBias() {
        guard let client else { return }
        let vocab = settings.vocabulary
        let key = vocab.joined(separator: "\u{1F}")
        guard key != lastBiasKey else { return }
        guard !vocab.isEmpty else { lastBiasKey = key; controller.updateConfig { $0.bias = nil }; return }
        guard let b = try? DictionaryBias.build(vocabulary: vocab, historyURL: paths.history, countTokens: { try client.countTokens($0) }) else { return }
        lastBiasKey = key
        controller.updateConfig { $0.bias = b.text.isEmpty ? nil : b.text }
        log.info("bias_ready", ["kept": .int(b.kept.count), "dropped": .int(b.dropped.count), "tokens": .int(b.tokens), "max": .int(b.maxTokens)])
        if b.truncated { log.error("bias_truncated", ["dropped": .int(b.dropped.count)]) }
    }

    /// Un ajuste cambió (lo escribió `SettingsController`): el siguiente dictado lo usa, sin reiniciar la app.
    private func applySettings(_ s: Settings) {
        guard controller != nil else { return }
        client.languages = s.languages                 // F2: «Mis idiomas», vivo
        let promptBefore = cleanupInstruction
        SettingsApplier.apply(s, to: controller, cleaner: modelCleaner, cleanerAvailable: cleanerAvailable, lexicon: lexicon, frequent: frequentWords)
        if !s.learnFromCorrections { watcher?.cancel(.disabled) }
        cleanupInstruction = SettingsApplier.instructionSent(s)
        if tap.hotkey != s.hotkey { tap.hotkey = s.hotkey }
        pasteLast?.apply(s)
        DispatchQueue.global(qos: .utility).async { [self] in
            if engineWarm, cleanerAvailable, promptBefore != cleanupInstruction {
                _ = try? client?.warmCleanup(instruction: cleanupInstruction, languages: ["es", "en", "it", nil])
            }
            if engineWarm { biasQueue.sync { rebuildBias() } }
        }
    }

    /// Menú mínimo: con el icono en el Dock, ⌘Q y ⌘W tienen que funcionar.
    private func installMainMenu() {
        let main = NSMenu(); let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        let open = NSMenuItem(title: L("menu.open"), action: #selector(openMainWindow), keyEquivalent: ""); open.target = self
        appMenu.addItem(open)
        let prefs = NSMenuItem(title: AppSection.settings.title + "…", action: #selector(openSettingsSection), keyEquivalent: ","); prefs.target = self
        appMenu.addItem(prefs); appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        // Menú Edición estándar: sin él, ⌘V, ⌘C, ⌘X, ⌘A y ⌘Z no hacían nada en ningún campo de la ventana. `target = nil`: lo recibe quien
        // tenga el foco (el campo de texto, el editor).
        let editItem = NSMenuItem(); main.addItem(editItem)
        let editMenu = NSMenu(title: L("menu.main.edit")); editItem.submenu = editMenu
        editMenu.addItem(withTitle: L("common.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: L("menu.main.redo"), action: Selector(("redo:")), keyEquivalent: "z"); redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("menu.main.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("common.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("menu.main.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("menu.main.selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let winItem = NSMenuItem(); main.addItem(winItem)
        let winMenu = NSMenu(title: L("menu.main.window")); winItem.submenu = winMenu
        winMenu.addItem(withTitle: L("menu.main.closeWindow"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenu.addItem(withTitle: L("menu.main.minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        NSApp.mainMenu = main
    }

    @objc private func openMainWindow() { mainWindow.show() }
    @objc private func openSettingsSection() { mainWindow.show(.settings) }

    func applicationWillTerminate(_ notification: Notification) {
        history?.shutdown()         // último intento de guardar lo pendiente; lo que no entre queda en el archivo aparte
        tap?.stop()
        client?.shutdown()
        #if SW_E2E
        control?.stop()
        #endif
    }

    private func engineScript() -> URL {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Engine/skywhisper_engine.py")
        if let b = bundled, FileManager.default.fileExists(atPath: b.path) { return b }
        if !isDev, let b = bundled { return b }          // la variante final nunca busca el motor en la carpeta de trabajo (en Finder es `/`): si falta, el error se ve
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Engine/skywhisper_engine.py")
    }

    private func makeSource() throws -> AudioSource {
        #if SW_E2E
        if let s = try e2e.nextSource() { return s }
        #endif
        return mic
    }

    // MARK: DictationObserver (desde cualquier hilo)
    func dictation(_ state: DictationState) {
        lastState = state
        sounds.handle(state)
        if case .listening = state { watcher?.cancel(.dictated) }       // al dictar otra vez se deja de mirar el campo
        let now = Date()
        #if SW_E2E
        let showPill = !e2e.dryPaste        // la prueba sin teclas ni pegado tampoco enseña la píldora a quien esté delante
        #else
        let showPill = true
        #endif
        DispatchQueue.main.async { [self] in
            if showPill { pill.update(state) }
            status.update(state)
            appModel.state = state
            if let d = tracker.observe(state, at: now) { appModel.last = d; appModel.refreshPermissions() }
            // Un error también cambia la Biblioteca: un dictado que falló deja su fila «Sin transcribir» (B3/I3).
            switch state {
            case .pasted, .clipboardChanged, .secureInput, .noSpeech, .error:
                appModel.reloadLatest()
            default: break
            }
        }
    }

    func dictationLevel(_ rms: Float) {
        DispatchQueue.main.async { [self] in pillModel.push(level: rms) }
    }

    func dictationNotice(_ text: String?) {
        DispatchQueue.main.async { [self] in pillModel.notice = text }
    }
}
