import SwiftUI
import Charts
import SkyWhisperCore
import SkyWhisperPlatform

/// Inicio: el cielo es el estado (despejado, preparando o nublado), la tecla, lo de hoy y la semana, el último dictado y los permisos.
struct HomeView: View {
    @ObservedObject var app: AppModel
    @StateObject private var model: HomeModel
    @Environment(\.colorScheme) private var scheme
    @State private var repasteNote: String?
    private let minute = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    init(app: AppModel) {
        self.app = app
        _model = StateObject(wrappedValue: Self.makeModel(app))
    }

    /// Para las capturas sin pantalla: un modelo ya armado.
    init(app: AppModel, model: HomeModel) { self.app = app; _model = StateObject(wrappedValue: model) }

    static func makeModel(_ app: AppModel) -> HomeModel {
        HomeModel(history: app.history, hotkey: { app.current.hotkey }, engineReady: { app.engineReady },
                  engineStatus: { app.engineStatus }, permissions: { Self.permissionRows(app) })
    }

    static func permissionRows(_ app: AppModel) -> [PermissionRow] {
        let info: [(PermissionKind, String)] = [(.microphone, L("home.perm.microphone")), (.accessibility, L("home.perm.accessibility")), (.inputMonitoring, L("home.perm.inputMonitoring"))]
        return info.map { kind, purpose in
            var ok = app.permissions[kind] == .granted
            if kind == .inputMonitoring { ok = ok && app.tapRunning }
            return PermissionRow(id: kind.rawValue, title: kind.title, purpose: purpose, granted: ok)
        }
    }

    /// Ventana baja o estrecha (el mínimo, 860 × 560): menos aire y un rayo y un gráfico más chicos, para que quepa todo, permisos incluidos.
    /// `tight`: ni así cabe el texto (un resumen largo, un idioma de frases largas): se quita aire y se achica el gráfico. Si tampoco basta, Inicio se desplaza.
    private struct Fit { var compact: Bool; var narrow: Bool; var tight = false }
    static let compactBelow: CGFloat = 640, narrowBelow: CGFloat = 760

    var body: some View {
        GeometryReader { g in
            let compact = g.size.height < Self.compactBelow, narrow = g.size.width < Self.narrowBelow
            // De la más holgada a la más apretada: la primera que cabe a lo alto. Solo si ninguna cabe, se desplaza (nada se esconde ni se corta).
            ViewThatFits(in: .vertical) {
                content(Fit(compact: compact, narrow: narrow))
                content(Fit(compact: compact, narrow: narrow, tight: true))
                ScrollView(.vertical) { content(Fit(compact: compact, narrow: narrow, tight: true)) }.defaultScrollAnchor(.top)
            }
        }
            .onChange(of: app.historyRevision) { _, _ in model.reload() }
            .onChange(of: app.permissions) { _, _ in model.reload() }
            .onChange(of: app.engineReady) { _, _ in model.reload() }
            .onChange(of: app.engineStatus) { _, _ in model.reload() }
            .onChange(of: app.tapRunning) { _, _ in model.reload() }
            .onChange(of: app.current.hotkey) { _, _ in model.reload() }
            .onReceive(minute) { _ in model.reload() }
            .onAppear { model.reload() }
    }

