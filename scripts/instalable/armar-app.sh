#!/bin/zsh
# armar-app.sh <carpeta de salida> [--ruedas <macOS>] [--stamp <n>] [--pruebas]
# Compila la variante FINAL con scripts/construir.sh (sin editarlo), le cambia el motor de desarrollo por el embebido (armar-motor.sh) y
# deja <salida>/SkyWhisper.app SIN firmar de distribución (firmar.sh lo firma). construir.sh pide el certificado de DESARROLLO en
# <datos>/firma/: este guion crea uno desechable en .tmp (nunca el llavero personal del usuario) solo para que construir.sh no se detenga; firmar.sh
# lo sustituye por el de distribución sobre todo el paquete.
# --pruebas: la variante de pruebas (SkyWhisper-dev.app, con el canal de pruebas) armada con el MISMO motor embebido y la misma estructura
# de paquete que la final; solo cambia la bandera del canal. La usa e2e-bienvenida.sh.
# --stamp <n>: compila una copia del código con esa marca de compilación (la comprobación de «dos construcciones»). La variante FINAL (sin --pruebas)
# usa por omisión el número de versión como marca: CFBundleVersion y el registro de la app dicen «0.1.0», no «dev».
# THIRD-PARTY-NOTICES.md (scripts/compartir/avisos.sh) y LICENSE.txt (MIT + aviso de marca) se generan dentro de Contents/Resources: las licencias viajan con lo que se distribuye.
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
OUT="${1:?carpeta de salida}"; shift; RUEDAS="$MACOS_MIN"; STAMP=""; PRUEBAS=(); APPN="SkyWhisper"
while [ $# -gt 0 ]; do case "$1" in --ruedas) RUEDAS="$2"; shift ;; --stamp) STAMP="$2"; shift ;; --pruebas) PRUEBAS=(--dev); APPN="SkyWhisper-dev" ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
OUT="$(mkdir -p "$OUT" && cd "$OUT" && pwd)"
[ -z "$STAMP" ] && [ ${#PRUEBAS[@]} -eq 0 ] && STAMP="$VERSION"
LIBRE_GIB=$(( $(libre_kb) / 1024 / 1024 )); (( LIBRE_GIB >= DISCO_MIN_LIBRE_GIB )) || fallar "disco: ${LIBRE_GIB} GiB libres < ${DISCO_MIN_LIBRE_GIB}"
FUENTE="$RAIZ"; W="$SW_TMP/construccion${STAMP:+-$STAMP}"
if [ -n "$STAMP" ]; then   # copia del código con otra marca de compilación
  FUENTE="$SW_TMP/fuente-$STAMP"; rm -rf "$FUENTE"; mkdir -p "$FUENTE"
  rsync -a --exclude .build --exclude .tmp --exclude .git --exclude bench --exclude spikes --exclude docs --exclude design "$RAIZ/" "$FUENTE/"
  sed -i '' "s/value = \"[^\"]*\"/value = \"$STAMP\"/" "$FUENTE/Sources/SkyWhisperCore/BuildStamp.swift"
fi
# certificado de desarrollo DESECHABLE (solo para construir.sh); /usr/bin/openssl por delante del PATH por la trampa de Homebrew
DATOS="$SW_TMP/datos-armado"; mkdir -p "$SW_TMP/bin"; ln -sf /usr/bin/openssl "$SW_TMP/bin/openssl"
[ -f "$DATOS/firma/skywhisper-dev.keychain-db" ] || PATH="$SW_TMP/bin:$PATH" SW_DATOS="$DATOS" "$FUENTE/scripts/firma/crear-certificado.sh" | tail -1
rm -rf "$W"; SW_DATOS="$DATOS" "$FUENTE/scripts/construir.sh" "$W" "${PRUEBAS[@]}" | tail -2
APP="$W/$APPN.app"; [ -d "$APP" ] || fallar "construir.sh no dejó $APP"
rm -rf "$APP/Contents/Resources/Engine"
"$INST/armar-motor.sh" "$APP/Contents/Resources/Engine" --ruedas "$RUEDAS"
mkdir -p "$APP/Contents/Resources/Licencias"; cp "$RAIZ"/scripts/instalable/licencias/*.txt "$APP/Contents/Resources/Licencias/"   # bibliotecas del Python embebido
"$RAIZ/scripts/compartir/avisos.sh" --enlaces app --salida "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md" || fallar "no se pudieron generar los avisos de terceros"
# LICENSE.txt: la licencia MIT y el aviso de marca («SkyWhisper» y su icono no entran en la MIT). En el taller viven en publico/; en la copia exportada, en la raíz.
for D in "$RAIZ/publico" "$RAIZ"; do [ -f "$D/LICENSE" ] && [ -f "$D/TRADEMARK.md" ] && { LIC_DIR="$D"; break; }; done
[ -n "${LIC_DIR:-}" ] || fallar "faltan LICENSE y TRADEMARK.md (en publico/ o en la raíz): el .app no puede llevar su LICENSE.txt"
{ cat "$LIC_DIR/LICENSE"; printf '\n---\n\n'; cat "$LIC_DIR/TRADEMARK.md"; } > "$APP/Contents/Resources/LICENSE.txt"
[ -f "$RAIZ/assets/modelos/Models.json" ] && cp "$RAIZ/assets/modelos/Models.json" "$APP/Contents/Resources/Models.json"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
rm -rf "$OUT/$APPN.app"; ditto "$APP" "$OUT/$APPN.app"
rm -rf "$W/.build" "$FUENTE/.build" 2>/dev/null || true
[ -n "$STAMP" ] && rm -rf "$FUENTE" "$W"
echo "app armada (sin firma de distribución): $OUT/$APPN.app ($(du -sm "$OUT/$APPN.app" | cut -f1) MB, versión $VERSION)"
