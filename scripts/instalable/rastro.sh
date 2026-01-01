#!/bin/zsh
# rastro.sh <SkyWhisper.app> | --autoprueba
# Los Mach-O que compilamos nosotros (todos los del .app salvo los del Python embebido, que son de terceros: su firma y su licencia no se tocan)
# no pueden llevar el rastro de quien los construyó: ni entradas OSO en la tabla de símbolos (rutas de los objetos compilados) ni la cadena
# `/Users/`. `strings -a` NO ve la tabla de símbolos; por eso se cuenta con `nm -pa` y con `grep -a` crudo.
# Sale 0 si ninguno lo lleva, 1 si alguno sí (y dice cuál y cuántas veces). --autoprueba: control + y − sobre un binario de prueba.
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
rastro_de() {   # <binario>  →  imprime «<OSO> <líneas con /Users/>»
  local o g; o=$(nm -pa "$1" 2>/dev/null | grep -c ' OSO ' || true); g=$(grep -ac '/Users/' "$1" || true); echo "$o $g"
}
if [ "${1:-}" = "--autoprueba" ]; then
  D="$(mktemp -d "${TMPDIR:-/tmp}/skywhisper-rastro.XXXXXX")"; trap 'rm -rf "$D"' EXIT
  mkdir -p "$D/Users/ejemplo/proyecto/Contents/MacOS"; printf 'int main(void){return 0;}\n' > "$D/Users/ejemplo/proyecto/x.c"
  ( cd "$D/Users/ejemplo/proyecto" && cc -g -c x.c -o x.o && cc -o Contents/MacOS/Prueba x.o && rm x.o ) >/dev/null 2>&1 || fallar "la autoprueba no pudo compilar su binario"
  B="$D/Users/ejemplo/proyecto/Contents/MacOS/Prueba"; read -r O G <<< "$(rastro_de "$B")"
  (( O > 0 && G > 0 )) || fallar "autoprueba: el binario sin limpiar debía llevar OSO y /Users/ y lleva OSO=$O /Users/=$G"
  if "$0" "$D/Users/ejemplo/proyecto" >/dev/null 2>&1; then fallar "autoprueba: el binario SIN limpiar pasó (el control negativo no falla)"; fi
  strip -S "$B" 2>/dev/null; read -r O G <<< "$(rastro_de "$B")"
  (( O == 0 && G == 0 )) || fallar "autoprueba: tras strip -S debía quedar OSO=0 y /Users/=0 y queda OSO=$O /Users/=$G"
  "$0" "$D/Users/ejemplo/proyecto" >/dev/null 2>&1 || fallar "autoprueba: el binario limpio no pasó"
  echo "rastro: autoprueba bien (sin limpiar: OSO>0 y /Users/>0 → FALLA; con strip -S: 0 y 0 → OK)"; exit 0
fi
APP="${1:?ruta del .app}"; [ -d "$APP" ] || fallar "no es una carpeta: $APP"; APP="$(cd "$APP" && pwd)"
N=0; MAL=""
while read -r f; do
  [ -n "$f" ] || continue; [[ "$f" == "$APP"/Contents/Resources/Engine/* ]] && continue
  N=$((N+1)); read -r O G <<< "$(rastro_de "$f")"
  (( O == 0 && G == 0 )) || MAL="$MAL ${f#$APP/} (OSO=$O, líneas con /Users/=$G);"
done < <(macho "$APP")
[ "$N" -gt 0 ] || fallar "no hay ningún Mach-O propio en $APP"
if [ -z "$MAL" ]; then echo "OK $N Mach-O propios sin entradas OSO ni /Users/ (strings -a no ve la tabla de símbolos: se cuenta con nm -pa y grep -a)"; else echo "FALLA rastro de quien construyó:$MAL"; exit 1; fi
