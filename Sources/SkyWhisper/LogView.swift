import SwiftUI
import SkyWhisperCore

/// Registros en vivo: lee `logs/skywhisper.log` cada segundo, filtra por parte y por errores, y copia lo que se ve.
/// Aquí nunca aparece lo que se dicta: el archivo solo guarda horas, tiempos y códigos.
///
/// Una `Table` sería lo natural, pero `Table` de macOS no puede seguir el final de la lista por código, y «si estás abajo,
/// sigue el final» es parte del apartado. Son cuatro columnas con la cabecera fija y filas de 25, como la maqueta.
struct LogView: View {
    @ObservedObject var app: AppModel
    @StateObject private var model: LogModel
    @Environment(\.colorScheme) private var scheme
    @State private var atBottom = true
    @State private var pulse = false
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private static let timeW: CGFloat = 98, partW: CGFloat = 104, dataW: CGFloat = 130

    init(app: AppModel) {
        self.app = app
        _model = StateObject(wrappedValue: LogModel(directory: app.paths.logs))
    }

    /// Para las capturas sin pantalla: un modelo ya armado.
    init(app: AppModel, model: LogModel) { self.app = app; _model = StateObject(wrappedValue: model) }

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            header(dark: dark)
            filters(dark: dark)
            Rectangle().fill(Theme.line(dark)).frame(height: 1)
            columnHeader(dark: dark)
            list(dark: dark)
            Rectangle().fill(Theme.line(dark)).frame(height: 1)
            Text(L("logs.footer"))
                .font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                .padding(.horizontal, Theme.Metrics.contentLeading).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .searchShortcut($searchFocused)
        .onReceive(tick) { _ in model.poll() }
        .onAppear {
            model.loadAll()
            // «Reducir movimiento»: con él el punto de «En vivo» no late; queda fijo.
            if !reduceMotion { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }

    /// La cabecera de siempre (`SectionHeader`), con el punto «En vivo» como subtítulo.
    private func header(dark: Bool) -> some View {
        SectionHeader(L("section.logs"), subtitleView: {
            HStack(spacing: 6) {
                Circle().fill(Theme.control(dark)).frame(width: 7, height: 7).opacity(pulse && !reduceMotion ? 0.35 : 1).accessibilityHidden(true)
                Text(L("logs.live")).font(.system(size: 11.5)).foregroundStyle(Theme.labelSecondary(dark))
            }
        }) {
            SearchField(text: $model.search, prompt: L("common.search"), width: 210, focus: $searchFocused)
        }
    }

    // MARK: filtros

    private func filters(dark: Bool) -> some View {
        HStack(spacing: 10) {
            Picker(L("logs.part"), selection: $model.selectedPart) {
                Text(L("logs.allParts")).tag(String?.none)
                Divider()
                ForEach(model.partCounts, id: \.category) { Text("\($0.title)  (\(Spanish.group($0.count)))").tag(Optional($0.category)) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            Picker(L("logs.show"), selection: $model.onlyErrors) {
                Text(L("logs.all")).tag(false); Text(L("logs.onlyErrors")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 190)
            Spacer(minLength: 8)
            Text(model.countText).font(.system(size: 12)).monospacedDigit().foregroundStyle(Theme.labelSecondary(dark))
            CopyFeedbackButton(L("logs.copyVisible")) {
                let b = NSPasteboard.general; b.clearContents(); b.setString(model.visibleText, forType: .string)
            }
        }
        .padding(.horizontal, Theme.Metrics.contentLeading).padding(.vertical, 10)
    }

    private func columnHeader(dark: Bool) -> some View {
        HStack(spacing: 0) {
            Text(L("logs.col.time")).frame(width: Self.timeW, alignment: .leading)
            Text(L("logs.part")).frame(width: Self.partW, alignment: .leading)
            Text(L("logs.col.what")).frame(maxWidth: .infinity, alignment: .leading)
            Text(L("logs.col.data")).frame(width: Self.dataW, alignment: .leading)
        }
        .font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
        .padding(.horizontal, Theme.Metrics.contentLeading).frame(height: 28)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: lista

    @ViewBuilder private func list(dark: Bool) -> some View {
        if let empty = model.emptyState {
            ScrollView { emptyNote(empty) }
        } else {
            let rows = model.visible
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { e in
                            row(e, dark: dark)
                                .id(e.id)
                                .onAppear { if e.id == rows.last?.id { atBottom = true } }
                                .onDisappear { if e.id == rows.last?.id { atBottom = false } }
                        }
                    }
                    .padding(.horizontal, Theme.Metrics.contentLeading)
                }
                .onAppear { if let l = rows.last { proxy.scrollTo(l.id, anchor: .bottom) } }
                .onChange(of: rows.last?.id) { _, id in
                    // Sigue el final solo si ya estabas abajo: si subiste a leer, las líneas nuevas no te mueven.
                    if atBottom, let id { proxy.scrollTo(id, anchor: .bottom) }
                }
                .onChange(of: model.selectedPart) { _, _ in if let l = model.visible.last { proxy.scrollTo(l.id, anchor: .bottom) } }
                .onChange(of: model.onlyErrors) { _, _ in if let l = model.visible.last { proxy.scrollTo(l.id, anchor: .bottom) } }
                .onChange(of: model.search) { _, _ in if let l = model.visible.last { atBottom = true; proxy.scrollTo(l.id, anchor: .bottom) } }
            }
            // Al elegir una parte con pocas líneas, el `LazyVStack` no creaba las filas y la tabla quedaba vacía con «9 líneas» arriba.
            // Cada filtro es una lista nueva (se rehace entera), como al abrir el apartado.
            .id("\(model.selectedPart ?? "todas")-\(model.onlyErrors)")
        }
    }

    private func row(_ e: LogEntry, dark: Bool) -> some View {
        HStack(spacing: 0) {
            Text(model.timeText(e)).font(.system(size: 11.5, design: .monospaced)).frame(width: Self.timeW, alignment: .leading)
            Text(e.part).font(.system(size: 13)).lineLimit(1).frame(width: Self.partW, alignment: .leading)
            // La frase manda en el ancho (prioridad de layout) y, si no cabe, baja a la línea siguiente (hasta tres); con el puntero encima se ve entera.
            // Lo que se corta, si hace falta, son los datos técnicos de la derecha (que ya tienen su ayuda emergente).
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if e.isError { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)) }
                Text(e.message).font(.system(size: 13, weight: e.isError ? .semibold : .regular)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .help(model.messageHelp(e))
            }
            .foregroundStyle(e.isError ? Theme.errorText(dark) : Theme.label(dark)).frame(maxWidth: .infinity, alignment: .leading).layoutPriority(2)
            .padding(.trailing, 8)
            Text(e.fields).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                .frame(width: Self.dataW, alignment: .leading).help(e.fields)
        }
        .foregroundStyle(e.isError ? Theme.errorText(dark) : Theme.label(dark))
        .frame(minHeight: 25).padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(e.isError ? L("logs.a11y.rowError", model.timeText(e), e.part, e.message, e.fields) : "\(model.timeText(e)), \(e.part), \(e.message). \(e.fields)")
    }

    @ViewBuilder private func emptyNote(_ s: LogModel.EmptyState) -> some View {
        switch s {
        case .noLogs: EmptyNote(symbol: "list.bullet.rectangle", title: L("logs.empty.noLogs.title"), text: L("logs.empty.noLogs.text"))
        case .noErrors: EmptyNote(symbol: "checkmark.circle", title: L("logs.empty.noErrors.title"), text: L("logs.empty.noErrors.text"))
        case .noMatches: EmptyNote(symbol: "magnifyingglass", title: L("logs.empty.noMatches.title"), text: L("logs.empty.noMatches.text"))
        }
    }
}
