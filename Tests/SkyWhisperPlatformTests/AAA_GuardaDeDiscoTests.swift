import Darwin
import Foundation
import XCTest

/// Guarda de disco de la tanda: se llama «AAA_…» para que XCTest (que ordena las clases por nombre) la ejecute la primera del paquete.
/// Si el disco del sistema tiene menos de 25 GiB libres, la tanda NO corre y lo dice (incidente del 17-dic: una tanda llenó el disco de la mini).
///  - `SKYWHISPER_SIN_GUARDA_DISCO=1`: salta la guarda a propósito (y lo dice).
///  - `SKYWHISPER_UMBRAL_DISCO_GIB=<n>`: cambia el umbral (para probar la guarda: un valor por encima del libre real la dispara).
/// Cada paquete de pruebas lleva su copia, porque no hay un destino de pruebas compartido.
final class AAA_GuardaDeDiscoTests: XCTestCase {
    static let umbralPorOmisionGiB = 25.0

    static func libreGiB() -> Double {
        var s = statfs()
        guard statfs("/", &s) == 0 else { return .infinity }
        return Double(s.f_bavail) * Double(s.f_bsize) / 1_073_741_824
    }

    override class func setUp() {
        let env = ProcessInfo.processInfo.environment
        let umbral = env["SKYWHISPER_UMBRAL_DISCO_GIB"].flatMap(Double.init) ?? umbralPorOmisionGiB
        let libre = libreGiB()
        func decir(_ t: String) { FileHandle.standardError.write(Data((t + "\n").utf8)) }
        if env["SKYWHISPER_SIN_GUARDA_DISCO"] == "1" {
            decir("⚠️ GUARDA DE DISCO SALTADA a propósito (SKYWHISPER_SIN_GUARDA_DISCO=1): quedan \(String(format: "%.1f", libre)) GiB libres, el umbral es \(umbral) GiB.")
            return
        }
        if libre < umbral {
            decir("⛔ LA TANDA DE PRUEBAS NO CORRE: quedan \(String(format: "%.1f", libre)) GiB libres en el disco del sistema y hacen falta al menos \(umbral) GiB. "
                  + "Libera espacio o, si sabes lo que haces, salta la guarda con SKYWHISPER_SIN_GUARDA_DISCO=1.")
            exit(75)
        }
    }

    func testHayEspacioLibreSuficiente() {
        XCTAssertGreaterThanOrEqual(Self.libreGiB(), ProcessInfo.processInfo.environment["SKYWHISPER_SIN_GUARDA_DISCO"] == "1" ? 0 : Self.umbralPorOmisionGiB)
    }
}
