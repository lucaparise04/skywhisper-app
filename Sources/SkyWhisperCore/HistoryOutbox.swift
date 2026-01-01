import Foundation
import SQLite3

/// Estado de la cola de filas por guardar. Todo lo que toca la cola entra por el cerrojo propio `guardLock`; la base tiene
/// el suyo (`HistoryStore.lock`). Orden de cerrojos: primero `HistoryStore.lock`, después `guardLock`; nunca al revés.
final class HistoryOutbox: @unchecked Sendable {
    let guardLock = NSLock()
    var rows: [RecordingRow] = []
    var pendingURL: URL!
    var reserveURL: URL!
    var reserveBytes = 0
    var reserveReleased = false
    var retryScheduled = false
    var retryIndex = 0
    var lastReason: PendingReason = .none
    /// Cola de escritura: ahí corre el primer intento y los reintentos; el hilo del dictado nunca espera a la base.
    let queue = DispatchQueue(label: "skywhisper.history.writer", qos: .utility)
}

enum PendingReason: Equatable { case none, busy, diskFull, other }

extension HistoryStore {
    public static let defaultReserveBytes = 4 * 1024 * 1024
    /// Esperas entre reintentos; tras la última se repite cada 30 s mientras la app viva.
    nonisolated(unsafe) public static var retryDelays: [TimeInterval] = [0.25, 0.5, 1, 2, 5, 10, 30]

    /// Filas que esperan para entrar en la base.
    public var pendingCount: Int { outbox.guardLock.lock(); defer { outbox.guardLock.unlock() }; return outbox.rows.count }
    /// El archivo aparte donde esperan las filas pendientes.
    public var pendingURL: URL { outbox.pendingURL }
    public var reserveURL: URL { outbox.reserveURL }

    // MARK: entrega sin esperar

    /// Entrega la fila y vuelve ya. Se guarda en la cola de escritura, con reintentos si la base está ocupada o el disco lleno; si no entra,
    /// espera también en el archivo aparte y se avisa al usuario. Nunca lanza ni bloquea al llamador.
    public func enqueue(_ row: RecordingRow) {
        outbox.guardLock.lock(); outbox.rows.append(row); outbox.guardLock.unlock()
        outbox.queue.async { [weak self] in self?.drainOnWriter() }
    }

    /// Espera a que la cola de escritura termine lo que ya tenía (el primer intento de cada fila). No espera a los reintentos.
    public func settleWriter() { outbox.queue.sync {} }

    /// Cierre ordenado: último intento y, si quedan filas, déjalas en el archivo aparte.
    public func shutdown() {
        lock.lock(); _ = drainLocked(); lock.unlock()
        spillNow()
    }

    // MARK: lectura que ve lo que acaba de entregarse

    /// Las lecturas toman el cerrojo así: si hay filas esperando, prueban a meterlas antes de contestar (sin esperar a una base ocupada).
    func lockFlushing() {
        lock.lock()
        guard pendingCount > 0 else { return }
        _ = drainLocked()
        outbox.queue.async { [weak self] in self?.drainOnWriter() }        // avisos y archivo aparte se ponen al día en la cola
    }

    // MARK: el vaciado

    /// Con `lock` tomado. Mete las filas pendientes **sin esperar** (busy_timeout 0). Devuelve por qué paró, si paró.
    @discardableResult
    func drainLocked() -> PendingReason {
        var reason = PendingReason.none
        var releasedHere = false
        sqlite3_busy_timeout(db, 0)
        defer { sqlite3_busy_timeout(db, busyTimeoutMs) }
        while true {
            outbox.guardLock.lock(); let row = outbox.rows.first; outbox.guardLock.unlock()
            guard let row else { break }
            do {
                try insertLocked(row, orIgnore: true)
                outbox.guardLock.lock(); if !outbox.rows.isEmpty { outbox.rows.removeFirst() }; outbox.guardLock.unlock()
            } catch {
                let code = lastFailureCode & 0xFF
                if code == SQLITE_BUSY || code == SQLITE_LOCKED { reason = .busy; break }
                if code == SQLITE_FULL || code == SQLITE_IOERR, !releasedHere, releaseReserve() { releasedHere = true; continue }
                reason = (code == SQLITE_FULL || code == SQLITE_IOERR) ? .diskFull : .other
                break
            }
        }
        outbox.guardLock.lock(); outbox.lastReason = reason; if releasedHere { outbox.reserveReleased = true }; outbox.guardLock.unlock()
        return reason
    }

