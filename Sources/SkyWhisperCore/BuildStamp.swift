/// Marca de compilación. `scripts/verificar-firma.sh` la cambia en una copia entre dos compilaciones para que el
/// ejecutable difiera de verdad (criterio 1.6). `bench version` la imprime, así que no se elimina al enlazar.
public enum BuildStamp {
    public static let value = "dev"
}
