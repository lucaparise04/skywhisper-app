import SwiftUI
import AppKit
import SkyWhisperCore
import SkyWhisperInstall

/// Lo que la bienvenida necesita de la app (para no atarla al delegado): la tecla elegida, el campo de prueba y las acciones.
@MainActor
final class WelcomeEnvironment: ObservableObject {
    let hotkey: HotkeyPickerModel
    let launchAtLogin: LaunchAtLoginModel
    @Published var trial = ""
    /// «Traer mis datos…»: solo si hay datos de la otra app en esta Mac (la tarjeta del último paso).
    @Published var importModel: ImportModel?
    var onFinish: () -> Void = {}
    /// Lo que hace la app al cerrar la bienvenida (abrir la ventana principal).
    var afterFinish: () -> Void = {}
    var onReopenApp: () -> Void = {}
    init(hotkey: HotkeyPickerModel, launchAtLogin: LaunchAtLoginModel) { self.hotkey = hotkey; self.launchAtLogin = launchAtLogin }
}

/// La ventana de la bienvenida: seis pasos, una barra de progreso global y un solo botón principal por paso (plano, decisión 2).
struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var env: WelcomeEnvironment
    @Environment(\.colorScheme) private var scheme

    static let size = CGSize(width: 640, height: 540)

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            header(dark)
            Group {
                switch model.step {
                case 1: WelcomeStepChecks(model: model)
                case 2: WelcomeStepDownload(model: model)
                case 3: WelcomeStepPermissions(model: model, onReopen: env.onReopenApp)
                case 4: WelcomeStepKey(model: model, picker: env.hotkey)
                case 5: WelcomeStepTrial(model: model, env: env)
                default: WelcomeStepReady(model: model, env: env)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 36).padding(.top, 8)
            footer(dark)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(Theme.windowBackground(dark))
    }

    private func header(_ dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(WelcomeStrings.stepCounter(model.step, of: WelcomeModel.stepCount))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.labelSecondary(dark))
                Spacer()
            }
            ProgressView(value: model.progressFraction).progressViewStyle(.linear).tint(Theme.control(dark))
                .accessibilityLabel(WelcomeStrings.stepCounter(model.step, of: WelcomeModel.stepCount))
        }
        .padding(.horizontal, 36).padding(.top, 34).padding(.bottom, 14)
    }

    private func footer(_ dark: Bool) -> some View {
        HStack {
            if model.step > 1 { Button(WelcomeStrings.back) { model.back() }.buttonStyle(SkyActionButtonStyle(large: true)) }
            Spacer()
            primaryButton
        }
        .padding(.horizontal, 36).padding(.vertical, 18)
        .overlay(alignment: .top) { Rectangle().fill(Theme.lineSoft(dark)).frame(height: 1) }
    }

    @ViewBuilder private var primaryButton: some View {
        switch model.step {
        case 1:
            Button(WelcomeStrings.continue) { model.next() }.buttonStyle(SkyActionButtonStyle(kind: .primary, large: true)).disabled(!model.canStart)
        case 2 where !model.consented && !model.voiceReady:
            Button(WelcomeStrings.download) { model.startDownload() }.buttonStyle(SkyActionButtonStyle(kind: .primary, large: true)).disabled(!model.canStart)
        case 6:
            Button(WelcomeStrings.finish) { model.finish(); env.onFinish() }.buttonStyle(SkyActionButtonStyle(kind: .primary, large: true))
        default:
            Button(WelcomeStrings.continue) { model.next() }.buttonStyle(SkyActionButtonStyle(kind: .primary, large: true))
        }
    }
}

// MARK: piezas comunes

struct WelcomeTitle: View {
    let title: String; var lead: String?
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Theme.brandFont(size: 26)).foregroundStyle(Theme.navy(dark))
            if let lead { Text(lead).font(.system(size: 13.5)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true) }
        }.padding(.bottom, 14)
    }
}

/// Una caja redondeada con el fondo de tarjeta del diseño.
struct WelcomeCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        content().padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).fill(Theme.group(dark)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).strokeBorder(Theme.lineSoft(dark), lineWidth: 1))
    }
}

// MARK: 1 · comprobaciones

