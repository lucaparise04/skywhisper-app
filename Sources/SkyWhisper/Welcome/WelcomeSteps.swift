import SwiftUI
import AppKit
import SkyWhisperCore
import SkyWhisperInstall

// MARK: 3 · permisos

struct WelcomeStepPermissions: View {
    @ObservedObject var model: WelcomeModel
    var onReopen: () -> Void = {}
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            WelcomeTitle(title: WelcomeStrings.permissionsTitle, lead: WelcomeStrings.permissionsLead)
            ForEach(WelcomePermission.allCases, id: \.self) { p in card(p, dark) }
            HStack(alignment: .center, spacing: 10) {
                Text(WelcomeStrings.reopenNote).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                Button(WelcomeStrings.reopenButton, action: onReopen).buttonStyle(SkyActionButtonStyle())
            }
        }
    }
    private func card(_ p: WelcomePermission, _ dark: Bool) -> some View {
        let state = model.permissions[p] ?? .denied
        return WelcomeCard {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: state == .granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 18))
                    .foregroundStyle(state == .granted ? Theme.control(dark) : Theme.warningIcon(dark))
                VStack(alignment: .leading, spacing: 2) {
                    Text(WelcomeStrings.permissionTitle(p)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
                    Text(WelcomeStrings.permissionWhy(p)).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Text(WelcomeStrings.permissionState(state)).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(state == .granted ? Theme.control(dark) : Theme.warning(dark))
                if state != .granted {
                    Button(WelcomeStrings.permissionButton(p, state: state)) { model.openPanel(p) }.buttonStyle(SkyActionButtonStyle())
                }
            }
        }.accessibilityElement(children: .combine)
    }
}

// MARK: 4 · tecla

struct WelcomeStepKey: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var picker: HotkeyPickerModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            WelcomeTitle(title: WelcomeStrings.keyTitle, lead: WelcomeStrings.keyLead)
            WelcomeCard {
                HStack {
                    Text(picker.isListening ? WelcomeStrings.keyListening : WelcomeStrings.keyCurrent(picker.name))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.label(dark))
                    Spacer()
                    Button(WelcomeStrings.keyChange) { picker.startListening() }.buttonStyle(SkyActionButtonStyle()).disabled(picker.isListening)
                }
            }
            if let r = picker.rejection { Text(r).font(.system(size: 12.5)).foregroundStyle(Theme.errorText(dark)).fixedSize(horizontal: false, vertical: true) }
            ForEach(picker.advice, id: \.self) { Text($0).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

// MARK: 5 · prueba

struct WelcomeStepTrial: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var env: WelcomeEnvironment
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            WelcomeTitle(title: WelcomeStrings.tryTitle, lead: model.canTryDictation ? WelcomeStrings.tryLead(key: env.hotkey.name) : WelcomeStrings.tryWaitingForVoice)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).fill(Theme.field(dark))
                RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).strokeBorder(focused ? Theme.focusRing(dark) : Theme.line(dark), lineWidth: focused ? 3 : 1)
                TextEditor(text: $env.trial).font(.system(size: 14)).scrollContentBackground(.hidden).padding(8)
                    .focused($focused).disabled(!model.canTryDictation).accessibilityLabel(WelcomeStrings.tryTitle)
                if env.trial.isEmpty {
                    Text(WelcomeStrings.tryPlaceholder).font(.system(size: 14)).foregroundStyle(Theme.labelSecondary(dark)).padding(.horizontal, 13).padding(.vertical, 16)
                        .allowsHitTesting(false)
                }
            }.frame(height: 150)
            if !model.cleanupReady && model.wantsLocalCleanup {
                Label(WelcomeStrings.tryCleanupLater, systemImage: "hourglass").font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
            }
        }
    }
}

// MARK: 6 · listo

struct WelcomeStepReady: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var env: WelcomeEnvironment
    @ObservedObject var login: LaunchAtLoginModel
    @Environment(\.colorScheme) private var scheme

    init(model: WelcomeModel, env: WelcomeEnvironment) { self.model = model; self.env = env; login = env.launchAtLogin }

    var body: some View {
        if let importModel = env.importModel { WelcomeImportSlot(model: importModel) { content } } else { content }
    }

    private var content: some View {
        let dark = scheme == .dark
        let missing = missingItems
        return VStack(alignment: .leading, spacing: 10) {
            if missing.isEmpty {
                WelcomeTitle(title: WelcomeStrings.readyTitle, lead: WelcomeStrings.readyLead(key: env.hotkey.name))
            } else {
                WelcomeTitle(title: WelcomeStrings.notReadyTitle, lead: WelcomeStrings.notReadyLead(missing: missing))
            }
            WelcomeCard {
                Toggle(isOn: Binding(get: { login.isOn }, set: { login.setOn($0) })) {
                    Text(WelcomeStrings.launchAtLogin).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                }.toggleStyle(.switch)
            }
        }
    }
    private var missingItems: [String] {
        var out: [String] = []
        if !model.voiceReady { out.append(WelcomeStrings.missingVoice) }
        for p in WelcomePermission.allCases where model.permissions[p] != .granted { out.append(WelcomeStrings.permissionTitle(p)) }
        return out
    }
}
