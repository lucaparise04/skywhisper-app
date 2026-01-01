#!/bin/zsh
# Instrumento «0 textos sin traducir». Uso: scripts/i18n/verificar.sh <catalogo|literales|glosario|app|pantallas|todo> [argumentos]
#   catalogo [--recursos DIR]   mismas claves y marcadores en es/en/it, 0 vacías, plurales, glosario aplicado   (exit 1 si hay problemas)
#   literales [--raiz DIR]      literales con pinta de texto en Sources/ sin L(…), sin «// i18n:no motivo» y fuera de permitidos.txt
#   glosario                    docs/i18n/GLOSARIO.md: 15–40 términos y la lista de lo que no se traduce
#   app <ruta.app>              el .app armado: paquete de textos con en/es/it, firma estricta y profunda, y lo que enseña en cada idioma
#                               del Mac (it, es, en, fr, (fr,it), pt-BR, zh-Hans), desde una copia y con la carpeta .build ocultada
#   pantallas [--apartados]     capturas sin pantalla a 860 × 560 en es/en/it/pseudo, leídas con OCR: 0 frases cortadas y 0 textos sin corchetes en pseudo
#   todo                        catalogo + literales + glosario (+ app <ruta> si se da) + pantallas
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$RAIZ"
PY=(python3 -I); SECC=(home library dictionary style settings logs)
cmd="${1:-}"; shift || true

glosario() {
  local n; n=$(grep -cE '^\| [^|]+ \| [^|]+ \| [^|]+ \| [^|]*\| [^|]*\|$' docs/i18n/GLOSARIO.md || true); n=$(( n - 1 ))   # menos la fila de títulos (el separador no coincide)
  grep -q '^## Lo que no se traduce' docs/i18n/GLOSARIO.md || { echo "glosario: falta la lista de lo que no se traduce"; return 1; }
  (( n >= 15 && n <= 40 )) || { echo "glosario: $n términos, fuera de 15–40"; return 1; }
  echo "glosario: $n términos y la lista de lo que no se traduce"
}

# Valor de una clave de un .strings, leído con plutil (la fuente de lo esperado: los archivos del repo, no una copia en este guion).
# (plutil -extract toma el punto como separador de ruta, y las claves llevan puntos: se convierte a JSON y se busca la clave entera.)
valor() { /usr/bin/plutil -convert json -o - "$1" 2>/dev/null | python3 -I -c 'import json,sys; print(json.load(sys.stdin).get(sys.argv[1], ""), end="")' "$2" || true; }

