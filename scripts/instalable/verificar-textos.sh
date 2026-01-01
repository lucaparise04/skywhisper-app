#!/bin/zsh
# verificar-textos.sh <SkyWhisper.app>   (comprobación de textos del instalable)
# El .app lleva los textos de la interfaz: el paquete SkyWhisper_SkyWhisperCore.bundle con en, es e it (las mismas tablas que el repo, ninguna menos), el
# InfoPlist.strings de cada idioma y CFBundleLocalizations. Sin él la interfaz saldría con las claves entre ⟦ ⟧. Una línea por comprobación; exit 0 solo si todas pasan.
# Es la parte rápida (solo mira archivos); lo que enseña cada idioma lo comprueba `scripts/i18n/verificar.sh app` (que `verificar-instalable.sh` corre sobre el .app del DMG).
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${1:?ruta del .app}"; [ -d "$APP/Contents" ] || { echo "FALLA no es un .app: $APP"; exit 1; }
R="$APP/Contents/Resources"; PAQ="$R/SkyWhisper_SkyWhisperCore.bundle"; fallos=0
mal() { echo "FALLA $1"; fallos=$((fallos+1)); }
[ -d "$PAQ" ] || { echo "FALLA el .app no lleva SkyWhisper_SkyWhisperCore.bundle (la interfaz saldría con las claves entre ⟦ ⟧)"; exit 1; }
PR="$PAQ/Contents/Resources"; [ -d "$PR" ] || PR="$PAQ"
n=0
for l in en es it; do
  [ -d "$PR/$l.lproj" ] || { mal "el paquete no trae $l.lproj"; continue }
  for f in "$RAIZ"/Sources/SkyWhisperCore/Resources/$l.lproj/*(.N); do
    [ -f "$PR/$l.lproj/${f:t}" ] || mal "el paquete no trae $l.lproj/${f:t}"
  done
  n=$(ls "$PR/$l.lproj" | wc -l | tr -d ' ')
  [ -f "$R/$l.lproj/InfoPlist.strings" ] || mal "falta $l.lproj/InfoPlist.strings en Contents/Resources (el permiso del micrófono saldría sin traducir)"
done
loc="$(/usr/bin/plutil -extract CFBundleLocalizations json -o - "$APP/Contents/Info.plist" 2>/dev/null || true)"
[ "$loc" = '["en","es","it"]' ] || mal "CFBundleLocalizations = ${loc:-(vacío)}, se esperaba [\"en\",\"es\",\"it\"]"
if (( fallos == 0 )); then echo "OK el paquete de textos lleva en, es e it ($n archivos por idioma) con su InfoPlist.strings y CFBundleLocalizations"; exit 0; fi
exit 1
