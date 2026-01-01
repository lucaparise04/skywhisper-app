import SwiftUI
import SkyWhisperCore

/// F2 «Mis idiomas» (Estilo): los idiomas entre los que SkyWhisper decide el de cada dictado, y el de cada trozo si cambias a media frase.
/// De fábrica, español, italiano e inglés; se quita uno con la «×» (siempre queda al menos uno) y se añade otro de la lista.
struct MyLanguagesBox: View {
    @ObservedObject var model: StyleModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L("f2.mylang.title")).font(.system(size: 13)).foregroundStyle(Theme.label(dark))
                Text(verbatim: L("f2.mylang.subtitle")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                ForEach(model.myLanguages, id: \.self) { code in chip(code, dark: dark) }
                addMenu
                Spacer(minLength: 0)
            }
            if model.myLanguages.count == 1 {
                Text(verbatim: L("f2.mylang.last")).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
            }
        }
        .padding(EdgeInsets(top: 11, leading: 16, bottom: 12, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .skyBox()
    }

    private func chip(_ code: String, dark: Bool) -> some View {
        let name = StyleModel.languageDisplayName(code)
        return HStack(spacing: 6) {
            Text(verbatim: name).font(.system(size: 13))
            if model.myLanguages.count > 1 {
                Button { model.removeLanguage(code) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).help(L("f2.mylang.remove", name)).accessibilityLabel(Text(verbatim: L("f2.mylang.remove", name)))
            }
        }
        .foregroundStyle(Theme.label(dark)).padding(.horizontal, 10).frame(height: 26)
        .background(Capsule().fill(Theme.fill(dark)))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var addMenu: some View {
        if !model.addableLanguages.isEmpty {
            Menu {
                ForEach(model.addableLanguages, id: \.self) { code in
                    Button(StyleModel.languageDisplayName(code)) { model.addLanguage(code) }
                }
            } label: { Text(verbatim: L("f2.mylang.add")) }
            .menuStyle(.borderlessButton).fixedSize()
        }
    }
}