    private func content(_ fit: Fit) -> some View {
        let dark = scheme == .dark
        let cap: CGFloat = fit.tight ? 24 : 110       // lo más que separa la semana de los permisos
        return ZStack(alignment: .top) {
            // El cielo llega hasta el borde izquierdo de la ventana: pasa por detrás del panel de la barra lateral.
            SkyBackdrop(cloudy: model.phase == .missingPermission || model.phase == .engineProblem).allowsHitTesting(false)
                .padding(.leading, -Theme.Metrics.contentLeft)
            VStack(alignment: .leading, spacing: 0) {
                if let f = app.cleanupDownload { CleanupDownloadRibbon(fraction: f).padding(.bottom, 10) }
                hero(dark: dark, fit: fit)
                HStack(alignment: .top, spacing: fit.narrow ? 28 : 36) {
                    usage(dark: dark, fit: fit).frame(maxWidth: .infinity, alignment: .leading)
                    lastCard(dark: dark).frame(width: fit.narrow ? 276 : 312)
                }
                .padding(.top, fit.tight ? 8 : fit.compact ? 12 : 26)
                Spacer(minLength: 12).frame(minHeight: 12, idealHeight: cap, maxHeight: cap)      // en una ventana muy alta los permisos no se van al fondo, 300 pt lejos de la semana
                Rectangle().fill(Theme.line(dark)).frame(height: 1)
                permissionsRow(dark: dark).padding(.top, fit.tight ? 10 : 14)
            }
            .frame(maxWidth: 1080, alignment: .topLeading)
            .padding(.leading, 28).padding(.trailing, 26).padding(.top, fit.tight || fit.compact ? 32 : 70).padding(.bottom, fit.tight ? 10 : fit.compact ? 14 : 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: cielo, título, tecla y rayo

    private func hero(dark: Bool, fit: Fit) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: fit.tight ? 6 : 10) {
                Text(model.heading).font(.system(size: 32, weight: .bold)).tracking(-0.7).foregroundStyle(Theme.navy(dark))
                Text(model.tagline).font(.system(size: 15)).lineSpacing(3.5).foregroundStyle(Theme.navySecondary(dark)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 440, alignment: .leading)
                Group {
                    switch model.phase {
                    case .ready: keyAndGestures(dark: dark)
                    case .preparing, .engineProblem: Color.clear.frame(height: 6)
                    case .missingPermission:
                        Button { app.willOpenOtherApp(); Permissions.openPanel(PermissionKind(rawValue: model.missingPermissions.first?.id ?? "") ?? .accessibility) } label: {
                            Label(L("home.openSystemSettings"), systemImage: "arrow.up.forward.app")
                        }
                        .buttonStyle(SkyActionButtonStyle(kind: .primary, large: true))
                    }
                }
                .padding(.top, fit.tight ? 2 : 8)
            }
            Spacer(minLength: 0)
            MiniBolt(height: fit.tight ? 112 : fit.compact ? 150 : 188, colors: Theme.miniBoltStops(dark), processing: model.phase == .preparing || model.engine.isRestarting)
                .saturation(model.phase == .missingPermission || model.phase == .engineProblem ? 0.22 : 1)
                .opacity(model.phase == .missingPermission || model.phase == .engineProblem ? 0.62 : 1)
                .padding(.trailing, fit.narrow ? 40 : 98).accessibilityHidden(true)
        }
        .animation(.easeInOut(duration: 0.6), value: model.phase)
    }

