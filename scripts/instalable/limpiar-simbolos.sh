#!/bin/zsh
# limpiar-simbolos.sh <SkyWhisper.app> | --autoprueba
# Quita los símbolos de depuración (`strip -S`) de los ejecutables que compilamos nosotros (Contents/MacOS/*) y comprueba con rastro.sh que ya no
# llevan entradas OSO ni la cadena «/Users/» (SwiftPM deja en la tabla de símbolos la ruta de cada objeto compilado: el usuario de macOS y las carpetas de quien
# construye). Solo se quita depuración: el código y los símbolos de enlace siguen. NO toca los Mach-O del Python embebido
# (son de terceros: su firma y su licencia no se tocan). `strip` invalida la firma: este paso va SIEMPRE antes de firmar.
# --autoprueba: arma un .app de prueba con un binario sin limpiar (control −: rastro.sh lo da por malo), lo limpia y comprueba que queda en 0 (control +).
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
if [ "${1:-}" = "--autoprueba" ]; then
  D="$(mktemp -d "${TMPDIR:-/tmp}/skywhisper-limpiar.XXXXXX")"; trap 'rm -rf "$D"' EXIT
  A="$D/Users/ejemplo/Prueba.app"; mkdir -p "$A/Contents/MacOS" "$D/o"; printf 'int main(void){return 0;}\n' > "$D/o/x.c"
  ( cd "$D/o" && cc -g -c x.c -o x.o && cc -o "$A/Contents/MacOS/Prueba" x.o ) >/dev/null 2>&1 || fallar "la autoprueba no pudo compilar su binario"
  "$INST/rastro.sh" "$A" >/dev/null 2>&1 && fallar "autoprueba: el binario sin limpiar pasó rastro.sh (el control negativo no falla)"
  "$0" "$A" >/dev/null 2>&1 || fallar "autoprueba: limpiar-simbolos.sh falló sobre el .app de prueba"
  "$INST/rastro.sh" "$A" >/dev/null 2>&1 || fallar "autoprueba: tras limpiar, el binario aún lleva rastro"
  echo "limpiar-simbolos: autoprueba bien (sin limpiar → rastro.sh FALLA; tras la limpieza → OK)"; exit 0
fi
APP="${1:?ruta del .app}"; [ -d "$APP/Contents/MacOS" ] || fallar "no es un .app: $APP"
for m in "$APP"/Contents/MacOS/*; do strip -S "$m" 2>/dev/null || fallar "strip -S falló en $m"; done
SAL="$("$INST/rastro.sh" "$APP" 2>&1)" || fallar "tras strip -S el ejecutable aún lleva rastro de quien lo construyó: $SAL"
echo "símbolos de depuración quitados: ${SAL#OK }"
