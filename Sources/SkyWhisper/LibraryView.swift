import SwiftUI
import SkyWhisperCore

/// Biblioteca: tus dictados por día, con búsqueda y fechas, y el dictado elegido a la derecha.
struct LibraryView: View {
    @ObservedObject var app: AppModel
    @ObservedObject private var model: LibraryModel
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""
    @State private var pending: DispatchWorkItem?
    @State private var audio: AudioPlayerModel?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool

    init(app: AppModel) { self.app = app; self.model = app.library }

    private var dark: Bool { scheme == .dark }

    var body: some View {
        VStack(spacing: 0) {
            SectionHeader(L("section.library"), subtitle: model.loaded ? model.subtitle : "") {
                HStack(spacing: 10) { LibraryDateMenu(model: model); SearchField(text: $search, prompt: L("library.search.prompt"), width: 250, focus: $searchFocused) }
            }
            if !model.loaded { Spacer() }
            else if model.overall == 0 { LibraryEmptyState(hotkey: app.hotkeyName) }
            else if model.matching == 0 { LibraryNoResults(model: model) { search = "" } }
            else { HStack(spacing: 0) { list; Rectangle().fill(Theme.lineSoft(dark)).frame(width: 1); detail } }
        }
        .searchShortcut($searchFocused)
        .onAppear {
            if let id = app.revealRequest { app.revealRequest = nil; search = ""; model.reveal(id: id) }
            else { model.reload() }
        }
        .onChange(of: app.revealRequest) { _, id in
            guard let id else { return }
            app.revealRequest = nil; search = ""; model.reveal(id: id)
        }
        .onChange(of: app.historyRevision) { _, _ in if model.loaded { model.reload() } }
        .onChange(of: search) { _, text in
            pending?.cancel()
            let work = DispatchWorkItem { model.setQuery(text) }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (text.isEmpty ? 0 : 0.2), execute: work)
        }
        .onChange(of: model.days) { _, days in
            if model.selectedId == nil, let first = days.first?.rows.first { model.selectedId = first.id }
        }
        .task(id: model.selectedId) { rebuildAudio() }
        .onDisappear { audio?.stop() }
    }

    // MARK: lista

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(model.days) { day in
                        Section {
                            ForEach(day.rows, id: \.id) { r in
                                LibraryRow(row: r, query: model.query, selected: r.id == model.selectedId, format: model.format, app: app)
                                    .id(r.id)
                                    .onTapGesture { model.selectedId = r.id; listFocused = true }
                                    .onAppear { if r.id == model.flatRows.last?.id { model.loadMore() } }
                            }
                        } header: { dayHeader(day) }
                    }
                    if model.hasMore { ProgressView().controlSize(.small).frame(height: 40).frame(maxWidth: .infinity) }
                }
            }
            .onChange(of: model.selectedId) { _, id in if let id { withAnimation(.none) { proxy.scrollTo(id) } } }
        }
        .frame(width: Theme.Metrics.libraryListWidth)
        .focusable().focused($listFocused).focusEffectDisabled()
        .onKeyPress(.upArrow) { model.moveSelection(-1); return .handled }
        .onKeyPress(.downArrow) { model.moveSelection(1); return .handled }
        .onKeyPress(.home) { model.selectFirst(); return .handled }
        .onKeyPress(.end) { model.selectLast(); return .handled }
        .onKeyPress(.space) { audio?.toggle(); return audio == nil ? .ignored : .handled }
        .accessibilityLabel(L("library.list.a11y"))
    }

    private func dayHeader(_ day: LibraryDay) -> some View {
        HStack {
            Text(day.title).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.label(dark))
            Spacer()
            Text(model.format.count(day.count)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.labelSecondary(dark))
        }
        .padding(.horizontal, 22).frame(height: Theme.Metrics.libraryDayHeader)
        .background(Theme.windowBackground(dark))
        .accessibilityElement(children: .combine)
    }

    // MARK: detalle

    @ViewBuilder private var detail: some View {
        if let row = model.selected {
            LibraryDetail(row: row, app: app, format: model.format, audio: audio).id(row.id)
        } else {
            Text(L("library.pick")).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func rebuildAudio() {
        audio?.stop()
        guard let r = model.selected, let rel = r.audioPath else { audio = nil; return }
        let url = app.paths.root.appendingPathComponent(rel)
        audio = FileManager.default.fileExists(atPath: url.path) ? AudioPlayerModel(url: url, fallbackSeconds: Double(r.durationMs) / 1000) : nil
    }
}

/// Menú de fechas: cada opción con su recuento (con la búsqueda puesta); con una fecha elegida, el botón se tiñe de `selection`.
struct LibraryDateMenu: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.colorScheme) private var scheme

    private func label(_ r: LibraryDateRange) -> String {
        guard let n = model.rangeCounts[r], r != .any else { return r.title }
        return "\(r.title)  (\(model.format.count(n)))"
    }

    var body: some View {
        let dark = scheme == .dark
        Menu {
            ForEach([LibraryDateRange.any, .today, .yesterday, .last7, .last30], id: \.self) { r in option(r) }
            if !model.monthOptions.isEmpty { Divider() }
            ForEach(model.monthOptions, id: \.self) { r in option(r) }
        } label: {
            HStack(spacing: 6) {
                Text(model.range.title).font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(model.range == .any ? Theme.label(dark) : Theme.selectionText(dark))
            .padding(.horizontal, 12).frame(height: Theme.Metrics.buttonHeight)
            .background(Capsule().fill(model.range == .any ? Theme.fill(dark) : Theme.selection(dark)))
            // El nombre va en el contenido del menú y no en el menú entero: puesto fuera, VoiceOver lo anunciaba dos veces.
            .accessibilityElement(children: .ignore).accessibilityLabel(L("library.dates.a11y", model.range.title))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    private func option(_ r: LibraryDateRange) -> some View {
        Button { model.setRange(r) } label: {
            if model.range == r { Label(label(r), systemImage: "checkmark") } else { Text(label(r)) }
        }
    }
}

/// Estado vacío: todavía no hay dictados.
struct LibraryEmptyState: View {
    let hotkey: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 14) {
            MiniBolt(height: 112, colors: Theme.miniBoltStops(dark))
            Text(L("library.empty.title")).font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.label(dark))
            Text(L("library.empty.body", hotkey))
                .font(.system(size: 14)).lineSpacing(3).multilineTextAlignment(.center).foregroundStyle(Theme.labelSecondary(dark)).frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
    }
}

/// Estado «sin resultados»: «Nada con «término»» y el botón para quitar la búsqueda y las fechas.
struct LibraryNoResults: View {
    @ObservedObject var model: LibraryModel
    let clear: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        let q = model.query.trimmingCharacters(in: .whitespaces)
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 30)).foregroundStyle(Theme.accentText(dark))
            Text(q.isEmpty ? L("library.noresults.dates") : L("library.noresults.query", q)).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.label(dark))
            Text(L("library.noresults.hint")).font(.system(size: 14)).foregroundStyle(Theme.labelSecondary(dark))
            Button { clear(); model.clearFilters() } label: { Text(L("library.noresults.clear")).font(.system(size: 13, weight: .medium)).padding(.horizontal, 16).frame(height: Theme.Metrics.bigButtonHeight) }
                .buttonStyle(.plain).background(Capsule().fill(Theme.fill(dark)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, 40)
    }
}