    private func keyAndGestures(dark: Bool) -> some View {
        HStack(spacing: 20) {
            // En la app la tecla es solo un dibujo: no se pulsa.
            HStack(spacing: 8) {
                if model.hotkeyTitle.hasPrefix("⌘") {
                    Image(systemName: "command").font(.system(size: 14, weight: .semibold))
                    Text(String(model.hotkeyTitle.dropFirst(2))).font(.system(size: 17, weight: .semibold))
                } else { Text(model.hotkeyTitle).font(.system(size: 17, weight: .semibold)) }
            }
            .foregroundStyle(Theme.navy(dark)).padding(.horizontal, 22).frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 14).fill(dark ? Color.white.opacity(0.12) : Color.white)
                .shadow(color: .black.opacity(dark ? 0.3 : 0.16), radius: 0, x: 0, y: 3))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line(dark), lineWidth: 1))
            .accessibilityElement(children: .ignore).accessibilityLabel(L("home.keyA11y", model.hotkeyTitle))
            VStack(alignment: .leading, spacing: 5) {
                (Text(L("home.gesture.doubleTap") + " ").fontWeight(.semibold) + Text(L("home.gesture.handsFree")))
                (Text(verbatim: "Esc ").fontWeight(.semibold) + Text(L("home.gesture.cancel")))   // i18n:no la tecla Esc se llama igual en los tres idiomas
            }
            .font(.system(size: 13)).foregroundStyle(Theme.navySecondary(dark))
        }
    }

    // MARK: hoy y semana

    private func usage(dark: Bool, fit: Fit) -> some View {
        let t = model.todaySentence
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("home.today")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
            Text(Self.todayText(t))
                .font(.system(size: 17)).lineSpacing(4).foregroundStyle(Theme.label(dark)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            // Etiquetas cortas («jue») cuando las largas («jue 10») no caben una al lado de otra: a 860 de ancho se pisaban («jue 10vie 11»).
            GeometryReader { g in weekChart(dark: dark, long: g.size.width >= Self.longLabelsFrom) }
                .frame(minHeight: fit.tight ? 52 : fit.compact ? 92 : 150, maxHeight: 270).padding(.top, 4)
            Text(model.weekFootnote).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
    }

    /// «Llevas 2 dictados y 55 palabras en 7 minutos de voz.»: la frase del idioma, con el recuento de dictados y de palabras en negrita (el orden lo fija cada idioma).
    static func todayText(_ t: (dictations: String, words: String, minutes: String)) -> AttributedString {
        var out = AttributedString(L("home.todaySentence", t.dictations, t.words, t.minutes))
        for bold in [t.dictations, t.words] {
            if let r = out.range(of: bold) { out[r].inlinePresentationIntent = .stronglyEmphasized }
        }
        return out
    }

    /// Ancho del gráfico desde el que caben siete etiquetas largas («mié 9»): ≈ 7 × 42 pt.
    static let longLabelsFrom: CGFloat = 310

    private func dayLabel(_ d: WeekDay, long: Bool = true) -> String {
        if d.isToday { return L("home.chart.today") }
        let f = DateFormatter(); f.locale = L10n.locale; f.dateFormat = long ? "EEE d" : "EEE"
        return f.string(from: d.start).replacingOccurrences(of: ".", with: "")
    }

    private func weekChart(dark: Bool, long: Bool) -> some View {
        Chart(model.week) { d in
            BarMark(x: .value(L("home.chart.day"), dayLabel(d, long: long)), y: .value(L("home.chart.dictations"), d.dictations), width: 26)
                .foregroundStyle(d.isToday ? Theme.control(dark) : Theme.controlSoft(dark))
                .cornerRadius(3)
                .annotation(position: .top, spacing: 4) {
                    if d.isToday || d.isMax {
                        Text(Spanish.group(d.dictations)).font(.system(size: 12, weight: d.isToday ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(d.isToday ? Theme.label(dark) : Theme.labelSecondary(dark))
                    }
                }
        }
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...(Double(max(1, model.week.map(\.dictations).max() ?? 1)) * 1.18))
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let s = value.as(String.self) {
                        let today = s == L("home.chart.today")
                        Text(s).font(.system(size: 12, weight: today ? .bold : .regular)).monospacedDigit()
                            .foregroundStyle(today ? Theme.label(dark) : Theme.labelSecondary(dark))
                    }
                }
                AxisTick(length: 0)
            }
        }
        .chartPlotStyle { $0.background(alignment: .bottom) { Rectangle().fill(Theme.line(dark)).frame(height: 1) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("home.chart.a11y", model.week.map { "\(dayLabel($0)), \(Spanish.group($0.dictations))" }.joined(separator: "; ")))
    }

    // MARK: último dictado

    private func lastCard(dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("home.last.title")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
                Spacer()
                if let l = model.last {
                    Button(L("home.last.viewInLibrary")) { app.openInLibrary(id: l.id) }.buttonStyle(.plain)
                        .font(.system(size: 13)).foregroundStyle(Theme.accentText(dark))
                }
            }
            if let l = model.last {
                Text(l.text).font(.system(size: 14)).lineSpacing(4).lineLimit(4).foregroundStyle(Theme.label(dark))
                    .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 96, alignment: .top)
                Text(repasteNote ?? model.lastMeta(l)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.labelSecondary(dark))
                // El mismo orden que en la Biblioteca: primero «Volver a pegar».
                HStack(spacing: 8) {
                    Button { repaste(l.text) } label: { Label(L("home.last.pasteAgain"), systemImage: "doc.on.clipboard").lineLimit(1).fixedSize() }.buttonStyle(SkyActionButtonStyle())
                    CopyFeedbackButton { app.copy(l.text) }
                }
            } else {
                Text(L("home.last.empty")).font(.system(size: 14)).lineSpacing(4)
                    .foregroundStyle(Theme.labelSecondary(dark)).frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
            }
        }
        .padding(16).skyBox()
    }

    private func repaste(_ text: String) {
        app.repaste(text) { r in
            switch r {
            case .pasted(let name): repasteNote = L("home.repaste.pasted", name)
            case .copiedOnly: repasteNote = L("home.repaste.copiedOnly")
            case .failed: repasteNote = L("home.repaste.failed"); app.copy(text)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { repasteNote = nil }
        }
    }

    // MARK: permisos

    private func permissionsRow(dark: Bool) -> some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(model.permissions) { p in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: p.granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 17))
                        .foregroundStyle(p.granted ? Theme.control(dark) : Theme.warningIcon(dark))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark)).lineLimit(1).minimumScaleFactor(0.85)
                        Text(p.granted ? p.purpose : L("home.perm.off")).font(.system(size: 12)).foregroundStyle(p.granted ? Theme.labelSecondary(dark) : Theme.warning(dark))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(p.granted ? L("home.perm.a11yOn", p.title) : L("home.perm.a11yOff", p.title))
            }
        }
    }
}