    /// En la cola de escritura: intenta vaciar, deja al día el archivo aparte y los avisos, y programa el siguiente reintento.
    func drainOnWriter() {
        lock.lock(); let reason = drainLocked(); lock.unlock()
        let left = pendingCount
        if left == 0 {
            try? FileManager.default.removeItem(at: outbox.pendingURL)
            outbox.guardLock.lock(); outbox.retryIndex = 0; let released = outbox.reserveReleased; outbox.guardLock.unlock()
            notices?.resolve(key: "history.pending")
            if released { ensureReserve() }
            return
        }
        spillNow()
        postPendingNotice(count: left, reason: reason)
        scheduleRetry()
    }

    private func scheduleRetry() {
        outbox.guardLock.lock()
        if outbox.retryScheduled { outbox.guardLock.unlock(); return }
        outbox.retryScheduled = true
        let delays = HistoryStore.retryDelays
        let delay = delays.isEmpty ? 30 : delays[min(outbox.retryIndex, delays.count - 1)]
        outbox.retryIndex += 1
        outbox.guardLock.unlock()
        outbox.queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.outbox.guardLock.lock(); self.outbox.retryScheduled = false; self.outbox.guardLock.unlock()
            self.drainOnWriter()
        }
    }

    private func postPendingNotice(count: Int, reason: PendingReason) {
        let what = Lcount("settings.history.pendingWhat", count)
        let why: String
        switch reason {
        case .busy: why = L("settings.history.why.busy")
        case .diskFull: why = L("settings.history.why.diskFull")
        default: why = L("settings.history.why.unresponsive")
        }
        notices?.post(key: "history.pending", L("settings.history.pending", what, why, outbox.pendingURL.lastPathComponent))
    }

    // MARK: archivo aparte (JSON por línea)

    /// Escribe las filas pendientes en el archivo aparte (reemplazo atómico); sin filas, no deja archivo. Mejor esfuerzo.
    func spillNow() {
        outbox.guardLock.lock(); let rows = outbox.rows; outbox.guardLock.unlock()
        guard let url = outbox.pendingURL else { return }
        guard !rows.isEmpty else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .millisecondsSince1970
        var data = Data()
        for r in rows { if let line = try? enc.encode(r) { data.append(line); data.append(0x0A) } }
        try? SettingsFiles.writeAtomically(data, to: url, replacing: true)
    }

    /// Al abrir: las filas que quedaron esperando en el archivo aparte vuelven a la cola (sin duplicar las que ya estén) y se intenta guardarlas.
    func recoverPending() {
        guard let url = outbox.pendingURL, let data = try? Data(contentsOf: url), !data.isEmpty else { return }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .millisecondsSince1970
        let rows = data.split(separator: 0x0A).compactMap { try? dec.decode(RecordingRow.self, from: Data($0)) }
        guard !rows.isEmpty else { return }
        outbox.guardLock.lock()
        let have = Set(outbox.rows.map(\.id))
        outbox.rows.append(contentsOf: rows.filter { !have.contains($0.id) })
        outbox.guardLock.unlock()
        outbox.queue.async { [weak self] in self?.drainOnWriter() }
    }

    // MARK: reserva de emergencia

    /// Con el disco lleno no cabe ni un dictado. Por eso la base guarda un archivo de relleno: si SQLite dice «disco lleno», se borra
    /// y la fila entra en ese espacio. Se vuelve a crear cuando hay sitio.
    func ensureReserve() {
        let url = outbox.reserveURL!, bytes = outbox.reserveBytes
        guard bytes > 0, !FileManager.default.fileExists(atPath: url.path) else { return }
        var st = statfs()
        guard statfs(url.deletingLastPathComponent().path, &st) == 0,
              UInt64(st.f_bavail) * UInt64(st.f_bsize) > UInt64(bytes) + 512 * 1024 else { return }
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let h = try? FileHandle(forWritingTo: url) else { return }
        let chunk = Data(count: 256 * 1024)
        var ok = true
        for _ in 0..<(bytes / chunk.count) { do { try h.write(contentsOf: chunk) } catch { ok = false; break } }
        try? h.synchronize(); try? h.close()
        if ok { outbox.guardLock.lock(); outbox.reserveReleased = false; outbox.guardLock.unlock(); notices?.resolve(key: "history.disk-full") }
        else { try? FileManager.default.removeItem(at: url) }
    }

    /// Borra la reserva para dar sitio. `true` si había y se borró.
    func releaseReserve() -> Bool {
        guard let url = outbox.reserveURL, FileManager.default.fileExists(atPath: url.path) else { return false }
        guard (try? FileManager.default.removeItem(at: url)) != nil else { return false }
        notices?.post(key: "history.disk-full", L("settings.history.diskAlmostFull"))
        return true
    }
}

