#!/bin/zsh
# Compila y arma SkyWhisper(-dev).app, lo firma y lo verifica.
# Uso: construir.sh <carpeta de salida> [--dev | --adhoc]
#   sin bandera : variante instalada (com.scalasai.skywhisper), firmada con el certificado del proyecto
#   --dev       : com.scalasai.skywhisper.dev, certificado del proyecto, con -DSW_E2E (canal de pruebas, fases 2+)
#   --adhoc     : como --dev pero con firma ad-hoc (solo para el control negativo de la firma)
set -e
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"
source "$RAIZ/scripts/lib/comun.sh"
OUT="${1:?carpeta de salida}"; shift
MODO="inst"; for a in "$@"; do case "$a" in --dev) MODO="dev" ;; --adhoc) MODO="adhoc" ;; *) echo "opción desconocida: $a"; exit 2 ;; esac; done
OUT="$(mkdir -p "$OUT" && cd "$OUT" && pwd)"
cd "$RAIZ"

SWIFT_EXTRA=()
if [ "$MODO" = "inst" ]; then BUNDLE_ID="com.scalasai.skywhisper"; APP_NAME="SkyWhisper"
else BUNDLE_ID="com.scalasai.skywhisper.dev"; APP_NAME="SkyWhisper-dev"; SWIFT_EXTRA=(-Xswiftc -DSW_E2E); fi
APP="$OUT/$APP_NAME.app"
BUILD_STAMP="$(grep -o 'value = "[^"]*"' Sources/SkyWhisperCore/BuildStamp.swift | cut -d'"' -f2)"

swift build -c release --build-path "$OUT/.build" ${SWIFT_EXTRA[@]} 2>&1 | tail -2
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Engine"
cp "$OUT/.build/release/SkyWhisper" "$APP/Contents/MacOS/SkyWhisper"
sed -e "s|@BUNDLE_ID@|$BUNDLE_ID|" -e "s|@APP_NAME@|$APP_NAME|" -e "s|@BUILD@|$BUILD_STAMP|" scripts/Info.plist.in > "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources/Fonts"; cp assets/fonts/Righteous-Regular.ttf assets/fonts/OFL-Righteous.txt "$APP/Contents/Resources/Fonts/"
cp assets/app/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"; cp Engine/*.py "$APP/Contents/Resources/Engine/"; cp Engine/requirements.lock "$APP/Contents/Resources/Engine/requirements.lock"

# Textos de la interfaz: el paquete de recursos de SwiftPM (L10n lo busca en Contents/Resources) y el InfoPlist.strings de cada idioma.
[ -d "$OUT/.build/release/SkyWhisper_SkyWhisperCore.bundle" ] || { echo "falta SkyWhisper_SkyWhisperCore.bundle en la compilación"; exit 4; }
cp -R "$OUT/.build/release/SkyWhisper_SkyWhisperCore.bundle" "$APP/Contents/Resources/"
for d in assets/app/lproj/*.lproj; do mkdir -p "$APP/Contents/Resources/${d:t}"; cp "$d/InfoPlist.strings" "$APP/Contents/Resources/${d:t}/"; done

if [ "$MODO" = "adhoc" ]; then
  codesign --force --options runtime --entitlements scripts/SkyWhisper.entitlements --sign - "$APP"
else
  KC="$DEV_DIR/firma/skywhisper-dev.keychain-db"
  [ -f "$KC" ] || { echo "falta el certificado del proyecto: corre scripts/firma/crear-certificado.sh"; exit 3; }
  security unlock-keychain -p "$(cat "$DEV_DIR/firma/clave.txt")" "$KC"
  codesign --force --options runtime --entitlements scripts/SkyWhisper.entitlements --sign "SkyWhisper Dev Signing" --keychain "$KC" "$APP"
fi
codesign --verify --strict "$APP"
echo "app: $APP"
