import Foundation
import SkyWhisperCore

/// Lista los audios de WhisperMax (`recordings/<epoch_ms>/output.wav`) leyendo solo los nombres y los tamaños: ni abre ni mueve nada.
/// Solo cuenta archivos normales; un enlace simbólico, o una carpeta con nombre que no es un número, se ignora.
enum AudioScan {
    static func folders(in origin: URL) -> [AudioFolder] {
        let root = origin.appendingPathComponent("recordings", isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        var out: [AudioFolder] = []
        for n in names {
            guard let ms = Int(n), n == String(ms) else { continue }
            let wav = root.appendingPathComponent(n).appendingPathComponent("output.wav")
            var st = Darwin.stat()
            guard lstat(wav.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { continue }
            out.append(AudioFolder(folderMs: ms, bytes: Int(st.st_size)))
        }
        return out.sorted { $0.folderMs < $1.folderMs }
    }
}
