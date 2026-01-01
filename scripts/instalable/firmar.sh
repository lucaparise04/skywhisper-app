#!/bin/zsh
# firmar.sh <app> [--identidad "<nombre>"] [--llavero <ruta>] [--clave <archivo>] [--sin-permiso-bibliotecas]
# Firma de DENTRO AFUERA (sin --deep), runtime reforzado: primero cada Mach-O de Resources (Python con motor.entitlements), después el
# ejecutable principal y, al final, el paquete con scripts/SkyWhisper.entitlements. Por omisión, el certificado de distribución.
# El día que haya cuenta de Apple, solo cambia la identidad: --identidad "Developer ID Application: …" (sello de tiempo de Apple y sin
# el permiso de bibliotecas); los demás pasos son los mismos.
# Antes de firmar el ejecutable propio se le quitan los símbolos de depuración (strip -S): sin rutas del Mac de quien construye.
# --sin-permiso-bibliotecas: SOLO para el control negativo (Python sin el permiso: debe morir con «different Team IDs»).
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
APP="${1:?ruta del .app}"; shift
ID="$CERT_DIST_CN"; KC="$DIST_DIR/skywhisper-distribucion.keychain-db"; PWARCH="$DIST_DIR/clave.txt"; PERMISO=1
while [ $# -gt 0 ]; do case "$1" in --identidad) ID="$2"; shift ;; --llavero) KC="$2"; shift ;; --clave) PWARCH="$2"; shift ;; --sin-permiso-bibliotecas) PERMISO=0 ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
[ -d "$APP/Contents" ] || fallar "no es un .app: $APP"
TS="--timestamp=none"
if [[ "$ID" == "Developer ID Application"* ]]; then TS="--timestamp"; PERMISO=0; fi
if [[ "$ID" != "Developer ID Application"* ]]; then
  [ -f "$KC" ] || fallar "falta el llavero de distribución: corre scripts/instalable/crear-certificado-distribucion.sh"
  security unlock-keychain -p "$(cat "$PWARCH")" "$KC"; KCARG=(--keychain "$KC")
else KCARG=(); fi
LOG="$SW_TMP/firmar.log"; : > "$LOG"
firmar() { codesign --force --options runtime $TS "$@" "${KCARG[@]}" >>"$LOG" 2>&1 || { tail -3 "$LOG"; fallar "codesign falló"; }; }
n=0
macho "$APP/Contents/Resources" | sort | while read -r f; do
  if [[ "$f" == */python/bin/python3.12 && $PERMISO = 1 ]]; then firmar --entitlements "$INST/motor.entitlements" --sign "$ID" "$f"
  else firmar --sign "$ID" "$f"; fi
done
n=$(macho "$APP/Contents/Resources" | wc -l | tr -d ' ')
# Antes de firmar: sin símbolos de depuración ni la ruta de quien construye (limpiar-simbolos.sh; `strip` invalida la firma, por eso va ANTES de firmar).
"$INST/limpiar-simbolos.sh" "$APP" >>"$LOG" 2>&1 || { tail -2 "$LOG"; fallar "limpiar-simbolos.sh falló"; }
firmar --entitlements "$RAIZ/scripts/SkyWhisper.entitlements" --sign "$ID" "$APP/Contents/MacOS/SkyWhisper"
firmar --entitlements "$RAIZ/scripts/SkyWhisper.entitlements" --sign "$ID" "$APP"
codesign --verify --strict --deep "$APP" || fallar "la firma no verifica"
echo "firmado de dentro afuera: $n Mach-O del motor + ejecutable + paquete · identidad: $ID"
