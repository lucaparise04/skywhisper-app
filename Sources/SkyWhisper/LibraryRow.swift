import SwiftUI
import SkyWhisperCore

/// Resalta en `text` las palabras de la búsqueda (sin distinguir mayúsculas ni acentos). Solo principios de palabra: la búsqueda es por prefijo, así que
/// «mar» marca «Marta» y no el «mar» de «primaria».
enum SearchHighlight {
    static func attributed(_ text: String, query: String, dark: Bool) -> AttributedString {
        var out = AttributedString(text)
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map { $0.replacingOccurrences(of: "\"", with: "") }.filter { !$0.isEmpty }
        for t in terms {
            var from = text.startIndex
            while from < text.endIndex, let r = text.range(of: t, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                if startsWord(at: r.lowerBound, in: text),
                   let a = AttributedString.Index(r.lowerBound, within: out), let b = AttributedString.Index(r.upperBound, within: out) {
                    out[a..<b].backgroundColor = Theme.searchMark(dark)
                    from = r.upperBound
                } else { from = text.index(after: r.lowerBound) }
            }
        }
        return out
    }

    /// ¿Empieza una palabra en `i`? (el carácter de antes no es letra ni cifra)
    static func startsWord(at i: String.Index, in text: String) -> Bool {
        guard i > text.startIndex else { return true }
        let prev = text[text.index(before: i)]
        return !(prev.isLetter || prev.isNumber)
    }
}

/// Una fila de la lista (58 pt): el texto final en dos líneas, la hora a la derecha y, debajo, una marca si hace falta.
/// Con el ratón encima, «Copiar» ocupa el sitio de la hora.
struct LibraryRow: View {
    let row: RecordingRow
    let query: String
    let selected: Bool
    let format: LibraryFormat
    let app: AppModel
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    @State private var copied = false

    var body: some View {
        let dark = scheme == .dark
        HStack(alignment: .top, spacing: 10) {
            Text(SearchHighlight.attributed(shownText, query: query, dark: dark))
                .font(.system(size: 13)).lineSpacing(2).lineLimit(2)
                .foregroundStyle(selected ? Theme.selectionText(dark) : Theme.label(dark))
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                if hover && !row.awaitsTranscription && !row.wasSilent { copyButton(dark) }
                else {
                    HStack(spacing: 6) {
                        Text(verbatim: LibraryFormat.languageTag(row.language)).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                            .accessibilityLabel(Text(verbatim: L("f2.lib.language", LibraryFormat.languageTag(row.language))))
                        Text(format.time(row.createdAt)).font(.system(size: 11.5)).monospacedDigit()
                    }
                    .foregroundStyle(selected ? Theme.selectionText(dark) : Theme.labelSecondary(dark))
                }
                mark(dark)
            }
            .frame(minWidth: 44, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(height: Theme.Metrics.libraryRowHeight, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Theme.selection(dark) : .clear).padding(.horizontal, 8))
        .overlay(alignment: .bottom) {
            if !selected { Rectangle().fill(Theme.lineSoft(dark)).frame(height: 1).padding(.horizontal, 22) }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    /// Un dictado sin texto no enseña una fila vacía: dice qué le pasó y qué se puede hacer.
    private var shownText: String {
        if row.awaitsTranscription { return L("library.row.pending") }
        if row.wasSilent { return L("library.row.silent") }
        return AppModel.finalText(row)
    }

    private func copyButton(_ dark: Bool) -> some View {
        Button {
            app.copy(AppModel.finalText(row)); copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
        } label: {
            Label(copied ? L("common.copied") : L("common.copy"), systemImage: copied ? "checkmark" : "doc.on.doc").labelStyle(.iconOnly)
                .font(.system(size: 12)).frame(width: 26, height: 22)
                .foregroundStyle(Theme.accentText(dark)).background(RoundedRectangle(cornerRadius: 6).fill(Theme.fill(dark)))
        }
        .buttonStyle(.plain).help(copied ? L("common.copied") : L("common.copy"))
        .accessibilityLabel(L("library.row.copyThis"))
    }

    @ViewBuilder private func mark(_ dark: Bool) -> some View {
        if row.awaitsTranscription {
            Label(L("library.row.retry"), systemImage: "arrow.clockwise").labelStyle(.titleAndIcon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Theme.selectionText(dark) : Theme.warning(dark))
                .help(L("library.row.pending.help")).accessibilityLabel(L("library.row.pending.a11y"))
        } else if row.pasteOutcome == "secure_input" {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.warningIcon(dark))
                .help(L("library.row.secure")).accessibilityLabel(L("library.row.secure"))
        } else if row.pasteOutcome == "clipboard_too_large" {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Theme.warningIcon(dark))
                .help(L("library.row.clip.help")).accessibilityLabel(L("library.row.clip.a11y"))
        } else if row.source == "recovered" {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark))
                .help(L("library.row.recovered.help")).accessibilityLabel(L("library.row.recovered.a11y"))
        }
    }
}
