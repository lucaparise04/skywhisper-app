import Foundation

/// F3b (5.9): un motor que puede limpiar SIN los ejemplos fijos del motor (todos acaban en punto y sin saludo, y con ellos puestos el modelo de 4B
/// copia su forma y se salta el estilo de la app: medido el 16-dic, 0 de 10 por categoría con ejemplos y 9 de 10 en correo sin ellos).
public protocol StyledCleanupEngine: CleanupEngine {
    func clean(text: String, language: String?, instruction: String, budgetMs: Int, useCache: Bool, maxTokens: Int?, hint: Bool, fewShot: Bool) throws -> EngineCleanResult
}

extension EngineClient: StyledCleanupEngine {
    public func clean(text: String, language: String?, instruction: String, budgetMs: Int, useCache: Bool, maxTokens: Int?, hint: Bool, fewShot: Bool) throws -> EngineCleanResult {
        var p: [String: Any] = ["text": text, "instruction": instruction, "budget_ms": budgetMs, "cache": useCache, "hint": hint]
        if !fewShot { p["fewshot"] = false }
        if let language, !language.isEmpty, language != "auto" { p["language"] = language }
        if let maxTokens { p["max_tokens"] = maxTokens }
        let r = try request("clean", params: p, timeout: Double(budgetMs) / 1000 + 0.6)
        guard let out = r["text"] as? String else { throw EngineError.badResponse }
        return EngineCleanResult(text: out, cleanMs: (r["clean_ms"] as? Int) ?? 0, cacheHit: (r["cache_hit"] as? Bool) ?? false,
                                 promptTokens: (r["prompt_tokens"] as? Int) ?? 0, genTokens: (r["gen_tokens"] as? Int) ?? 0)
    }
}
