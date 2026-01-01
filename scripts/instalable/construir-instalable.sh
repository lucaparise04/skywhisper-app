#!/bin/zsh
# construir-instalable.sh [--limpiar] [--sin-verificar]
# EL guion: deja .tmp/instalable/SkyWhisper.app y .tmp/instalable/SkyWhisper-<versión>-arm64.dmg (+ .sha256) y corre verificar-instalable.sh.
#   1 manifiesto de modelos (si falta)  2 armar-app (compila, motor embebido con ruedas 14.0)  3 firmar (de dentro afuera, certificado de
#   distribución)  4 empaquetar (DMG ULFO)  5 verificar.   --limpiar borra .build y lo intermedio al terminar.
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
LIMPIAR=0; VERIF=1; for a in "$@"; do case "$a" in --limpiar) LIMPIAR=1 ;; --sin-verificar) VERIF=0 ;; *) echo "opción desconocida: $a"; exit 2 ;; esac; done
OUT="$SW_TMP"
"$INST/crear-certificado-distribucion.sh"
[ -f "$RAIZ/assets/modelos/Models.json" ] || "$INST/manifiesto.sh"
"$INST/armar-app.sh" "$OUT"
"$INST/firmar.sh" "$OUT/SkyWhisper.app"
"$INST/empaquetar.sh" "$OUT/SkyWhisper.app" "$OUT"
if [ "$LIMPIAR" = 1 ]; then rm -rf "$OUT/construccion" "$OUT"/fuente-* "$OUT/dmg-stage" "$OUT/.build" "$RAIZ/.build"; fi
[ "$VERIF" = 1 ] && "$INST/verificar-instalable.sh" --app "$OUT/SkyWhisper.app" --dmg "$OUT/SkyWhisper-$VERSION-arm64.dmg"