/// El cielo de Inicio (decoración, sin datos): degradado de 350 pt fundido a transparente, sol y nubes. Nublado cuando falta un permiso.
struct SkyBackdrop: View {
    let cloudy: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack(alignment: .top) {
            LinearGradient(stops: Theme.skyStops(dark, cloudy: cloudy), startPoint: .top, endPoint: .bottom)
                .frame(height: Theme.skyHeight)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.62), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            GeometryReader { g in
                ZStack {
                    Circle().fill(RadialGradient(colors: [Theme.sun(dark), .clear], center: .center, startRadius: 0, endRadius: 150))
                        .frame(width: 300, height: 300).position(x: g.size.width - 110, y: 70).opacity(cloudy ? 0.3 : 1)
                    cloud(g, x: 0.18, y: 70, w: 260, h: 70, dark: dark)
                    cloud(g, x: 0.55, y: 40, w: 220, h: 56, dark: dark)
                    cloud(g, x: 0.78, y: 130, w: 280, h: 64, dark: dark)
                    if cloudy {
                        cloud(g, x: 0.35, y: 20, w: 300, h: 80, dark: dark).transition(.opacity)
                        cloud(g, x: 0.9, y: 60, w: 240, h: 70, dark: dark).transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.9), value: cloudy)
            }
            .frame(height: Theme.skyHeight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }

    private func cloud(_ g: GeometryProxy, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, dark: Bool) -> some View {
        // Nube = mancha de luz: degradado radial aplastado a elipse (no depende de `.blur`, que `cacheDisplay` no dibuja).
        Circle().fill(RadialGradient(stops: [.init(color: Theme.cloud(dark), location: 0), .init(color: Theme.cloud(dark).opacity(0.55), location: 0.45),
                                             .init(color: .clear, location: 1)], center: .center, startRadius: 0, endRadius: w / 2))
            .frame(width: w, height: w).scaleEffect(x: 1, y: h / w).frame(width: w, height: h).position(x: g.size.width * x, y: y)
    }
}
