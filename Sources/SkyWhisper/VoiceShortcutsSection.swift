import SwiftUI
import SkyWhisperCore

/// La sección «Atajos de voz» del Diccionario (5.3): lo que dices y el texto que sale. Añadir arriba, editar en su sitio, borrar con deshacer.
struct VoiceShortcutsSection: View {
    @ObservedObject var model: VoiceShortcutsModel
    @Environment(\.colorScheme) private var scheme
    private enum Field: Hashable { case trigger, expansion, editTrigger, editExpansion }
    @FocusState private var focus: Field?
    @State private var trigger = ""
    @State private var expansion = ""
    @State private var error: VoiceShortcutsModel.Failure?
    @State private var editing: String?
    @State private var editTrigger = ""
    @State private var editExpansion = ""

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 14) {
            addBox(dark: dark)
            if model.shortcuts.isEmpty {
                EmptyNote(symbol: "text.bubble", title: VoiceShortcutsText.emptyTitle, text: VoiceShortcutsText.emptyText)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.shortcuts.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Rectangle().fill(Theme.lineSoft(dark)).frame(height: 1) }
                        if editing == s.id { editRow(s, dark: dark) } else { row(s, dark: dark) }
                    }
                }
            }
            if let d = model.lastDeleted {
                UndoStrip(message: VoiceShortcutsModel.deletedMessage(d.shortcut)) { error = model.undoDelete() }
            }
        }
    }

    private func addBox(dark: Bool) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                label(VoiceShortcutsText.triggerLabel, error: error == .emptyTrigger || isDuplicate ? error?.message : nil, dark: dark)
                TextField("", text: $trigger).textFieldStyle(.plain).font(.system(size: 13)).focused($focus, equals: .trigger)
                    .accessibilityLabel(VoiceShortcutsText.triggerLabel).fieldHint(VoiceShortcutsText.triggerHint, isEmpty: trigger.isEmpty)
                    .padding(.horizontal, 10).frame(width: 230, height: 30).modifier(FieldBox(focused: focus == .trigger))
                    .onSubmit(add).onChange(of: trigger) { _, _ in error = nil }
            }
            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark)).frame(height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                label(VoiceShortcutsText.expansionLabel, error: error == .emptyExpansion || error == .saveFailed ? error?.message : nil, dark: dark)
                TextField("", text: $expansion).textFieldStyle(.plain).font(.system(size: 13)).focused($focus, equals: .expansion)
                    .accessibilityLabel(VoiceShortcutsText.expansionLabel).fieldHint(VoiceShortcutsText.expansionHint, isEmpty: expansion.isEmpty)
                    .padding(.horizontal, 10).frame(height: 30).modifier(FieldBox(focused: focus == .expansion))
                    .onSubmit(add).onChange(of: expansion) { _, _ in error = nil }
            }
            Button(VoiceShortcutsText.add, action: add).buttonStyle(SkyActionButtonStyle(kind: .primary)).frame(height: 30)
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 14, trailing: 16))
        .skyBox()
    }

    private var isDuplicate: Bool { if case .duplicate = error { return true } else { return false } }

    private func label(_ title: String, error: String?, dark: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).foregroundStyle(Theme.labelSecondary(dark))
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)).accessibilityLabel(VoiceShortcutsText.errorLabel(error)) }
        }
    }

    private func add() {
        error = model.add(trigger: trigger, expansion: expansion)
        if error == nil { trigger = ""; expansion = ""; focus = .trigger }
        else { focus = (error == .emptyExpansion) ? .expansion : .trigger }
    }

    private func row(_ s: VoiceShortcut, dark: Bool) -> some View {
        HStack(spacing: 10) {
            Text(s.trigger).font(.system(size: 13)).foregroundStyle(Theme.label(dark)).lineLimit(1).frame(width: 230, alignment: .leading)
            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark)).accessibilityHidden(true)
            Text(s.expansion).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.label(dark)).lineLimit(2)
            Spacer(minLength: 8)
            Button { editTrigger = s.trigger; editExpansion = s.expansion; editing = s.id; focus = .editTrigger; error = nil } label: { Image(systemName: "pencil").font(.system(size: 14)) }
                .accessibilityLabel(VoiceShortcutsText.edit)
            Button { model.delete(id: s.id) } label: { Image(systemName: "trash").font(.system(size: 15)) }.accessibilityLabel(VoiceShortcutsText.delete)
        }
        .buttonStyle(.plain).foregroundStyle(Theme.accentText(dark))
        .frame(minHeight: 40).contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }

    private func editRow(_ s: VoiceShortcut, dark: Bool) -> some View {
        HStack(spacing: 10) {
            TextField(VoiceShortcutsText.triggerLabel, text: $editTrigger).textFieldStyle(.plain).accessibilityLabel(VoiceShortcutsText.triggerLabel).font(.system(size: 13))
                .focused($focus, equals: .editTrigger).padding(.horizontal, 10).frame(width: 230, height: 28).modifier(FieldBox(focused: focus == .editTrigger))
            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Theme.labelSecondary(dark)).accessibilityHidden(true)
            TextField(VoiceShortcutsText.expansionLabel, text: $editExpansion).textFieldStyle(.plain).accessibilityLabel(VoiceShortcutsText.expansionLabel).font(.system(size: 13))
                .focused($focus, equals: .editExpansion).padding(.horizontal, 10).frame(height: 28).modifier(FieldBox(focused: focus == .editExpansion))
            Button(VoiceShortcutsText.save) { save(s) }.buttonStyle(SkyActionButtonStyle(kind: .primary))
            Button(VoiceShortcutsText.cancel) { editing = nil; focus = nil }.buttonStyle(SkyActionButtonStyle())
            if let e = error, editing == s.id { Text(e.message).font(.system(size: 12)).foregroundStyle(Theme.errorText(dark)) }
        }
        .onSubmit { save(s) }.onExitCommand { editing = nil; focus = nil }
        .padding(.vertical, 6).frame(minHeight: 40)
    }

    private func save(_ s: VoiceShortcut) {
        if let e = model.edit(id: s.id, trigger: editTrigger, expansion: editExpansion) { error = e; return }
        editing = nil; error = nil; focus = nil
    }
}
