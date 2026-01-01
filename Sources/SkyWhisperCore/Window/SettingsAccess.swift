import Foundation

/// Cómo leen y escriben ajustes los modelos de la ventana (Inicio, Diccionario, Estilo, Ajustes). Es una costura mínima: el escritor real
/// es `SettingsController` (único dueño de `settings.json`); las pruebas usan una copia en memoria.
public struct SettingsAccess {
    public var read: () -> Settings
    /// Aplica el cambio sobre los ajustes vigentes y los guarda. Lanza si no se pudo guardar (y entonces no cambia nada).
    public var update: (_ change: (inout Settings) -> Void) throws -> Void
    public init(read: @escaping () -> Settings, update: @escaping (_ change: (inout Settings) -> Void) throws -> Void) {
        self.read = read; self.update = update
    }

    /// El acceso real: lee y escribe por `SettingsController` (único escritor de `settings.json`, conserva lo que no conoce y avisa a quien
    /// aplica los cambios al dictado).
    public init(controller: SettingsController) {
        self.init(read: { controller.settings }, update: { change in try controller.update(change) })
    }

    /// Ajustes en memoria, para pruebas y vistas previas. `onSave` se llama tras cada escritura (la «recarga»).
    public static func inMemory(_ initial: Settings = Settings(), onSave: ((Settings) -> Void)? = nil) -> (access: SettingsAccess, box: Box) {
        let box = Box(initial)
        let access = SettingsAccess(read: { box.settings }, update: { change in
            var s = box.settings; change(&s); box.settings = s; box.saves += 1; onSave?(s)
        })
        return (access, box)
    }

    public final class Box: @unchecked Sendable {
        public var settings: Settings
        public var saves = 0
        init(_ s: Settings) { settings = s }
    }
}

/// Texto en castellano: plurales y números con coma decimal, en un solo sitio. TODO número que enseña la ventana pasa por aquí (antes
/// había tres formatos, «8.992», «1019» y «1,208» según la pieza y la región de la Mac).
public enum Spanish {
    /// `nbsp`: un espacio que no parte la línea entre la cifra y su unidad («7 / minutos» en dos líneas).
    public static func plural(_ n: Int, _ one: String, _ many: String, nbsp: Bool = false) -> String {
        "\(group(n))\(nbsp ? "\u{00A0}" : " ")\(n == 1 ? one : many)"
    }
    /// «1.038», «10.248»: el español agrupa desde 4 cifras en la maqueta; es_ES solo desde 5, así que se usa el separador alemán (punto, de 1 en 3).
    /// Fija el locale: no sigue la región de la Mac (`es_PE`, `en_US`…).
    /// Con el idioma de la interfaz: «1.038» en español e italiano, «1,038» en inglés. Se queda con este nombre porque lo usan las vistas de otras fases.
    public static func group(_ n: Int) -> String { L10n.number(n) }
    static func decimal(_ x: Double, digits: Int = 1) -> String { L10n.decimal(x, digits: digits) }
    /// Clave de comparación: sin mayúsculas, sin acentos, sin espacios laterales.
    public static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "es"))
    }
}
