import SwiftUI
import AppKit
import SkyWhisperCore

/// Piezas comunes de los seis apartados. Las usan todas las vistas: cabecera, caja y buscador.

/// Cabecera de apartado (60 pt): título 16 bold, subtítulo 11,5 secundario y, a la derecha, los controles del apartado.
/// Todos los apartados usan ESTA cabecera (antes Registros llevaba la suya y su título iba 14 pt más arriba).
struct SectionHeader<Subtitle: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var subtitle: () -> Subtitle
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.colorScheme) private var scheme

    /// Subtítulo de texto: un recuento o una frase.
    init(_ title: String, subtitle text: String, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) where Subtitle == SubtitleText {
        self.title = title; self.subtitle = { SubtitleText(text: text) }; self.trailing = trailing
    }

    /// Subtítulo a medida (Registros: el punto «En vivo»).
    init(_ title: String, @ViewBuilder subtitleView: @escaping () -> Subtitle, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.title = title; self.subtitle = subtitleView; self.trailing = trailing
    }

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.label(dark)).accessibilityAddTraits(.isHeader)
                subtitle()
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.leading, Theme.Metrics.contentLeading).padding(.trailing, 22)
        .padding(.top, 14).frame(height: Theme.Metrics.headerHeight + 14)
        .accessibilityElement(children: .contain)
    }
}

struct SubtitleText: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    var body: some View { Text(text).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Theme.labelSecondary(scheme == .dark)) }
}

/// Caja de formulario o tarjeta: relleno `group`, radio 14 y borde interior de 1 pt `lineSoft`.
struct SkyBox: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).fill(Theme.group(dark)))
            .overlay(RoundedRectangle(cornerRadius: Theme.Metrics.boxRadius).strokeBorder(Theme.lineSoft(dark), lineWidth: 1))
    }
}
extension View { func skyBox() -> some View { modifier(SkyBox()) } }

/// Buscador en cápsula de 32 pt: lupa, campo y `xmark.circle.fill` para borrar. Esc borra la búsqueda (y, con el campo ya vacío, suelta el foco);
/// el apartado puede darle el foco con ⌘F (`focus` + `searchShortcut`). El ejemplo gris se dibuja con `labelSecondary` para llegar a 4,5:1.
struct SearchField: View {
    @Binding var text: String
    let prompt: String
    var width: CGFloat = 240
    /// El foco del apartado (para ⌘F); sin él, el campo lleva el suyo.
    var focus: FocusState<Bool>.Binding?
    @Environment(\.colorScheme) private var scheme
    @FocusState private var ownFocus: Bool

    var body: some View {
        let dark = scheme == .dark
        let focused = focus ?? $ownFocus
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(dark)).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.labelSecondary(dark)))
                .textFieldStyle(.plain).font(.system(size: 13)).focused(focused)
                .accessibilityLabel(prompt)
                .onExitCommand { if text.isEmpty { focused.wrappedValue = false } else { text = "" } }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.labelSecondary(dark)) }
                    .buttonStyle(.plain).accessibilityLabel(L("app.search.clear"))
            }
        }
        .padding(.horizontal, 11).frame(width: width, height: Theme.Metrics.searchHeight)
        .background(Capsule().fill(Theme.fill(dark)))
        .overlay(Capsule().strokeBorder(focused.wrappedValue ? Theme.focusRing(dark) : .clear, lineWidth: 3))
    }
}

/// El ejemplo gris de un campo vacío, dibujado aquí en `labelSecondary` (≥ 4,5:1): el del sistema da 3,23:1 y SwiftUI no deja cambiarle el color en estos campos
/// El campo se queda sin `prompt`; VoiceOver lo nombra por su `accessibilityLabel`.
struct FieldHint: ViewModifier {
    let text: String
    let isEmpty: Bool
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            if isEmpty { Text(text).font(.system(size: 13)).foregroundStyle(Theme.labelSecondary(scheme == .dark)).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

extension View {
    func fieldHint(_ text: String, isEmpty: Bool) -> some View { modifier(FieldHint(text: text, isEmpty: isEmpty)) }

    /// ⌘F lleva al buscador del apartado: un botón sin forma con el atajo, como el de ⌘Z del Diccionario.
    func searchShortcut(_ focus: FocusState<Bool>.Binding) -> some View {
        background {
            Button(L("common.search")) { focus.wrappedValue = true }.keyboardShortcut("f", modifiers: .command)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }
}

/// Fondo de vidrio de la barra lateral (material del sistema). Mezcla con lo que hay DETRÁS DENTRO de la ventana (el cielo de Inicio): es un
/// panel flotante, no una columna que pida el escritorio.
struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = .sidebar; v.blendingMode = .withinWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
