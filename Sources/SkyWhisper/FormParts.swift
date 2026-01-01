import SwiftUI
import AppKit
import SkyWhisperCore

// Piezas de formulario de los apartados de W2 (Inicio, Diccionario, Estilo, Ajustes, Registros).

/// Botón de la ventana: normal (26 de alto, radio 7) o principal (`accent`, texto blanco); `large` = cápsula de 32.
struct SkyActionButtonStyle: ButtonStyle {
    enum Kind { case normal, primary }
    var kind: Kind = .normal
    var large = false

    func makeBody(configuration: Configuration) -> some View { ButtonBody(configuration: configuration, kind: kind, large: large) }

    private struct ButtonBody: View {
        let configuration: Configuration
        let kind: Kind
        let large: Bool
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        var body: some View {
            let dark = scheme == .dark
            let h = large ? Theme.Metrics.bigButtonHeight : Theme.Metrics.buttonHeight
            let shape = RoundedRectangle(cornerRadius: large ? h / 2 : Theme.Metrics.buttonRadius, style: .continuous)
            let bg: Color = kind == .primary ? ((hovering || configuration.isPressed) ? Theme.accentPressed(dark) : Theme.accent(dark))
                                             : ((hovering || configuration.isPressed) ? Theme.fillStrong(dark) : Theme.fill(dark))
            configuration.label
                .font(.system(size: 13, weight: kind == .primary ? .semibold : .medium))
                .foregroundStyle(kind == .primary ? Color.white : Theme.label(dark))
                .padding(.horizontal, large ? 16 : 11).frame(height: h)
                .background(shape.fill(bg))
                .opacity(enabled ? 1 : 0.45)
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}

/// Fila de una caja de formulario: título 13, ayuda 12 en secundario y, a la derecha, el control. 48 de alto mínimo.
struct FormRow<Control: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var control: () -> Control
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                if let subtitle {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 14))
        .frame(minHeight: Theme.Metrics.boxRowMin)
    }
}

/// Separador de una caja de formulario (empieza en x = 16).
struct BoxDivider: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View { Rectangle().fill(Theme.line(scheme == .dark)).frame(height: 1).padding(.leading, 16) }
}

/// Botón «Copiar» que confirma en el propio botón («✓ Copiado», 1,4 s).
struct CopyFeedbackButton: View {
    let title: String
    var symbol = "doc.on.doc"
    let action: () -> Void
    @State private var done = false

    init(_ title: String = L("common.copy"), symbol: String = "doc.on.doc", action: @escaping () -> Void) {
        self.title = title; self.symbol = symbol; self.action = action
    }

    var body: some View {
        Button {
            action(); done = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { done = false }
        } label: {
            Label(done ? L("common.copied") : title, systemImage: done ? "checkmark" : symbol).labelStyle(.titleAndIcon)
        }
        .buttonStyle(SkyActionButtonStyle())
        .accessibilityLabel(done ? L("common.copied") : title)
    }
}

/// Franja «Borraste «X». Deshacer» al pie del contenido.
struct UndoStrip: View {
    let message: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(message).font(.system(size: 13)).foregroundStyle(Color.white)
            Button(L("common.undo"), action: undo).buttonStyle(.plain).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.accentText(true)).keyboardShortcut("z", modifiers: .command)
        }
        .padding(.horizontal, 16).frame(height: 38)
        .background(Capsule().fill(Color.black.opacity(0.84)))
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
        .accessibilityElement(children: .combine)
    }
}

/// Cuadro de texto en cápsula o caja con el relleno `field` y foco de 3 pt.
struct FieldBox: ViewModifier {
    var radius: CGFloat = 8
    var focused = false
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(Theme.field(dark)))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line(dark), lineWidth: 1))
            .overlay(RoundedRectangle(cornerRadius: radius + 2).strokeBorder(focused ? Theme.focusRing(dark) : .clear, lineWidth: 3).padding(-1))
    }
}

/// Disposición en flujo (las fichas del Diccionario): reparte por filas y salta de línea cuando no caben.
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Ancho no fijado (o infinito, como al medir dentro de un ScrollView): el ideal es el de la ficha más ancha, igual que un texto que
        // se parte en líneas. Pedir «todo en una fila» (miles de puntos) ensancharía el contenedor entero y lo sacaría de la ventana.
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let w = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? widest
        return CGSize(width: w, height: arrange(width: w, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(width: bounds.width, subviews: subviews)
        for (i, f) in r.frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0, x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return (frames, frames.isEmpty ? 0 : y + rowH)
    }
}

/// Estado vacío o sin resultados: símbolo, título y texto.
struct EmptyNote: View {
    let symbol: String
    let title: String
    let text: String
    var small = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(Theme.accentText(dark))
            Text(title).font(.system(size: small ? 16 : 19, weight: .bold)).foregroundStyle(Theme.label(dark))
            Text(text).font(.system(size: 14)).foregroundStyle(Theme.labelSecondary(dark)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36)
        .accessibilityElement(children: .combine)
    }
}
