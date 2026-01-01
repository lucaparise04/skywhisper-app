import Foundation

/// Lo que la app guarda al aprender y cómo se deshace. Todo sobre `Settings`: el único escritor sigue siendo `SettingsController`.
///
/// Qué guarda por cada lección «malo → bueno»:
///  - la palabra buena en el vocabulario (arriba, como al añadir a mano), marcada como aprendida y con fecha;
///  - el reemplazo malo → bueno, **solo si la forma mala no es una palabra real** (si «a tener» es castellano, no se reemplaza nunca).
/// Nunca pisa ni duplica algo que el usuario puso a mano: si la palabra ya está, no se toca ni se marca como aprendida; si el reemplazo ya existe
/// (suyo o nuestro), tampoco. Lo que el usuario quitó de lo aprendido no se vuelve a aprender solo (`learnedBlocked`).
public extension Settings {
    /// Clave de «quitado»: la palabra sola (se quitó la palabra) o «mala>buena» (se quitó solo el reemplazo de una palabra que era suya).
    static func blockKey(word: String, from: String? = nil) -> String {
        let w = Spanish.fold(word)
        guard let from else { return w }
        return Spanish.fold(from) + ">" + w
    }

    /// Aplica las lecciones y devuelve lo nuevo que se aprendió (vacío si no cambió nada: todo estaba ya o estaba quitado).
    @discardableResult
    mutating func learn(_ lessons: [Lesson], lexicon: WordLexicon, now: Date = Date()) -> [LearnedEntry] {
        guard learnFromCorrections else { return [] }
        var added: [LearnedEntry] = []
        let date = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        for lesson in lessons {
            let word = lesson.to.trimmingCharacters(in: .whitespacesAndNewlines)
            let from = lesson.from.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !word.isEmpty, !from.isEmpty, learnedBlocked.contains(Settings.blockKey(word: word)) == false else { continue }
            let hasWord = vocabulary.contains { Spanish.fold($0) == Spanish.fold(word) }
            var entry = LearnedEntry(word: word, from: nil, addedWord: false, replacementId: nil, date: date)
            if !hasWord { vocabulary.insert(word, at: 0); entry.addedWord = true }

            // El reemplazo: solo si la forma mala no es una palabra real, no está ya (de quien sea) ni se quitó antes.
            let heardKey = Spanish.fold(from)
            let realWord = from.split(whereSeparator: { !($0.isLetter || $0.isNumber) }).allSatisfy { lexicon.isCommonWord(String($0)) }
            let taken = replacements.contains { Spanish.fold($0.original) == heardKey }
            if !realWord, !taken, heardKey != Spanish.fold(word), !learnedBlocked.contains(Settings.blockKey(word: word, from: from)) {
                let r = Replacement(original: from, with: word)
                replacements.insert(r, at: 0)
                entry.from = from; entry.replacementId = r.id
            }
            guard entry.addedWord || entry.replacementId != nil else { continue }
            learned.insert(entry, at: 0)
            added.append(entry)
        }
        return added
    }

    /// ¿La palabra del vocabulario la añadió la app?
    func isLearned(word: String) -> Bool {
        let k = Spanish.fold(word)
        return learned.contains { $0.addedWord && Spanish.fold($0.word) == k }
    }

    func isLearned(replacementId id: String) -> Bool { learned.contains { $0.replacementId == id } }

    func learnedEntry(word: String) -> LearnedEntry? {
        let k = Spanish.fold(word)
        return learned.first { $0.addedWord && Spanish.fold($0.word) == k }
    }

    /// Lo que se quitó, para poder deshacerlo.
    struct Unlearned: Equatable, Sendable {
        public var entries: [LearnedEntry]
        public var word: String?
        public var wordIndex: Int?
        public var replacement: Replacement?
        public var replacementIndex: Int?
        public var blockKeys: [String]
    }

    /// Quita una palabra aprendida: la palabra, su reemplazo y su marca, y la anota como quitada para que no vuelva.
    @discardableResult
    mutating func unlearn(word: String) -> Unlearned? {
        let k = Spanish.fold(word)
        let hit = learned.filter { $0.addedWord && Spanish.fold($0.word) == k }
        guard !hit.isEmpty else { return nil }
        var out = Unlearned(entries: hit, word: nil, wordIndex: nil, replacement: nil, replacementIndex: nil, blockKeys: [])
        if let i = vocabulary.firstIndex(where: { Spanish.fold($0) == k }) { out.word = vocabulary[i]; out.wordIndex = i; vocabulary.remove(at: i) }
        for e in hit {
            if let id = e.replacementId, let i = replacements.firstIndex(where: { $0.id == id }) {
                out.replacement = replacements[i]; out.replacementIndex = i; replacements.remove(at: i)
            }
        }
        learned.removeAll { $0.addedWord && Spanish.fold($0.word) == k }
        let key = Settings.blockKey(word: word)
        if !learnedBlocked.contains(key) { learnedBlocked.append(key); out.blockKeys = [key] }
        return out
    }

    /// Quita un reemplazo aprendido de una palabra que ya era del usuario: quita el reemplazo y la marca, y esa pareja no vuelve.
    @discardableResult
    mutating func unlearn(replacementId id: String) -> Unlearned? {
        let hit = learned.filter { $0.replacementId == id }
        guard let first = hit.first else { return nil }
        var out = Unlearned(entries: hit, word: nil, wordIndex: nil, replacement: nil, replacementIndex: nil, blockKeys: [])
        if let i = replacements.firstIndex(where: { $0.id == id }) { out.replacement = replacements[i]; out.replacementIndex = i; replacements.remove(at: i) }
        learned.removeAll { $0.replacementId == id }
        if let from = first.from {
            let key = Settings.blockKey(word: first.word, from: from)
            if !learnedBlocked.contains(key) { learnedBlocked.append(key); out.blockKeys = [key] }
        }
        return out
    }

    /// Deshace `unlearn`: devuelve la palabra, el reemplazo y la marca, y los quita de «quitados».
    mutating func restore(_ u: Unlearned) {
        if let w = u.word, !vocabulary.contains(where: { Spanish.fold($0) == Spanish.fold(w) }) {
            vocabulary.insert(w, at: min(u.wordIndex ?? 0, vocabulary.count))
        }
        if let r = u.replacement, !replacements.contains(where: { $0.id == r.id }) {
            replacements.insert(r, at: min(u.replacementIndex ?? 0, replacements.count))
        }
        for e in u.entries where !learned.contains(e) { learned.append(e) }
        learned.sort { $0.date > $1.date }
        learnedBlocked.removeAll { u.blockKeys.contains($0) }
    }
}
