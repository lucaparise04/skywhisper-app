import Foundation
import SkyWhisperCore
import SkyWhisperInstall

/// `SkyWhisper instalar <migrar-datos|plan> --datos DIR`: lo que la app hace al abrir una versión nueva, sin abrir la app.
/// Solo lee `--datos` y, en `migrar-datos`, escribe lo que escribiría la propia app al abrir (copia previa y `install.json`). No desinstala nada.
enum InstallTool {
    static func run(_ argv: [String]) -> Int32 {
        guard let sub = argv.first, let i = argv.firstIndex(of: "--datos"), i + 1 < argv.count else {
            FileHandle.standardError.write(Data("uso: SkyWhisper instalar migrar-datos|plan --datos DIR\n".utf8)); return 64   // i18n:no uso de la línea de órdenes
        }
        let root = URL(fileURLWithPath: argv[i + 1])
        switch sub {
        case "migrar-datos":
            let o = DataMigration.run(root: root)
            print("migracion: \(describe(o))")
            if case .failed = o { return 1 }
            return 0
        case "plan":
            guard let m = InstallRuntime.loadManifest() else { print("sin manifiesto"); return 3 }
            let probe = InstallProbe(manifest: m, modelsRoot: root.appendingPathComponent("Models"))   // i18n:no nombre de carpeta
            let missing = m.modelos.reduce(Int64(0)) { $0 + probe.layout($1.id).missingBytes($1) }
            print("voz_lista=\(probe.voiceReady) limpieza_lista=\(probe.cleanupReady) bytes_a_bajar=\(missing)")
            return 0
        default:
            FileHandle.standardError.write(Data("subcomando desconocido: \(sub)\n".utf8)); return 64   // i18n:no uso de la línea de órdenes
        }
    }

    private static func describe(_ o: DataMigration.Outcome) -> String {
        switch o {
        case .untracked: return "sin_install_json"
        case .upToDate: return "al_dia"
        case .migrated(let f, let t, let b): return "migrada \(f)->\(t) respaldo=\(b)"   // i18n:no salida de la línea de órdenes
        case .newerThanApp(let f, let a): return "datos_mas_nuevos \(f)>\(a)"   // i18n:no salida de la línea de órdenes
        case .failed(let w): return "fallo \(w)"   // i18n:no salida de la línea de órdenes
        }
    }
}
