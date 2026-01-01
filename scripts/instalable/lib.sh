#!/bin/zsh
# Utilidades comunes de los guiones de scripts/instalable. Se carga con `source`.
RAIZ="${RAIZ:-$(cd "$(dirname "${(%):-%x}")/../.." && pwd)}"
export SW_TMP="${SW_TMP:-$RAIZ/.tmp/instalable}"
source "$RAIZ/scripts/lib/comun.sh"
source "$RAIZ/scripts/instalable/versiones.conf"
INST="$RAIZ/scripts/instalable"
VERSION="$(tr -d ' \n' < "$RAIZ/VERSION" 2>/dev/null || echo 0.1.0)"
# Carpeta de la firma de distribución: fuera de git, modo 700.
DIST_DIR="${SW_DIST_DIR:-$HOME/Library/Application Support/SkyWhisper-dev/firma/distribucion}"
CACHE="${SW_CACHE:-$SW_TMP/descargas}"
fallar() { echo "FALLA: $*" >&2; exit 1; }
# Mach-O de un árbol (0 = ruta separada por NUL). Usa `file --mime-type` por lotes: mucho más rápido que uno por archivo.
macho() { find "$1" -type f ! -name '*.py' ! -name '*.pyi' ! -name '*.txt' ! -name '*.json' ! -name '*.md' ! -name '*.h' ! -name '*.pyc' -print0 \
  | xargs -0 file --mime-type 2>/dev/null | awk -F': +' '$2=="application/x-mach-binary"{print $1}'; }
# Espera (en primer plano) a que haya memoria libre suficiente antes de cargar Whisper y el modelo de limpieza a la vez (Air de 16 GB).
esperar_memoria() {   # <GB>
  local need=${1:-6} tope=$(( $(date +%s) + 600 )) gb
  while :; do
    gb=$(( $(sysctl -n hw.memsize) / 1073741824 * $(memory_pressure 2>/dev/null | awk '/free percentage/{print $5}' | tr -d %) / 100 ))
    (( gb >= need )) && return 0
    (( $(date +%s) > tope )) && { echo "memoria libre ${gb} GB < ${need} GB tras 10 min: sigo igual" >&2; return 0; }
    sleep 30
  done
}
