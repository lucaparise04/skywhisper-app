import SwiftUI
import SkyWhisperCore
import SkyWhisperPlatform

/// Fila de Ajustes de «Pegar el último dictado» (5.4): la combinación puesta, «Cambiar…», «Quitar» y «Volver a la de fábrica».
struct PasteLastBox: View {
    @ObservedObject var app: AppModel
    @StateObject private var picker: PasteLastPickerModel
    @Environment(\.colorScheme) private var scheme
    @State private var keyMonitor: Any?

    init(app: AppModel) {
        self.app = app
        _picker = StateObject(wrappedValue: PasteLastPickerModel(settings: SettingsAccess(controller: app.settings)))
    }

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            FormRow(title: PasteLastText.title, subtitle: PasteLastText.help) {
                HStack(spacing: 10) {
                    if picker.isListening {
                        Text(PasteLastText.listeningChip).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.selectionText(dark))
                            .padding(.horizontal, 12).frame(height: Theme.Metrics.buttonHeight).background(Capsule().fill(Theme.selection(dark)))
                        Button(PasteLastText.cancel) { picker.stopListening() }.buttonStyle(SkyActionButtonStyle())
                    } else {
                        Text(picker.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
                            .padding(.horizontal, 12).frame(height: Theme.Metrics.buttonHeight)
                            .background(RoundedRectangle(cornerRadius: Theme.Metrics.buttonRadius).fill(Theme.field(dark)))
                            .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.buttonRadius).strokeBorder(Theme.line(dark), lineWidth: 1))
                            .accessibilityLabel(PasteLastText.current(picker.name))
                        Button(PasteLastText.change) { picker.startListening() }.buttonStyle(SkyActionButtonStyle())
                    }
                }
            }
            if picker.isListening || picker.rejection != nil || picker.canRestore || picker.saveFailed {
                Rectangle().fill(Theme.line(dark)).frame(height: 1).padding(.leading, 16)
                VStack(alignment: .leading, spacing: 6) {
                    if picker.isListening && picker.rejection == nil { note("keyboard", PasteLastText.listening, dark: dark, color: Theme.labelSecondary(dark), icon: nil) }
                    if let why = picker.rejection { note("exclamationmark.triangle.fill", why, dark: dark, color: Theme.warning(dark), icon: Theme.warningIcon(dark)) }
                    if picker.saveFailed { note("exclamationmark.triangle.fill", PasteLastText.saveFailed, dark: dark, color: Theme.errorText(dark), icon: nil) }
                    if !picker.isListening {
                        HStack(spacing: 8) {
                            if picker.setting.enabled { Button(PasteLastText.turnOff) { picker.turnOff() }.buttonStyle(SkyActionButtonStyle()) }
                            if picker.canRestore { Button(PasteLastText.restore(ShortcutKey.factory.displayName)) { picker.restoreDefault() }.buttonStyle(SkyActionButtonStyle()) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 9, leading: 16, bottom: 10, trailing: 14))
            }
        }
        .skyBox()
        .onAppear { picker.onListeningChanged = { [weak app] on in app?.suspendPasteLast?(on) } }
        .onDisappear { picker.stopListening() }
        .onChange(of: picker.isListening) { _, on in on ? startMonitor() : stopMonitor() }
        .onReceive(app.$current) { _ in picker.reload() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in picker.stopListening() }
    }

    private func note(_ symbol: String, _ text: String, dark: Bool, color: Color, icon: Color?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(icon ?? Theme.accentText(dark))
            Text(text).font(.system(size: 12)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func startMonitor() {
        stopMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            guard picker.isListening else { return event }
            picker.receiveKeyDown(keyCode: Int(event.keyCode), mods: ShortcutFlags.mods(event.modifierFlags), autorepeat: event.isARepeat)
            return nil
        }
    }

    private func stopMonitor() { if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil } }
}
