import Foundation

/// Enlace de las filas del historial de WhisperMax con sus carpetas de audio.
///
/// El `id` de una fila es un UUID y la carpeta es `epoch_ms` del **inicio** del dictado, así que solo se enlazan por tiempo:
/// `createdAt` es el **fin** (UTC), de modo que el inicio es `createdAt − durationMs`, y la carpeta cae un poco
/// antes (mediana 116 ms en la mini, 89 ms en el Air). Cada fila admite las carpetas de una ventana alrededor de ese inicio y
/// el reparto es **uno a uno por menor error**: una carpeta no puede ser de dos filas ni una fila de dos carpetas.
public struct AudioLinkConfig: Equatable, Sendable {
    /// Ventana respecto a `createdAt − durationMs` (medida con copias reales de dos Mac).
    public var windowBeforeMs = 2_600
    public var windowAfterMs = 1_600
    /// Desfase típico entre el inicio calculado y la carpeta: el error se mide contra `inicio − typicalOffsetMs`.
    public var typicalOffsetMs = 116
    /// Desplaza la ventana y el centro a propósito (control negativo B3: `--ventana-desplazada-ms 5000`).
    public var shiftMs = 0
    /// `durationMs` lleva ~1,5 s de más: la diferencia con la duración del WAV es coherente dentro de este rango.
    public var coherentMinMs = 800
    public var coherentMaxMs = 3_000
    /// Mínimo de enlazadas coherentes para dar B3 por buena.
    public var coherentShare = 0.98
    /// Un WAV de esta longitud o menos es solo la cabecera (44 B): no es audio y no se enlaza.
    public var emptyBytes = 44
    public init() {}
}

public struct AudioFolder: Equatable, Sendable {
    public var folderMs: Int      // nombre de la carpeta (epoch_ms del inicio)
    public var bytes: Int         // tamaño de output.wav
    public init(folderMs: Int, bytes: Int) { self.folderMs = folderMs; self.bytes = bytes }
    /// Duración del WAV (16 kHz, mono, 16 bits = 32 bytes por ms).
    public var wavMs: Double { Double(max(0, bytes - 44)) / 32.0 }
}

public struct LinkableRow: Equatable, Sendable {
    public var id: String
    public var createdAtMs: Int    // fin del dictado, epoch ms UTC
    public var durationMs: Int
    public init(id: String, createdAtMs: Int, durationMs: Int) { self.id = id; self.createdAtMs = createdAtMs; self.durationMs = durationMs }
}

public struct AudioLinkResult: Sendable {
    public var links: [String: AudioFolder]          // id de fila → carpeta
    public var rows: Int
    public var rowsWithSeveralCandidates: Int        // filas que tenían más de una carpeta posible (resueltas uno a uno)
    public var orphans: [AudioFolder]                // carpetas con audio sin fila
    public var empty: [AudioFolder]                  // WAV de solo cabecera
    public var coherent: Int                         // enlazadas con `durationMs − WAV` en el rango
    public var incoherent: [(id: String, diffMs: Int)]
    public var rowsWithTwoFolders: Int               // comprobación independiente: debe ser 0
    public var foldersWithTwoRows: Int               // comprobación independiente: debe ser 0

    public var linked: Int { links.count }
    public var coherentFraction: Double { linked == 0 ? 0 : Double(coherent) / Double(linked) }
}

public enum AudioLinker {
    public static func link(rows: [LinkableRow], folders: [AudioFolder], config: AudioLinkConfig = AudioLinkConfig()) -> AudioLinkResult {
        let empty = folders.filter { $0.bytes <= config.emptyBytes }
        let real = folders.filter { $0.bytes > config.emptyBytes }.sorted { $0.folderMs < $1.folderMs }
        let starts = real.map(\.folderMs)

        // Candidatas por fila: carpetas dentro de la ventana, con su error contra el inicio esperado.
        struct Pair { var error: Int; var row: Int; var folder: Int }
        var pairs: [Pair] = []
        var severalCandidates = 0
        for (ri, r) in rows.enumerated() {
            let start = r.createdAtMs - r.durationMs + config.shiftMs
            var i = lowerBound(starts, start - config.windowBeforeMs)
            var n = 0
            while i < real.count, starts[i] <= start + config.windowAfterMs {
                pairs.append(Pair(error: abs(starts[i] - (start - config.typicalOffsetMs)), row: ri, folder: i)); n += 1; i += 1
            }
            if n > 1 { severalCandidates += 1 }
        }
        // Reparto uno a uno por menor error; los empates se resuelven por posición para que el resultado sea repetible.
        pairs.sort { ($0.error, $0.folder, $0.row) < ($1.error, $1.folder, $1.row) }
        var usedRow = Set<Int>(), usedFolder = Set<Int>()
        var links: [String: AudioFolder] = [:]
        var assigned: [(row: Int, folder: Int)] = []
        for p in pairs where !usedRow.contains(p.row) && !usedFolder.contains(p.folder) {
            usedRow.insert(p.row); usedFolder.insert(p.folder); links[rows[p.row].id] = real[p.folder]
            assigned.append((p.row, p.folder))
        }
        let orphans = real.enumerated().filter { !usedFolder.contains($0.offset) }.map(\.element)

        var coherent = 0
        var incoherent: [(String, Int)] = []
        for r in rows {
            guard let f = links[r.id] else { continue }
            let diff = Int((Double(r.durationMs) - f.wavMs).rounded())
            if diff >= config.coherentMinMs && diff <= config.coherentMaxMs { coherent += 1 } else { incoherent.append((r.id, diff)) }
        }
        // Comprobación independiente del reparto: se cuenta sobre el resultado, no sobre las estructuras del algoritmo.
        var perFolder: [Int: Int] = [:], perRow: [Int: Int] = [:]
        for a in assigned { perFolder[a.folder, default: 0] += 1; perRow[a.row, default: 0] += 1 }
        let two = perFolder.values.filter { $0 > 1 }.count, twoRows = perRow.values.filter { $0 > 1 }.count
        return AudioLinkResult(links: links, rows: rows.count, rowsWithSeveralCandidates: severalCandidates, orphans: orphans,
                               empty: empty.sorted { $0.folderMs < $1.folderMs }, coherent: coherent,
                               incoherent: incoherent.sorted { abs($0.1) > abs($1.1) }.map { (id: $0.0, diffMs: $0.1) },
                               rowsWithTwoFolders: twoRows, foldersWithTwoRows: two)
    }

    private static func lowerBound(_ a: [Int], _ x: Int) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let mid = (lo + hi) / 2; if a[mid] < x { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    /// `AAAA-MM-DD HH:MM:SS.mmm` (UTC) → epoch ms, sin pasar por `DateFormatter` (exacto al milisegundo).
    public static func epochMs(fromCreatedAt s: String) -> Int? {
        let p = s.split(whereSeparator: { " -:.".contains($0) }).compactMap { Int($0) }
        guard p.count == 7 else { return nil }
        var c = DateComponents(); c.year = p[0]; c.month = p[1]; c.day = p[2]; c.hour = p[3]; c.minute = p[4]; c.second = p[5]
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        guard let d = cal.date(from: c) else { return nil }
        return Int(d.timeIntervalSince1970) * 1000 + p[6]
    }

    /// Lista de WAV de una copia: líneas `epoch_ms|bytes` (la deja `scripts/migrar.sh copiar`).
    public static func parseListing(_ text: String) -> [AudioFolder] {
        text.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "|")
            guard p.count == 2, let a = Int(p[0]), let b = Int(p[1]) else { return nil }
            return AudioFolder(folderMs: a, bytes: b)
        }
    }
}
