import Foundation

/// Un aviso de datos para el usuario: algo que no se pudo guardar, que se recuperó o que espera. Nunca lleva contenido de sus dictados ni
/// de su diccionario: solo qué pasó y dónde quedó lo que se apartó.
public struct DataNotice: Equatable, Sendable, Identifiable {
    public enum Level: String, Sendable { case info, warning }
    /// Identidad del aviso: publicar otro con la misma clave sustituye al anterior (p. ej. «N dictados esperan» se actualiza sin apilarse).
    public var key: String
    public var level: Level
    public var message: String
    public var createdAt: Date
    public var id: String { key }
    public init(key: String, level: Level = .warning, message: String, createdAt: Date = Date()) {
        self.key = key; self.level = level; self.message = message; self.createdAt = createdAt
    }
}

/// Lista de avisos de datos, segura entre hilos. La ventana la enseña; el historial y los ajustes publican aquí.
public final class NoticeCenter: @unchecked Sendable {
    public final class Subscription: @unchecked Sendable {
        private let cancelBlock: () -> Void
        init(_ cancel: @escaping () -> Void) { cancelBlock = cancel }
        public func cancel() { cancelBlock() }
    }

    private let lock = NSLock()
    private var list: [DataNotice] = []
    private var observers: [UUID: ([DataNotice]) -> Void] = [:]
    /// Avisos que el usuario cerró: el mismo aviso (misma clave y mismo texto) no vuelve a salir mientras la causa siga; si cambia el texto
    /// (p. ej. «3 dictados esperan» en vez de «2») o la causa se resuelve, sí.
    private var dismissed: [String: String] = [:]

    public init() {}

    public var items: [DataNotice] { lock.lock(); defer { lock.unlock() }; return list }

    public func post(key: String, level: DataNotice.Level = .warning, _ message: String) {
        lock.lock(); let muted = dismissed[key] == message; lock.unlock()
        if muted { return }
        change { list in
            let notice = DataNotice(key: key, level: level, message: message)
            if let i = list.firstIndex(where: { $0.key == key }) {
                if list[i].message == message && list[i].level == level { return false }
                list[i] = notice
            } else { list.append(notice) }
            return true
        }
    }

    /// La causa ya no existe: se quita el aviso y se olvida que el usuario lo había cerrado.
    public func resolve(key: String) {
        lock.lock(); dismissed[key] = nil; lock.unlock()
        change { list in
            let n = list.count; list.removeAll { $0.key == key }; return list.count != n
        }
    }

    /// El usuario cierra el aviso: se quita y no vuelve a salir igual mientras la causa siga.
    public func dismiss(key: String) {
        lock.lock(); if let m = list.first(where: { $0.key == key })?.message { dismissed[key] = m }; lock.unlock()
        change { list in
            let n = list.count; list.removeAll { $0.key == key }; return list.count != n
        }
    }

    /// `handler` se llama (en el hilo de quien cambió la lista) con la lista nueva cada vez que cambia.
    public func observe(_ handler: @escaping ([DataNotice]) -> Void) -> Subscription {
        let id = UUID()
        lock.lock(); observers[id] = handler; lock.unlock()
        return Subscription { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.observers[id] = nil; self.lock.unlock()
        }
    }

    private func change(_ body: (inout [DataNotice]) -> Bool) {
        lock.lock()
        var next = list
        guard body(&next) else { lock.unlock(); return }
        list = next
        let targets = Array(observers.values)
        lock.unlock()
        targets.forEach { $0(next) }
    }
}
