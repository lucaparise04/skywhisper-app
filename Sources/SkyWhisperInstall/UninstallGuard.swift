import Foundation

/// Por qué el desinstalador se niega a tocar algo. Se comprueba ANTES de borrar nada: o pasan todas las rutas o no se borra ninguna.
public enum UninstallRefusal: Error, Equatable, CustomStringConvertible {
    /// Una copia de desarrollo o de pruebas sin casa de prueba declarada: no desinstala nada.
    case noTestHouse
    /// Una ruta resuelta cae fuera de la casa de prueba.
    case outsideTestHouse(String)
    /// Una ruta cae fuera de la carpeta del usuario, o es la carpeta del usuario (o una de las carpetas grandes de su biblioteca) entera.
    case unsafePath(String)

    public var description: String {
        switch self {
        case .noTestHouse: return "sin casa de prueba: el desinstalador no borra nada"
        case .outsideTestHouse(let p): return "fuera de la casa de prueba: \(p)"
        case .unsafePath(let p): return "ruta no permitida: \(p)"
        }
    }
    /// Código corto y estable (el canal de pruebas y los guiones lo leen).
    public var code: String {
        switch self { case .noTestHouse: return "sin_casa"; case .outsideTestHouse: return "fuera_de_casa"; case .unsafePath: return "ruta_no_permitida" }
    }
}

/// Las comprobaciones de rutas del desinstalador. Funciones puras (solo miran rutas y enlaces, no escriben nada).
public enum UninstallGuard {
    /// La ruta resuelta SIN crear nada: se sube hasta el ancestro que existe, se resuelven sus enlaces (`/tmp` → `/private/tmp`) y se le pega lo que falta.
    public static func resolved(_ url: URL) -> URL {
        var existing = url.standardizedFileURL; var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0); existing = existing.deletingLastPathComponent()
        }
        var out = existing.resolvingSymlinksInPath()
        for r in rest { out.appendPathComponent(r) }
        return out.standardizedFileURL
    }

    /// La ruta de algo que se va a BORRAR: se resuelven los enlaces de su carpeta, pero no el propio elemento (borrar un enlace quita el enlace, no lo que señala).
    public static func resolvedKeepingLeaf(_ url: URL) -> URL {
        let u = url.standardizedFileURL
        return resolved(u.deletingLastPathComponent()).appendingPathComponent(u.lastPathComponent)
    }

    static func contains(_ parent: URL, _ child: URL) -> Bool {
        let p = parent.pathComponents, c = child.pathComponents
        return c.count >= p.count && Array(c.prefix(p.count)) == p
    }

    /// ¿`child` es `parent` o cuelga de él? Por componentes de la ruta, no por texto (`/tmp/casa2` no cuelga de `/tmp/casa`).
    public static func isInside(_ child: URL, of parent: URL) -> Bool {
        let c = resolved(child).pathComponents, p = resolved(parent).pathComponents
        return c.count >= p.count && Array(c.prefix(p.count)) == p
    }

    /// Verifica una lista de rutas que se van a borrar o mover. `house` es la casa de prueba (si la hay) y `requireHouse` la hace obligatoria.
    public static func verify(_ paths: [URL], home: URL, house: URL?, requireHouse: Bool) throws {
        if requireHouse && house == nil { throw UninstallRefusal.noTestHouse }
        let homeR = resolved(home), houseR = house.map(resolved)
        let protected: [URL] = [homeR, homeR.appendingPathComponent("Library"), homeR.appendingPathComponent("Library/Application Support"),
                                homeR.appendingPathComponent("Library/Preferences"), homeR.appendingPathComponent("Library/Caches"),
                                homeR.appendingPathComponent("Desktop"), homeR.appendingPathComponent("Documents"), homeR.appendingPathComponent("Downloads")]
        for p in paths {
            let r = resolvedKeepingLeaf(p)
            if r.pathComponents.count < 4 || protected.contains(where: { $0.pathComponents == r.pathComponents }) { throw UninstallRefusal.unsafePath(r.path) }
            if let houseR, !contains(houseR, r) { throw UninstallRefusal.outsideTestHouse(r.path) }
            // Fuera de la casa de prueba se exige además que todo cuelgue de la carpeta del usuario (la app, al ir a la Papelera, es la única excepción: no pasa por aquí).
            if !contains(homeR, r) { throw UninstallRefusal.unsafePath(r.path) }
        }
    }
}
