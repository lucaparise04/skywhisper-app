import SwiftUI
import AVFoundation
import SkyWhisperCore

/// Ajustes: la tecla (⌘ o ⌥ derecho), el micrófono que usa la Mac (solo se lee) y dónde están los datos. Solo lo que ya funciona.
struct PreferencesView: View {
    @ObservedObject var app: AppModel
    @StateObject private var model: PreferencesModel
    @Environment(\.colorScheme) private var scheme
    /// Escucha de «Cambiar…»: un monitor local de teclado, vivo solo mientras se espera la tecla (no pide ningún permiso).
    @State private var keyMonitor: Any?

    init(app: AppModel) {
        self.app = app
        _model = StateObject(wrappedValue: PreferencesModel(settings: SettingsAccess(controller: app.settings), paths: app.paths,
                                                            microphoneName: { AVCaptureDevice.default(for: .audio)?.localizedName },
                                                            loginItem: app.loginItem, retention: app.retention))
    }

    /// Para las capturas sin pantalla: un modelo ya armado.
    init(app: AppModel, model: PreferencesModel) { self.app = app; _model = StateObject(wrappedValue: model) }

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            SectionHeader(L("section.settings"), subtitle: L("settings.subtitle"))
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Metrics.boxGap) {
                    hotkeyBox(dark: dark)
                    PasteLastBox(app: app)
                    microphoneBox(dark: dark)
                    startupBox(dark: dark)
                    FormRow(title: L("settings.data.title"), subtitle: L("settings.data.subtitle")) {
                        Button { app.willOpenOtherApp(); NSWorkspace.shared.open(model.paths.root) } label: { Label(L("settings.data.showInFinder"), systemImage: "folder") }
                            .buttonStyle(SkyActionButtonStyle())
                    }
                    .skyBox()
                    ImportBox(app: app)                                                                       // «Traer mis datos…» (solo si hay datos de la otra app)
                    audioStorageBox(dark: dark)
                    learningBox(dark: dark)
                    PrivacyBox(model: PrivacyModel(settings: SettingsAccess(controller: app.settings)))      // F3b · 5.5
                    UninstallBox(app: app)                                                                    // «Modelos» y «Desinstalar SkyWhisper…»
                    Text(model.footer).font(.system(size: 12.5)).foregroundStyle(Theme.labelSecondary(dark)).padding(.leading, 16)
                    if model.saveFailed {
                        Text(L("common.saveFailedChange")).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)).padding(.leading, 16)
                    }
                }
                .padding(.leading, Theme.Metrics.contentLeading).padding(.trailing, 22).padding(.bottom, 28)
            }
        }
        .onAppear { model.hotkeyPicker.onListeningChanged = { [weak app] on in app?.suspendHotkey?(on) }; model.audioStorage.refreshUsage() }
        .onDisappear { model.hotkeyPicker.stopListening() }
        .onChange(of: model.hotkeyPicker.isListening) { _, on in on ? startKeyMonitor() : stopKeyMonitor() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in model.hotkeyPicker.stopListening() }
        .alert(L("settings.audio.alertTitle"), isPresented: Binding(get: { model.audioStorage.pending != nil }, set: { if !$0 { model.audioStorage.cancel() } }),
               presenting: model.audioStorage.pending) { _ in
            Button(L("settings.audio.delete"), role: .destructive) { model.audioStorage.confirm() }
            Button(L("settings.audio.keep"), role: .cancel) { model.audioStorage.cancel() }
        } message: { Text(model.audioStorage.confirmationText($0)) }
        .onReceive(app.$current) { _ in model.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.reload() }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in model.reload() }   // un micrófono que se conecta o se quita
    }

    private func hotkeyBox(dark: Bool) -> some View {
        let picker = model.hotkeyPicker
        return VStack(spacing: 0) {
            FormRow(title: L("settings.hotkey.title"), subtitle: L("settings.hotkey.subtitle")) {
                HStack(spacing: 10) {
                    if picker.isListening {
                        Text(L("settings.hotkey.listening")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.selectionText(dark))
                            .padding(.horizontal, 12).frame(height: Theme.Metrics.buttonHeight)
                            .background(Capsule().fill(Theme.selection(dark)))
                        Button(L("common.cancel")) { picker.stopListening() }.buttonStyle(SkyActionButtonStyle())
                    } else {
                        Text(picker.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
                            .padding(.horizontal, 12).frame(height: Theme.Metrics.buttonHeight)
                            .background(RoundedRectangle(cornerRadius: Theme.Metrics.buttonRadius).fill(Theme.field(dark)))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.buttonRadius).strokeBorder(Theme.line(dark), lineWidth: 1))
                            .accessibilityLabel(L("settings.hotkey.current", picker.name))
                        Button(L("common.change")) { picker.startListening() }.buttonStyle(SkyActionButtonStyle())
                    }
                }
            }
            if picker.isListening || picker.rejection != nil || !picker.advice.isEmpty || picker.canRestore {
                Rectangle().fill(Theme.line(dark)).frame(height: 1).padding(.leading, 16)
                VStack(alignment: .leading, spacing: 6) {
                    if picker.isListening && picker.rejection == nil {
                        note("keyboard", L("settings.hotkey.prompt"), dark: dark, color: Theme.labelSecondary(dark))
                    }
                    if let why = picker.rejection { note("exclamationmark.triangle.fill", why, dark: dark, color: Theme.warning(dark), icon: Theme.warningIcon(dark)) }
                    if !picker.isListening {
                        ForEach(picker.advice, id: \.self) { note("info.circle", $0, dark: dark, color: Theme.labelSecondary(dark)) }
                    }
                    if picker.canRestore && !picker.isListening {
                        Button(L("common.backTo", HotkeyPickerModel.restoreTarget.displayName)) { picker.restoreDefault() }.buttonStyle(SkyActionButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 9, leading: 16, bottom: 10, trailing: 14))
            }
        }
        .skyBox()
    }

    private func note(_ symbol: String, _ text: String, dark: Bool, color: Color, icon: Color? = nil) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(icon ?? Theme.accentText(dark))
            Text(text).font(.system(size: 12)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// Abrir al encender (4.8) y sonidos (5.6).
    private func startupBox(dark: Bool) -> some View {
        let login = model.launchAtLogin
        return VStack(spacing: 0) {
            FormRow(title: L("settings.login.title"), subtitle: L("settings.login.subtitle")) {
                Toggle(L("settings.login.title"), isOn: Binding(get: { login.isOn }, set: { login.setOn($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.control(dark))
            }
            if login.needsApproval || login.errorText != nil {
                Rectangle().fill(Theme.line(dark)).frame(height: 1).padding(.leading, 16)
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Theme.warningIcon(dark))
                    Text(login.errorText ?? LaunchAtLoginModel.approvalText).font(.system(size: 12)).foregroundStyle(Theme.warning(dark))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if login.needsApproval { Button(L("settings.login.openSystemSettings")) { app.willOpenOtherApp(); login.openSystemSettings() }.buttonStyle(SkyActionButtonStyle()) }
                }
                .padding(EdgeInsets(top: 9, leading: 16, bottom: 10, trailing: 14))
            }
            Rectangle().fill(Theme.line(dark)).frame(height: 1).padding(.leading, 16)
            FormRow(title: L("settings.sounds.title"), subtitle: L("settings.sounds.subtitle")) {
                Toggle(L("settings.sounds.title"), isOn: Binding(get: { model.soundsEnabled }, set: { model.setSounds($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.control(dark))
            }
        }
        .skyBox()
    }

    /// El interruptor de «Aprender de mis correcciones» (encendido de fábrica).
    private func learningBox(dark: Bool) -> some View {
        FormRow(title: PreferencesModel.learnTitle, subtitle: PreferencesModel.learnHelp) {
            Toggle(PreferencesModel.learnTitle, isOn: Binding(get: { model.learnFromCorrections }, set: { model.setLearnFromCorrections($0) }))
                .toggleStyle(.switch).labelsHidden().tint(Theme.switchOn(dark))
        }
        .skyBox()
    }

    /// Audio guardado (4.6): plazo, espacio que ocupa y, antes de borrar, el aviso con la cuenta.
    private func audioStorageBox(dark: Bool) -> some View {
        let store = model.audioStorage
        return FormRow(title: L("settings.audio.title"), subtitle: L("settings.audio.subtitle", store.usageText)) {
            Picker(L("settings.audio.title"), selection: Binding(get: { store.retention }, set: { store.choose($0) })) {
                ForEach(AudioRetention.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().frame(width: 130)
        }
        .skyBox()
    }

    private func startKeyMonitor() {
        stopKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { event in
            guard model.hotkeyPicker.isListening else { return event }
            if event.type == .flagsChanged { model.hotkeyPicker.receiveFlagsChanged(keyCode: Int(event.keyCode), rawFlags: UInt64(event.modifierFlags.rawValue)) }
            else { model.hotkeyPicker.receiveKeyDown(keyCode: Int(event.keyCode), autorepeat: event.isARepeat) }
            return nil                                   // la tecla elegida no llega a ningún otro sitio
        }
    }

    private func stopKeyMonitor() { if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil } }

    /// Micrófono: la explicación a la izquierda y, a la derecha, el nombre del dispositivo con su botón debajo. Así la ayuda no se queda en tres líneas con
    /// «sigue.» sola y el botón nunca se corta con «…».
    private func microphoneBox(dark: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("settings.mic.title")).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                if model.hasMicrophone {
                    Text(PreferencesModel.microphoneHelp).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(PreferencesModel.noMicrophoneWarning, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12)).foregroundStyle(Theme.warning(dark)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 6) {
                Text(model.microphoneLabel).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark)).lineLimit(1).truncationMode(.middle)
                Button { app.willOpenOtherApp(); NSWorkspace.shared.open(PreferencesModel.micSettingsURL) } label: {
                    Text(L("settings.mic.change")).lineLimit(1).fixedSize()
                }
                .buttonStyle(SkyActionButtonStyle())
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 14))
        .frame(minHeight: Theme.Metrics.boxRowMin)
        .skyBox()
    }
}
