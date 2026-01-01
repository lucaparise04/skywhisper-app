import Foundation

/// ¿Esta ejecución es una instancia de PRUEBA? Lo es si se abrió con `--sin-ventana` (pruebas de punta a punta, banco) o con carpeta de
/// datos propia (`SW_DATOS`: 2.ª instancia). La única instancia que no es de prueba es la app del usuario en su ruta fija, abierta sin
/// argumentos. Una instancia de prueba no crea icono en la barra ni en el Dock (el usuario vio dos iconos el 15-dic, 20:52) y escribe `bench`.
public enum InstanceKind {
    public static func isTest(arguments: [String], environment: [String: String]) -> Bool {
        arguments.contains("--sin-ventana") || environment["SW_DATOS"] != nil
    }
}
