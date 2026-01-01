#!/bin/zsh
# Utilidades comunes de los scripts de SkyWhisper. Se carga con `source`.
RAIZ="${RAIZ:-$(cd "$(dirname "${(%):-%x}")/../.." && pwd)}"
DEV_DIR="${SW_DATOS:-$HOME/Library/Application Support/SkyWhisper-dev}"
TMP="${SW_TMP:-$RAIZ/.tmp/${SW_FASE:-${RAIZ:t}}}"      # cada fase trabaja en su .tmp/<fase>: por omisión, la carpeta de la copia de trabajo (fase2, fase4…); SW_FASE/SW_TMP lo cambian
mkdir -p "$TMP"
source "$RAIZ/scripts/limites.env"

hora() { date '+%H:%M:%S'; }
registrar() { echo "$(hora) $*" | tee -a "$TMP/banco.log"; }

# Anota un proceso que se deja corriendo (contrato §5).
anotar_proceso() { echo "$(date '+%H:%M') PID $1 $2" >> "$TMP/procesos.txt"; }

# Cerrojo de medida. `flock` no existe en macOS: se usa flock(2) por perl (la misma llamada al sistema).
# Uso: con_cerrojo <comando> [args…]   — espera el cerrojo, ejecuta y lo suelta al terminar.
con_cerrojo() {
  mkdir -p "$DEV_DIR"
  perl -e 'use Fcntl ":flock"; $^F = 100; open(my $fh, ">>", $ARGV[0]) or die "cerrojo: $!"; flock($fh, LOCK_EX) or die "flock: $!"; shift @ARGV; exec @ARGV or die "exec: $!";' "$DEV_DIR/medida.lock" "$@"
}

# Disco libre del volumen de datos, en KiB.
libre_kb() { df -k /System/Volumes/Data | awk 'NR==2{print $4}'; }

# Carga de la Mac, para anotarla al lado de toda medida.
carga() { uptime | sed 's/.*load averages*: //'; }