app() {
  local APP="${1:?ruta del .app}" fallos=0 R
  [ -d "$APP" ] || { echo "app: no existe $APP"; return 1; }
  R="$APP/Contents/Resources"
  local PAQ="$R/SkyWhisper_SkyWhisperCore.bundle"
  if [ ! -d "$PAQ" ]; then echo "app: FALLA — el .app no lleva SkyWhisper_SkyWhisperCore.bundle (la interfaz saldría con las claves entre ⟦ ⟧)"; return 1; fi
  local PR="$PAQ/Contents/Resources"; [ -d "$PR" ] || PR="$PAQ"   # SwiftPM arma un paquete de macOS (Contents/Resources); por si algún día es plano
  for l in en es it; do
    [ -f "$PR/$l.lproj/Section.strings" ] && [ -f "$PR/$l.lproj/Home.stringsdict" ] || { echo "app: FALLA — el paquete no trae $l.lproj con Section.strings y Home.stringsdict"; fallos=$((fallos+1)); }
    [ -f "$R/$l.lproj/InfoPlist.strings" ] || { echo "app: FALLA — falta $l.lproj/InfoPlist.strings en Contents/Resources"; fallos=$((fallos+1)); }
  done
  # Todas las tablas del repo (Section, Home, Dictionary, Settings…) tienen que estar dentro del paquete del .app, en los tres idiomas (una tabla que se quede fuera saldría con ⟦ ⟧).
  for l in en es it; do
    for f in Sources/SkyWhisperCore/Resources/$l.lproj/*(.N); do
      [ -f "$PR/$l.lproj/${f:t}" ] || { echo "app: FALLA — el paquete no trae $l.lproj/${f:t}"; fallos=$((fallos+1)); }
    done
  done
  local ntab; ntab=$(ls Sources/SkyWhisperCore/Resources/es.lproj | wc -l | tr -d ' '); echo "app: $ntab archivos de textos por idioma comprobados en el paquete"
  local loc; loc="$(/usr/bin/plutil -extract CFBundleLocalizations json -o - "$APP/Contents/Info.plist" 2>/dev/null || true)"
  [ "$loc" = '["en","es","it"]' ] || { echo "app: FALLA — CFBundleLocalizations = ${loc:-(vacío)}"; fallos=$((fallos+1)); }
  codesign --verify --strict --deep "$APP" 2>/dev/null && echo "app: codesign --verify --strict --deep → 0" || { echo "app: FALLA — la firma estricta y profunda no pasa"; fallos=$((fallos+1)); }
  # Se prueba una COPIA en /tmp, y la carpeta .build junto al .app (si hay) se esconde mientras dura la prueba: no puede caer a la ruta de compilación.
  local D; D="$(mktemp -d /tmp/sw-i18n.XXXXXX)"; ditto "$APP" "$D/S.app"
  local B="${APP:h}/.build" escondida=""
  if [ -d "$B" ]; then mv "$B" "$B.oculta-i18n"; escondida=1; fi
  # pt-BR y zh-Hans: Foundation los pasa tal cual; deben caer a inglés
  local casos=("it|it" "es|es" "en|en" "fr|en" "fr,it|it" "pt-BR|en" "zh-Hans|en")
  local c nombre esperado salida lang ok s clv esp got mic esp_mic
  for c in $casos; do
    nombre="${c%%|*}"; esperado="${c#*|}"
    salida="$("$D/S.app/Contents/MacOS/SkyWhisper" idioma-prueba -AppleLanguages "($nombre)" 2>&1)" || true
    lang="$(print -r -- "$salida" | awk -F'\t' '$1=="idioma"{print $2}')"
    if [ "$lang" != "$esperado" ]; then echo "app: FALLA ($nombre) — idioma $lang, se esperaba $esperado"; fallos=$((fallos+1)); continue; fi
    ok=1
    for s in $SECC; do
      clv="section.$s"; esp="$(valor "Sources/SkyWhisperCore/Resources/$esperado.lproj/Section.strings" "$clv")"
      got="$(print -r -- "$salida" | awk -F'\t' -v k="$clv" '$1==k{print $2}')"
      [ -n "$esp" ] && [ "$got" = "$esp" ] || { echo "app: FALLA ($nombre) — $clv = «$got», se esperaba «$esp»"; ok=0; fallos=$((fallos+1)); }
    done
    mic="$(print -r -- "$salida" | awk -F'\t' '$1=="NSMicrophoneUsageDescription"{print $2}')"
    esp_mic="$(valor "assets/app/lproj/$esperado.lproj/InfoPlist.strings" NSMicrophoneUsageDescription)"
    [ "$mic" = "$esp_mic" ] || { echo "app: FALLA ($nombre) — permiso del micrófono «$mic», se esperaba «$esp_mic»"; ok=0; fallos=$((fallos+1)); }
    (( ok )) && echo "app: ($nombre) → $lang · $(print -r -- "$salida" | awk -F'\t' '$1=="section.home"||$1=="section.library"{printf "%s ", $2}')"
  done
  [ -n "$escondida" ] && mv "$B.oculta-i18n" "$B"
  rm -rf "$D"
  (( fallos == 0 )) && echo "app: 0 problemas" || { echo "app: $fallos problemas"; return 1; }
}

case "$cmd" in
  catalogo)  exec $PY scripts/i18n/catalogo.py "$@" ;;
  literales) exec $PY scripts/i18n/literales.py "$@" ;;
  glosario)  glosario ;;
  app)       app "$@" ;;
  pantallas) exec scripts/i18n/pantallas.sh "$@" ;;
  todo)      r=0; "$0" catalogo || r=1; "$0" literales || r=1; "$0" glosario || r=1
             [ -n "${1:-}" ] && { "$0" app "$1" || r=1; }; "$0" pantallas || r=1; exit $r ;;
  *) sed -n '2,11p' "$0"; exit 64 ;;
esac