// MARK: abrir sin perder nada (I7)

extension HistoryStore {
    /// Lo que pasó al abrir el historial.
    public enum OpenResult {
        case opened(HistoryStore)
        /// El archivo no se podía leer: se apartó (con su fecha, nunca se borra) y se creó uno nuevo.
        case repaired(HistoryStore, asideName: String)
        /// No se pudo abrir ni crear uno nuevo; el historial queda apagado y se dice.
        case unavailable(reason: String)
        public var store: HistoryStore? {
            switch self { case .opened(let s), .repaired(let s, _): return s; case .unavailable: return nil }
        }
    }

    /// Abre el historial; si está dañado, lo aparta como `history.sqlite.dañado-<fecha>` (con su `-wal` y su `-shm`), crea uno nuevo y avisa.
    /// Un historial de una versión **más nueva** no está dañado: no se toca; se avisa y queda apagado.
    @discardableResult
    public static func openOrRepair(url: URL, notices: NoticeCenter?, now: Date = Date()) -> OpenResult {
        func open() throws -> HistoryStore {
            let s = try HistoryStore(url: url)
            let check = (try? s.scalar("PRAGMA quick_check(1)")) ?? "error"
            if check.lowercased() != "ok" { throw HistoryError.sql("quick_check: \(check)") }   // i18n:no diagnóstico interno de SQLite, no sale en pantalla
            s.notices = notices
            return s
        }
        do { return .opened(try open()) }
        catch HistoryError.newerSchema(let v) {
            let msg = L("settings.history.newer", v)
            notices?.post(key: "history.unavailable", msg)
            return .unavailable(reason: msg)
        } catch {
            guard FileManager.default.fileExists(atPath: url.path) else {
                let msg = L("settings.history.createFailed", "\(error)")
                notices?.post(key: "history.unavailable", msg); return .unavailable(reason: msg)
            }
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
            let base = "\(url.lastPathComponent).dañado-\(f.string(from: now))"   // i18n:no nombre de archivo en disco: no se traduce, otras versiones lo buscan por él
            var suffix = ""; var n = 2
            while FileManager.default.fileExists(atPath: url.deletingLastPathComponent().appendingPathComponent(base + suffix).path) { suffix = "-\(n)"; n += 1 }
            let dir = url.deletingLastPathComponent()
            var moved = true
            for ext in ["", "-wal", "-shm"] {
                let from = dir.appendingPathComponent(url.lastPathComponent + ext)
                guard FileManager.default.fileExists(atPath: from.path) else { continue }
                if (try? FileManager.default.moveItem(at: from, to: dir.appendingPathComponent(base + suffix + ext))) == nil { moved = false }
            }
            guard moved, let fresh = try? open() else {
                let msg = L("settings.history.cannotMove")
                notices?.post(key: "history.unavailable", msg); return .unavailable(reason: msg)
            }
            notices?.post(key: "history.repaired", L("settings.history.repaired", base + suffix))
            return .repaired(fresh, asideName: base + suffix)
        }
    }
}
