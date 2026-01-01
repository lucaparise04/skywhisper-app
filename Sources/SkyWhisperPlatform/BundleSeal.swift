import Foundation
import Security

/// Resultado de mirar el sello de firma del propio paquete.
public enum SealResult: Equatable, Sendable {
    case valid              // el paquete entero coincide con su firma y con el requisito con el que arrancó
    case invalid            // algo cambió, falta la firma o no se pudo leer: quien pregunta no debe lanzar el motor
    case notApplicable      // no es un `.app` (el binario de `swift test`, `swift run`): no hay sello que mirar
}

/// El sello del paquete (S1 M-1). El motor (Python, paquetes y `skywhisper_engine.py`) vive dentro del `.app`, que queda como propiedad de quien
/// lo instaló: antes de lanzarlo, la app comprueba que sus archivos siguen siendo los firmados (`SecStaticCodeCheckValidity`: el sello
/// `CodeResources` cubre cada archivo del paquete).
/// El requisito designado se **fija al crear el objeto** (al arrancar la app), no en cada comprobación: así, quien cambie un archivo y vuelva
/// a firmar el paquete con otra identidad después de que la app arrancó tampoco pasa. Límite: no protege contra quien sustituya la app entera
/// por otra firmada con otra clave antes de que arranque (macOS ya no le concedería los permisos de esta).
public final class BundleSeal: @unchecked Sendable {
    private let bundleURL: URL
    private let requirement: SecRequirement?

    public init(bundleURL: URL = Bundle.main.bundleURL) {
        self.bundleURL = bundleURL
        var code: SecStaticCode?
        var req: SecRequirement?
        if bundleURL.pathExtension == "app",
           SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &code) == errSecSuccess, let code {
            SecCodeCopyDesignatedRequirement(code, [], &req)
        }
        requirement = req
    }

    /// Mira el paquete entero (todas las arquitecturas, validación estricta). Cuesta del orden de un segundo con ≈ 6.000 archivos:
    /// llamar fuera del hilo principal.
    public func check() -> SealResult {
        guard bundleURL.pathExtension == "app" else { return .notApplicable }
        guard let requirement else { return .invalid }          // sin firma o ilegible: falla cerrado
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &code) == errSecSuccess, let code else { return .invalid }
        let flags = SecCSFlags(rawValue: UInt32(kSecCSCheckAllArchitectures | kSecCSStrictValidate))
        return SecStaticCodeCheckValidityWithErrors(code, flags, requirement, nil) == errSecSuccess ? .valid : .invalid
    }

    /// Lo que pasa a `EngineLaunch.preflight`: solo un paquete que **no** pasa la comprobación impide lanzar el motor.
    public func allowsLaunch() -> Bool { check() != .invalid }
}
