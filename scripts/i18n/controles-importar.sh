#!/bin/zsh
# Controles de «Traer mis datos…» (el importador de la bienvenida y de Ajustes): cada comprobación tiene que FALLAR cuando se le planta el defecto, y pasar sin él.
#   (a) catálogo de textos: quitar una clave del italiano, dejar un %d de más o poner español en el italiano hace salir 1 a `verificar.sh catalogo`.
#   (b) pantallas: una pantalla con el texto desmesurado (la misma, en una ventana demasiado baja) sale «cortada»; a su tamaño, no.
#   (c) visibilidad: la tarjeta de la bienvenida y la caja de Ajustes salen SOLO si existe la carpeta de WhisperMax (4 casos), medido con las claves pintadas.
# Uso: scripts/i18n/controles-importar.sh      (necesita la variante de pruebas y el lector de OCR que deja `scripts/i18n/pantallas.sh --guardar`)
# Trabaja en .tmp/<copia>/neg-importar (se borra al terminar). Exit 0 si TODOS los controles se comportan como se espera.
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$RAIZ"
T="$RAIZ/.tmp/${RAIZ:t}/pantallas"; N="$RAIZ/.tmp/${RAIZ:t}/neg-importar"; rm -rf "$N"; mkdir -p "$N"; V=scripts/i18n/verificar.sh; R=Sources/SkyWhisperCore/Resources
BIN="$T/build/debug/SkyWhisper"
malos=0; ok() { echo "  ✓ $1"; }; mal() { echo "  ✗ $1"; malos=$((malos+1)); }
espera() { local nombre="$1" quiero="$2"; shift 2; local out rc; out="$("$@" 2>&1)" && rc=0 || rc=$?
  if [ "$rc" = "$quiero" ]; then ok "$nombre → exit $rc"; else mal "$nombre → exit $rc, se esperaba $quiero"; print -r -- "$out" | tail -4 | sed 's/^/      /'; fi; LAST="$out"; }

echo "(a) catálogo de Import"
muta() { rm -rf "$N/rec"; cp -R "$R" "$N/rec"; }
espera "catálogo sin tocar (control +)" 0 $V catalogo
muta; sed -i '' '/"import.done.title"/d' "$N/rec/it.lproj/Import.strings"
espera "mutación 1: quitar una clave del italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Spazio libero: %@"/"Spazio libero: %@ %d"/' "$N/rec/it.lproj/Import.strings"
espera "mutación 2: un %d de más en el italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Vieni da WhisperMax?"/"¿Vienes de WhisperMax?"/' "$N/rec/it.lproj/Import.strings"
espera "mutación 3: el español en el italiano" 1 $V catalogo --recursos "$N/rec"

echo "(b) pantallas: un texto cortado se detecta"
[ -x "$BIN" ] && [ -x "$T/ocr" ] || { echo "falta la variante de pruebas o el OCR: corre antes scripts/i18n/pantallas.sh --solo ajustes-importar --guardar"; exit 2; }
CASA="$N/casa"; mkdir -p "$CASA/Library/Application Support/WhisperMax"
CFFIXED_USER_HOME="$CASA" "$BIN" capturar-importar --salida "$N/normal.png" --fase hecho --idioma es --escala 2 --claves "$N/normal.claves" > /dev/null; "$T/ocr" "$N/normal.png" > "$N/normal.ocr"
corte() { python3 -I scripts/i18n/pantallas.py corte --ocr "$1" --claves "$N/normal.claves" --idioma es; }
espera "la lectura de la pantalla del resultado a 860 × 560 no tiene frases cortadas (control +)" 0 corte "$N/normal.ocr"
# El defecto plantado: la lectura de la misma pantalla con el final de una frase recortado, como si un texto desmesurado se saliera del borde.
perl -pe 'if (/usarla desde/) { s/(\t[^\t]{40}).*$/$1\n/ }' "$N/normal.ocr" > "$N/cortada.ocr"
cmp -s "$N/normal.ocr" "$N/cortada.ocr" && mal "no se pudo plantar el defecto en la lectura" || ok "defecto plantado (una frase recortada en la lectura)"
espera "con una frase recortada la pantalla sale «cortada»" 1 corte "$N/cortada.ocr"
print -r -- "$LAST" | grep -q 'pantallas: cortada' && ok "nombra la frase cortada" || mal "no nombra la frase cortada"
# Límite medido (17-dic): una ventana demasiado baja esconde líneas enteras y el instrumento no las ve «cortadas» (solo mira frases pintadas por el principio y sin el final);
# por eso el alto de cada fase se revisó además a ojo en las capturas.

echo "(c) visibilidad: con y sin carpeta de WhisperMax"
mkdir -p "$N/sin"
visible() {   # visible <casa> <clave> <lo que se captura…> → 0 si la clave se pintó
  local casa="$1" clave="$2"; shift 2; rm -f "$N/k.claves"
  CFFIXED_USER_HOME="$casa" "$BIN" "$@" --claves "$N/k.claves" > /dev/null 2>&1 || return 2; grep -qx "$clave" "$N/k.claves"
}
for caso in "con:0" "sin:1"; do
  nombre="${caso%%:*}"; quiero="${caso##*:}"; casa="$CASA"; [ "$nombre" = sin ] && casa="$N/sin"
  espera "bienvenida (paso 6), ${nombre} carpeta: tarjeta" "$quiero" visible "$casa" import.card.title capturar-bienvenida --salida "$N/b.png" --paso 6 --permisos todos --descarga lista --importar inicio
  espera "Ajustes (los de verdad), ${nombre} carpeta: caja" "$quiero" visible "$casa" import.row.title capturar --datos "$N/datos-$nombre" --salida "$N/a.png" --seccion settings --ancho 860 --alto 560
done
echo; (( malos == 0 )) && echo "controles-importar: todos bien" || echo "controles-importar: $malos mal"
rm -rf "$N"; (( malos == 0 ))
