import SwiftUI
import AppKit
import SkyWhisperCore

/// La ventana principal: barra lateral de seis apartados, flotante, y el apartado elegido a la derecha.
struct MainWindowView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        WindowFrame(app: app) { detail }
            .frame(minWidth: Theme.Metrics.windowMin.width, minHeight: Theme.Metrics.windowMin.height)
    }

    @ViewBuilder private var detail: some View {
        switch app.selection {
        case .home: HomeView(app: app)
        case .library: LibraryView(app: app)
        case .dictionary: DictionaryView(app: app)
        case .style: StyleView(app: app)
        case .settings: PreferencesView(app: app)
        case .logs: LogView(app: app)
        }
    }
}

/// El armazón: el apartado ocupa la ventana (desde x = 212) y la barra lateral flota encima como un panel de vidrio, a 8 pt de los bordes, con
/// el semáforo dentro. El cielo de Inicio pasa por detrás del panel. Marco propio y no `NavigationSplitView`: con él, Inicio dejaba la
/// ventana real en blanco (16-dic, barra lateral incluida) y añadía un botón de plegar que el diseño no tiene.
struct WindowFrame<Detail: View>: View {
    @ObservedObject var app: AppModel
    @ViewBuilder var detail: () -> Detail
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            Theme.windowBackground(scheme == .dark)
            detail().frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, Theme.Metrics.contentLeft)
                .overlay(alignment: .bottom) { NoticeBanner(app: app).padding(.leading, Theme.Metrics.contentLeft) }
            SidebarView(app: app).frame(width: Theme.Metrics.sidebarPanelWidth)
                .padding(EdgeInsets(top: Theme.Metrics.sidebarInset, leading: Theme.Metrics.sidebarInset, bottom: Theme.Metrics.sidebarInset, trailing: 0))
        }
        .ignoresSafeArea(.container, edges: .top)
    }
}

/// Avisos de datos: lo que no se pudo guardar, lo que se recuperó, lo que espera. Abajo, sobre cualquier apartado, hasta que el usuario los cierra
/// o la causa desaparece. Nunca llevan el contenido de un dictado ni del diccionario.
struct NoticeBanner: View {
    @ObservedObject var app: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 8) {
            ForEach(app.notices) { n in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: n.level == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.system(size: 14)).foregroundStyle(Theme.warningIcon(dark))
                    Text(n.message).font(.system(size: 12.5)).foregroundStyle(Theme.label(dark))
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button(L("app.notice.dismiss")) { app.dismissNotice(n.key) }.buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accentText(dark))
                        .accessibilityLabel(L("app.notice.hide"))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).fill(Theme.warningFill(dark)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).strokeBorder(Theme.lineSoft(dark), lineWidth: 1))
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, Theme.Metrics.contentLeading).padding(.bottom, app.notices.isEmpty ? 0 : 14)
    }
}

/// Barra lateral: dos grupos (Inicio… Estilo | Ajustes, Registros) y, al pie, el icono, el nombre y el estado (lleva a Inicio).
struct SidebarView: View {
    @ObservedObject var app: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: Theme.Metrics.sidebarRadius, style: .continuous)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(AppSection.groups.enumerated()), id: \.offset) { _, group in
                        VStack(spacing: 2) { ForEach(group) { row($0, dark: dark) } }
                    }
                }
                // 31 de arriba: deja el semáforo (que ahora queda dentro del panel) y la primera fila donde estaba (centro en y = 55).
                .padding(.horizontal, 10).padding(.top, 31)
            }
            footer(dark: dark)
        }
        // Panel de vidrio con el tinte celeste del diseño: sin el tinte sale gris y deja de ser «Cielo».
        .background(LinearGradient(colors: Theme.sidebarTint(dark), startPoint: .top, endPoint: .bottom))
        .background(SidebarMaterial())
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.lineSoft(dark), lineWidth: 1))
    }

    private func row(_ s: AppSection, dark: Bool) -> some View {
        let on = app.selection == s
        return Button { app.selection = s } label: {
            HStack(spacing: 10) {
                Image(systemName: s.symbol).font(.system(size: 16)).frame(width: 22)
                    .foregroundStyle(on ? Theme.selectionIcon(dark) : Theme.accentText(dark))
                Text(s.title).font(.system(size: 13, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? Theme.selectionText(dark) : Theme.label(dark))
                Spacer(minLength: 0)
                if s == .home && app.hasMissingPermission {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 13)).foregroundStyle(Theme.warningIcon(dark))
                        .accessibilityLabel(L("app.sidebar.missingPermission"))
                }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? (dark ? Theme.selection(dark) : Color.white.opacity(0.86)) : .clear)
                .shadow(color: on && !dark ? .black.opacity(0.10) : .clear, radius: 2, y: 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(s.title).accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }

    private func footer(dark: Bool) -> some View {
        Button { app.selection = .home } label: {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("SkyWhisper").font(Theme.brandFont(size: 14)).foregroundStyle(Theme.navy(dark))
                    Text(app.sidebarStateText).font(.system(size: 11.5))
                        .foregroundStyle(app.needsAttention || !app.notices.isEmpty ? Theme.warning(dark) : Theme.labelSecondary(dark))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(L("app.sidebar.a11y", app.sidebarStateText))
    }
}

/// Contenedor de la ventana: cerrar no cierra la app; el Dock y «Abrir SkyWhisper» la reabren.
final class MainWindowController: NSObject {
    let app: AppModel
    private let window: NSWindow
    private var timer: Timer?

    init(app: AppModel) {
        self.app = app
        let host = NSHostingView(rootView: MainWindowView(app: app))
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Theme.Metrics.windowSize),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "SkyWhisper"
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.contentView = host
        window.contentMinSize = Theme.Metrics.windowMin
        window.isReleasedWhenClosed = false
        window.setContentSize(Theme.Metrics.windowSize)
        window.center()
        super.init()
    }

    var isVisible: Bool { window.isVisible }
    var windowNumber: Int { window.windowNumber }
    var frame: NSRect { window.frame }
    var contentView: NSView? { window.contentView }

    /// Abre (o trae) la ventana, en un apartado si se indica. Solo la llaman acciones del usuario (Dock, menú), nunca una prueba.
    func show(_ section: AppSection? = nil) {
        if let section { app.selection = section }
        app.refreshPermissions()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.window.isVisible else { return }
            self.app.refreshPermissions()
        }
    }
}