struct WelcomeStepChecks: View {
    @ObservedObject var model: WelcomeModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            WelcomeTitle(title: WelcomeStrings.welcomeTitle, lead: WelcomeStrings.welcomeLead)
            WelcomeCard {
                VStack(alignment: .leading, spacing: 9) {
                    row(WelcomeStrings.checkAppleSilicon, ok: !model.problems.contains(.notAppleSilicon), dark)
                    row(WelcomeStrings.checkSystem, ok: !model.problems.contains { if case .oldSystem = $0 { return true }; return false }, dark)
                    row(WelcomeStrings.memoryLine(tier: model.tier), ok: true, dark)
                    row(WelcomeStrings.checkDisk, ok: !model.problems.contains { if case .notEnoughDisk = $0 { return true }; return false }, dark)
                }
            }
            ForEach(Array(model.problems.enumerated()), id: \.offset) { _, p in
                Text(WelcomeStrings.problem(p)).font(.system(size: 12.5)).foregroundStyle(Theme.errorText(dark)).fixedSize(horizontal: false, vertical: true)
            }
            if !model.problems.isEmpty { Button(WelcomeStrings.checkAgain) { model.evaluateSystem() }.buttonStyle(SkyActionButtonStyle()) }
        }
    }
    private func row(_ text: String, ok: Bool, _ dark: Bool) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill").font(.system(size: 14)).frame(width: 18)
                .foregroundStyle(ok ? Theme.control(dark) : Theme.errorText(dark))
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
}

// MARK: 2 · descarga

struct WelcomeStepDownload: View {
    @ObservedObject var model: WelcomeModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let voice = model.coordinator.downloader.manifest.model(ModelID.voice)?.totalBytes ?? 0
        let cleanup = model.coordinator.downloader.manifest.model(ModelID.cleanup)?.totalBytes ?? 0
        VStack(alignment: .leading, spacing: 10) {
            WelcomeTitle(title: WelcomeStrings.downloadTitle,
                         lead: WelcomeStrings.consent(voice: voice, cleanup: model.wantsLocalCleanup ? cleanup : nil))
            if model.tier == .ligero && !model.consented {
                WelcomeCard {
                    Toggle(isOn: $model.wantsLocalCleanup) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(WelcomeStrings.optionalCleanupTitle).font(.system(size: 13))
                            Text(WelcomeStrings.optionalCleanupNote).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                        }
                    }.toggleStyle(.switch).onChange(of: model.wantsLocalCleanup) { _, _ in model.evaluateSystem() }
                }
            }
            WelcomeCard {
                VStack(alignment: .leading, spacing: 14) {
                    ModelProgressRow(title: WelcomeStrings.voiceLabel, phase: model.coordinator.voice, total: voice,
                                     onRetry: { model.resumeDownload() })
                    if model.wantsLocalCleanup || model.coordinator.cleanup != .pending {
                        ModelProgressRow(title: WelcomeStrings.cleanupLabel, phase: model.coordinator.cleanup, total: cleanup,
                                         onRetry: { model.resumeDownload() })
                    }
                }
            }
            controls(dark)
        }
    }
    @ViewBuilder private func controls(_ dark: Bool) -> some View {
        HStack(spacing: 8) {
            if model.isDownloading { Button(WelcomeStrings.pause) { model.pauseDownload() }.buttonStyle(SkyActionButtonStyle()) }
            if case .paused = model.coordinator.voice { Button(WelcomeStrings.resume) { model.resumeDownload() }.buttonStyle(SkyActionButtonStyle()) }
            if case .paused = model.coordinator.cleanup { Button(WelcomeStrings.resume) { model.resumeDownload() }.buttonStyle(SkyActionButtonStyle()) }
            if model.consented && !model.downloadsSettled {
                Button(WelcomeStrings.removeDownloaded) { model.removeDownloaded() }.buttonStyle(SkyActionButtonStyle())
            }
        }
        if model.isDownloading { Text(WelcomeStrings.downloadingNote).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)) }
    }
}

struct ModelProgressRow: View {
    let title: String; let phase: ModelPhase; let total: Int64; var onRetry: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 5) {
            HStack { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark)); Spacer(); status(dark) }
            ProgressView(value: fraction).progressViewStyle(.linear).tint(Theme.control(dark)).accessibilityLabel(title)
            detail(dark)
        }
    }
    private var fraction: Double {
        switch phase { case .done: return 1; case .downloading(let p): return p.fraction; default: return 0 }
    }
    @ViewBuilder private func status(_ dark: Bool) -> some View {
        switch phase {
        case .done: Label(WelcomeStrings.done, systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.control(dark))
        case .pending: Text(WelcomeStrings.pending).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        case .paused: Text(WelcomeStrings.paused).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        case .waitingForNetwork: Text(WelcomeStrings.waitingNetwork).font(.system(size: 12)).foregroundStyle(Theme.warning(dark))
        case .downloading(let p): Text("\(Int(p.fraction * 100)) %").font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        case .failed: EmptyView()
        }
    }
    @ViewBuilder private func detail(_ dark: Bool) -> some View {
        switch phase {
        case .downloading(let p):
            Text(WelcomeStrings.progress(done: p.bytesDone, total: max(total, p.bytesTotal), bytesPerSecond: p.bytesPerSecond))
                .font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        case .failed(let f):
            HStack {
                Text(WelcomeStrings.failure(f)).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)).fixedSize(horizontal: false, vertical: true)
                Button(WelcomeStrings.retry, action: onRetry).buttonStyle(SkyActionButtonStyle())
            }
        default: EmptyView()
        }
    }
}
