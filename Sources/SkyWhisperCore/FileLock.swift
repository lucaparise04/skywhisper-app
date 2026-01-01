import Foundation
import CryptoKit
// i18n:no-archivo errores internos del cerrojo de archivos: no salen en pantalla

/// Cerrojo entre procesos sobre un archivo (`flock`). Se suelta al destruirlo o, si el proceso muere, lo suelta el sistema.
/// Sirve para (a) que dos escritores de `settings.json` no se pisen y (b) la guarda de instancia única.
public final class FileLock: @unchecked Sendable {
    public enum LockError: Error, CustomStringConvertible {
        case cannotOpen(String), timeout
        public var description: String {
            switch self {
            case .cannotOpen(let m): return "no se pudo abrir el cerrojo: \(m)"
            case .timeout: return "otro proceso tiene el cerrojo demasiado tiempo"
            }
        }
    }

    private var fd: Int32
    public let url: URL

    private init(fd: Int32, url: URL) { self.fd = fd; self.url = url }

    private static func open(_ url: URL) throws -> Int32 {
        let fd = Darwin.open(url.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LockError.cannotOpen(String(cString: strerror(errno))) }
        return fd
    }

    /// Espera hasta `timeout` s a que el cerrojo quede libre.
    public static func acquire(_ url: URL, timeout: TimeInterval = 5) throws -> FileLock {
        let fd = try open(url)
        let deadline = Date().addingTimeInterval(timeout)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date() < deadline else { Darwin.close(fd); throw LockError.timeout }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return FileLock(fd: fd, url: url)
    }

    /// Un solo intento: `nil` si otro lo tiene.
    public static func tryAcquire(_ url: URL) -> FileLock? {
        guard let fd = try? open(url) else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(fd); return nil }
        return FileLock(fd: fd, url: url)
    }

    /// Anota un texto (el PID de quien lo tiene) para que quien llegue después sepa a quién avisar.
    public func writeOwner(_ text: String) {
        guard fd >= 0 else { return }
        ftruncate(fd, 0)
        let data = Data(text.utf8)
        _ = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, data.count, 0) }
    }

    public func release() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN); Darwin.close(fd); fd = -1
    }

    deinit { release() }

    public static func owner(of url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Guarda de instancia única (I9): una sola copia de la app por carpeta de datos. Dos copias con los mismos datos tendrían dos taps de
/// teclado (pegado doble) y dos motores. Las copias de prueba (`SW_DATOS` distinto) usan otra carpeta y conviven.
public final class InstanceGuard: @unchecked Sendable {
    private let lock: FileLock
    public static func lockURL(for root: URL) -> URL { root.appendingPathComponent("instancia.lock") }

    private init(lock: FileLock) { self.lock = lock }

    /// `.acquired` si somos la primera copia; `.other(pid)` si ya hay otra con estos datos.
    public enum Result { case acquired(InstanceGuard), other(pid: Int32?) }

    public static func acquire(root: URL) -> Result {
        let url = lockURL(for: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let l = FileLock.tryAcquire(url) {
            l.writeOwner(String(getpid()))
            return .acquired(InstanceGuard(lock: l))
        }
        return .other(pid: FileLock.owner(of: url).flatMap { Int32($0) })
    }

    /// Nombre del aviso entre copias: lleva la carpeta de datos, así una copia de prueba no despierta a la del usuario.
    public static func showWindowNotification(for root: URL) -> Notification.Name {
        let digest = SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return Notification.Name("com.scalasai.skywhisper.showWindow." + digest)
    }
}
