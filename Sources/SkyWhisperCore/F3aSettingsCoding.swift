import Foundation

/// Cómo se guardan en `settings.json` los atajos de voz (5.3) y el atajo de «pegar el último» (5.4). Aparte de `Settings.swift` para no mezclar
/// su lectura con la de lo demás.
enum F3aCoding {
    static func encode(_ v: VoiceShortcut) -> [String: Any] { ["id": v.id, "trigger": v.trigger, "expansion": v.expansion] }

    static func encode(pasteLast p: PasteLastSetting) -> [String: Any] {
        ["pasteLast": ["enabled": p.enabled, "keyCode": p.key.keyCode, "modifiers": p.key.mods.rawValue] as [String: Any]]
    }
}

extension SettingsStore {
    /// Lectura tolerante: un atajo roto se descarta y los demás cargan; una combinación que no se entiende deja la de fábrica.
    static func decodeF3a(_ root: [String: Any], into s: inout Settings, issues: inout [SettingsIssue]) {
        if let raw = root["voiceShortcuts"] {
            if let arr = raw as? [Any] {
                var seen = Set<String>()
                for (i, item) in arr.enumerated() {
                    guard let d = item as? [String: Any], let trigger = d["trigger"] as? String,
                          !trigger.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          let expansion = d["expansion"] as? String, !expansion.isEmpty else {
                        issues.append(.invalidField("voiceShortcuts.\(i)")); continue
                    }
                    var id = (d["id"] as? String) ?? ""
                    if id.isEmpty || seen.contains(id) { id = UUID().uuidString }
                    seen.insert(id)
                    s.voiceShortcuts.append(VoiceShortcut(id: id, trigger: trigger, expansion: expansion))
                }
            } else { issues.append(.invalidField("voiceShortcuts")) }
        }
        if let raw = root["shortcuts"] {
            guard let o = raw as? [String: Any] else { issues.append(.invalidField("shortcuts")); return }
            guard let rawPL = o["pasteLast"] else { return }
            guard let p = rawPL as? [String: Any] else { issues.append(.invalidField("shortcuts.pasteLast")); return }
            if let e = p["enabled"] {
                if let n = e as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { s.pasteLast.enabled = n.boolValue }
                else { issues.append(.invalidField("shortcuts.pasteLast.enabled")) }
            }
            if let k = p["keyCode"] as? Int, let m = p["modifiers"] as? Int, ShortcutKeys.names[k] != nil, (0...15).contains(m) {
                s.pasteLast.key = ShortcutKey(keyCode: k, mods: ShortcutKey.Mods(rawValue: m))
            } else if p["keyCode"] != nil || p["modifiers"] != nil { issues.append(.invalidField("shortcuts.pasteLast.key")) }
        }
    }
}
