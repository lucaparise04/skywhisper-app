import Foundation

/// Importación del diccionario de otra app de dictado: la UNIÓN de una o varias fuentes dentro de los ajustes de SkyWhisper.
/// Reglas: clave = minúsculas y sin espacios laterales; gana lo que ya está en los ajustes de destino y, entre fuentes, la
/// primera (el `id` y la grafía existentes se conservan); una sustitución con la misma clave y otro valor **no se pisa**: se cuenta como
/// conflicto. Solo añade, y es repetible (una segunda corrida añade 0).
public struct DictionaryImportReport: Equatable, Sendable {
    public var addedReplacements = 0, addedVocabulary = 0
    public var skippedReplacements = 0, skippedVocabulary = 0     // ya estaban (misma clave)
    public var conflicts = 0                                        // misma clave, otro valor (se queda el primero)
    public var totalReplacements = 0, totalVocabulary = 0
}

public enum DictionaryImport {
    public static func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    public static func merge(into base: Settings, sources: [Settings]) -> (settings: Settings, report: DictionaryImportReport) {
        var out = base, rep = DictionaryImportReport()
        var repByKey: [String: String] = [:], vocab = Set<String>()
        for r in out.replacements { repByKey[key(r.original)] = r.with }
        for v in out.vocabulary { vocab.insert(key(v)) }
        for src in sources {
            for r in src.replacements {
                let k = key(r.original)
                if k.isEmpty { continue }
                if let have = repByKey[k] {
                    if have == r.with { rep.skippedReplacements += 1 } else { rep.conflicts += 1 }
                    continue
                }
                repByKey[k] = r.with
                out.replacements.append(Replacement(id: r.id.isEmpty ? UUID().uuidString : r.id, original: r.original.trimmingCharacters(in: .whitespacesAndNewlines), with: r.with))
                rep.addedReplacements += 1
            }
            for v in src.vocabulary {
                let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.isEmpty { continue }
                if vocab.insert(key(t)).inserted { out.vocabulary.append(t); rep.addedVocabulary += 1 } else { rep.skippedVocabulary += 1 }
            }
        }
        rep.totalReplacements = out.replacements.count; rep.totalVocabulary = out.vocabulary.count
        return (out, rep)
    }

    /// Diferencia de conjuntos entre lo importado y la unión de las fuentes (claves): las dos tienen que salir vacías.
    public struct SetDiff: Equatable, Sendable {
        public var missingReplacements = 0, extraReplacements = 0, missingVocabulary = 0, extraVocabulary = 0
        public var isEmpty: Bool { missingReplacements + extraReplacements + missingVocabulary + extraVocabulary == 0 }
    }

    public static func diff(result: Settings, sources: [Settings], base: Settings = Settings()) -> SetDiff {
        let want = sources + [base]
        let wr = Set(want.flatMap { $0.replacements.map { key($0.original) } }), gr = Set(result.replacements.map { key($0.original) })
        let wv = Set(want.flatMap { $0.vocabulary.map(key) }.filter { !$0.isEmpty }), gv = Set(result.vocabulary.map(key))
        return SetDiff(missingReplacements: wr.subtracting(gr).count, extraReplacements: gr.subtracting(wr).count,
                       missingVocabulary: wv.subtracting(gv).count, extraVocabulary: gv.subtracting(wv).count)
    }
}
