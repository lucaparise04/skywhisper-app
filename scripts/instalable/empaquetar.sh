#!/bin/zsh
# empaquetar.sh <SkyWhisper.app firmada> <carpeta de salida>
# DMG con formato ULFO (LZFSE) hecho solo con hdiutil: la app, el alias de Aplicaciones, la guía de primera apertura y el fondo.
# La ventana (posiciones de iconos y fondo) viene de assets/dmg/DS_Store, guardada una vez: sin AppleScript ni Finder aquí.
# También lleva LICENSE.txt (la licencia MIT y el aviso de marca) y THIRD-PARTY-NOTICES.md (las licencias de lo que trae el .app: Python, MLX y demás), con los mismos datos que el del .app y los enlaces ajustados a su sitio.
# Deja <salida>/SkyWhisper-<versión>-arm64.dmg, FIRMADO con el certificado de distribución, y su .sha256 (shasum -a 256, verificable con `shasum -a 256 -c`).
set -e
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
APP="${1:?ruta del .app}"; OUT="${2:?carpeta de salida}"; OUT="$(mkdir -p "$OUT" && cd "$OUT" && pwd)"
codesign --verify --strict --deep "$APP" || fallar "la app no está firmada: firma antes de empaquetar"
NOMBRE="SkyWhisper-$VERSION-arm64.dmg"; DMG="$OUT/$NOMBRE"
S="$SW_TMP/dmg-stage"; rm -rf "$S"; mkdir -p "$S"
ditto "$APP" "$S/SkyWhisper.app"; ln -s /Applications "$S/Applications"
[ -f "$APP/Contents/Resources/THIRD-PARTY-NOTICES.md" ] || fallar "el .app no lleva THIRD-PARTY-NOTICES.md (armar-app.sh lo genera)"
# la copia de la raíz del DMG enlaza los textos DENTRO del .app (SkyWhisper.app/Contents/Resources/…): mismo contenido, rutas que funcionan desde ahí
"$RAIZ/scripts/compartir/avisos.sh" --enlaces app --prefijo "SkyWhisper.app/Contents/Resources/" --salida "$S/THIRD-PARTY-NOTICES.md" >/dev/null || fallar "no se pudieron generar los avisos de la raíz del DMG"
[ -f "$APP/Contents/Resources/LICENSE.txt" ] || fallar "el .app no lleva LICENSE.txt (armar-app.sh lo genera)"
cp "$APP/Contents/Resources/LICENSE.txt" "$S/LICENSE.txt"   # la misma licencia y aviso de marca, a la vista en la raíz del DMG
cp "$RAIZ/assets/dmg/Primera vez · Prima volta · First time.html" "$S/"; cp "$RAIZ/assets/dmg/fondo.png" "$S/.background.png"
[ -f "$RAIZ/assets/dmg/DS_Store" ] && cp "$RAIZ/assets/dmg/DS_Store" "$S/.DS_Store"
rm -f "$DMG" "$DMG.sha256"
hdiutil create -quiet -volname "SkyWhisper" -srcfolder "$S" -fs HFS+ -format ULFO -ov "$DMG"
rm -rf "$S"
# El DMG se firma con el certificado de distribución ANTES de calcular la suma (S1 M-3): la suma es la del archivo exacto que se publica.
KC="$DIST_DIR/skywhisper-distribucion.keychain-db"; PWARCH="$DIST_DIR/clave.txt"
[ -f "$KC" ] || fallar "falta el llavero de distribución ($KC): el DMG no se puede firmar. Reconstruirlo, sin regenerar la clave: docs/instalable/CLAVE-DE-FIRMA.md"
security unlock-keychain -p "$(cat "$PWARCH")" "$KC"
codesign --force --sign "$CERT_DIST_CN" --keychain "$KC" --timestamp=none "$DMG" || fallar "no se pudo firmar el DMG"
codesign --verify --verbose=4 "$DMG" 2>/dev/null || fallar "el DMG firmado no verifica"
( cd "$OUT" && shasum -a 256 "$NOMBRE" > "$NOMBRE.sha256" )
echo "DMG: $DMG ($(( $(stat -f %z "$DMG") / 1048576 )) MB) · $(cut -d' ' -f1 "$DMG.sha256")"
