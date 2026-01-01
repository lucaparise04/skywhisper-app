import SwiftUI
import SkyWhisperCore

/// Filas de privacidad de Ajustes (F3b · 5.5).
struct PrivacyBox: View {
    @StateObject var model: PrivacyModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            FormRow(title: PrivacyTexts.privateTitle, subtitle: PrivacyTexts.privateHelp) {
                Toggle(PrivacyTexts.privateTitle, isOn: Binding(get: { model.privateMode }, set: { model.setPrivateMode($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.switchOn(dark))
            }
            Rectangle().fill(Theme.line(dark)).frame(height: 1).padding(.leading, 16)
            FormRow(title: PrivacyTexts.contextTitle, subtitle: PrivacyTexts.contextHelp) {
                Toggle(PrivacyTexts.contextTitle, isOn: Binding(get: { model.readContext }, set: { model.setReadContext($0) }))
                    .toggleStyle(.switch).labelsHidden().tint(Theme.switchOn(dark))
            }
        }
        .skyBox()
        .onAppear { model.reload() }
    }
}

/// «Estilo por tipo de app» (F3b · 5.9): una fila por categoría con su instrucción.
struct CategoryStylesBox: View {
    @StateObject var model: CategoryStyleModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 8) {
            Text(CategoryStyleTexts.heading).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.label(dark))
                .padding(.leading, 16).padding(.top, 4).accessibilityAddTraits(.isHeader)
            Text(CategoryStyleTexts.intro).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                .padding(.leading, 16).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(StyleCategory.allCases.enumerated()), id: \.element) { i, c in
                    if i > 0 { Rectangle().fill(Theme.line(dark)).frame(height: 1) }
                    row(c, dark: dark)
                }
            }
            .skyBox()
            if model.saveFailed {
                Text(L("common.saveFailedChange")).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)).padding(.leading, 16)
            }
        }
        .onDisappear { model.flush() }
    }

    private func row(_ c: StyleCategory, dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(CategoryStyleTexts.title(c)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark))
                Text(CategoryStyleTexts.apps(c)).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark)).lineLimit(1)
                Spacer(minLength: 8)
                Text(model.isCustom(c) ? CategoryStyleTexts.customHelp : CategoryStyleTexts.emptyHelp)
                    .font(.system(size: 12)).foregroundStyle(model.isCustom(c) ? Theme.accentText(dark) : Theme.labelSecondary(dark))
            }
            TextEditor(text: Binding(get: { model.text(c) }, set: { model.edit(c, $0) }))
                .font(.system(size: 13)).scrollContentBackground(.hidden).frame(height: 62)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.field(dark)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line(dark), lineWidth: 1))
                .accessibilityLabel("\(CategoryStyleTexts.heading): \(CategoryStyleTexts.title(c))")
            HStack(spacing: 8) {
                Text(CategoryStyleTexts.endingTitle).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
                Picker(CategoryStyleTexts.endingTitle, selection: Binding(get: { model.ending(c) }, set: { model.setEnding(c, $0) })) {
                    ForEach(StyleEnding.allCases) { Text(CategoryStyleTexts.endingName($0)).tag($0) }
                }
                .pickerStyle(.menu).labelsHidden().fixedSize()
                Spacer(minLength: 8)
                Button(CategoryStyleTexts.exampleButton) { model.fillExample(c) }.buttonStyle(SkyActionButtonStyle())
                if model.isCustom(c) { Button(CategoryStyleTexts.useGeneral) { model.clear(c) }.buttonStyle(SkyActionButtonStyle()) }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 12, trailing: 14))
    }
}
