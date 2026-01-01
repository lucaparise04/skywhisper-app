import AppKit
import AVFoundation
import Foundation
import SkyWhisperCore
import SkyWhisperPlatform

// Sin argumentos: la app de barra de menú. Con argumentos, algunas órdenes de línea de comandos sin interfaz (ver `TallerCommands`).
let args = Array(CommandLine.arguments.dropFirst())
signal(SIGPIPE, SIG_IGN)   // F2: escribir a un ayudante o un socket ya cerrado es un error, no la muerte de la app
if args.first == "idioma-prueba" { exit(IdiomaPrueba.run(Array(args.dropFirst()))) }   // lo que enseña el .app en el idioma del Mac (scripts/i18n/verificar.sh app)
if args.first == "instalar" { exit(InstallTool.run(Array(args.dropFirst()))) }   // migrar datos y plan de descarga sin abrir la app
if let code = TallerCommands.run(args) { exit(code) }   // banco, migración y vistas previas: solo en el taller

#if SW_E2E
// `capturar`: la ventana dibujada a un PNG sin pantalla (revisar vistas; ver Capturas.swift).
if args.first == "capturar" { exit(Capturas.run(Array(args.dropFirst()))) }
if args.first == "capturar-desinstalar" { exit(MainActor.assumeIsolated { UninstallCaptures.run(Array(args.dropFirst())) }) }     // el diálogo de desinstalar a un PNG
if args.first == "capturar-importar" { exit(MainActor.assumeIsolated { ImportCaptures.run(Array(args.dropFirst())) }) }     // «Traer mis datos…» en Ajustes a un PNG
if args.first == "capturar-bienvenida" { exit(MainActor.assumeIsolated { WelcomeCaptures.run(Array(args.dropFirst())) }) }     // los 6 pasos de la bienvenida a un PNG
// `--permisos-json <ruta>`: la app, lanzada por el sistema, escribe sus tres comprobaciones y sale (para la prueba de permisos de punta a punta).
if let i = args.firstIndex(of: "--permisos-json"), i + 1 < args.count {
    let snap = Permissions.snapshot()
    let obj = Dictionary(uniqueKeysWithValues: snap.map { ($0.key.rawValue, $0.value.rawValue) })
    let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])) ?? Data()
    try? data.write(to: URL(fileURLWithPath: args[i + 1]))
    exit(0)
}
// `--solicitar-permisos <ruta>`: enseña los avisos propios del sistema (Accesibilidad, Monitorización de entrada, Micrófono) para que
// El usuario los acepte; no toca la base de permisos. Espera hasta 90 s la respuesta del micrófono y escribe el estado como `--permisos-json`.
if let i = args.firstIndex(of: "--solicitar-permisos"), i + 1 < args.count {
    let out = URL(fileURLWithPath: args[i + 1])
    func escribir() {
        let snap = Permissions.snapshot()
        let obj = Dictionary(uniqueKeysWithValues: snap.map { ($0.key.rawValue, $0.value.rawValue) })
        try? (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]))?.write(to: out)
    }
    // El aviso del micrófono solo sale si la app tiene bucle de eventos y está en primer plano.
    let pedir = NSApplication.shared
    pedir.setActivationPolicy(.accessory)
    pedir.activate(ignoringOtherApps: true)
    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    _ = CGRequestListenEventAccess()
    _ = CGRequestPostEventAccess()
    AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { escribir(); exit(0) } }
    DispatchQueue.main.asyncAfter(deadline: .now() + 120) { escribir(); exit(0) }
    pedir.run()
}
#endif

if let unknown = args.first, !unknown.hasPrefix("-"), !unknown.hasPrefix("psn_") {
    FileHandle.standardError.write(Data("SkyWhisper: argumento desconocido «\(unknown)». Sin argumentos abre la app.\n".utf8))   // i18n:no uso de la línea de órdenes, para quien desarrolla
    exit(64)
}

let app = NSApplication.shared
// Con icono en el Dock y ventana de estado (ya no LSUIElement). Las pruebas de punta a punta la abren con `--sin-ventana`: sin Dock ni
// activación, para que NO se haga la app frontal (el 15-dic, 18:37, una app regular lanzada con `open` robó el primer plano al fixture
// y gestos/orden pegaron en el vacío).
app.setActivationPolicy(CommandLine.arguments.contains("--sin-ventana") ? .accessory : .regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
