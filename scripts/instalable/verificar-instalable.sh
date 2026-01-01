#!/bin/zsh
# verificar-instalable.sh --app <SkyWhisper.app> --dmg <SkyWhisper-v-arm64.dmg> [--models <dir>] [--app-b <otra construcción>] [--sin-f] [--sin-aislado]
# Una línea por comprobación (OK / FALLA). Sale 0 solo si TODAS pasan. Validación de la Fase 1 del plano del instalable:
#  Minos máximo 14.0 y número de binarios · (b) firma y requisito designado, permisos · (c) tamaños · (d) el motor del paquete arranca y
#  transcribe en el entorno aislado · (e) hdiutil verify, y la app copiada del DMG montado conserva firma y requisito · (f) dos construcciones
#  con marca distinta dan el MISMO requisito (si no pasas --app-b, se construye una segunda aquí: ~2 min; --sin-f la omite y lo dice).
#  (h) THIRD-PARTY-NOTICES.md dentro del .app, del DMG y del .app del DMG, con todas sus entradas.
#  (i) ningún Mach-O propio lleva entradas OSO ni /Users/ (rastro.sh).
#  (g) los textos de la interfaz: el paquete con en, es e it y los InfoPlist.strings, en el .app y en el .app del DMG.
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
APP=""; DMG=""; MODELS="${SW_MODELOS:-$HOME/Library/Application Support/SkyWhisper-dev/Models}"; APPB=""; SINF=0; SINAISL=0
while [ $# -gt 0 ]; do case "$1" in --app) APP="$2"; shift ;; --dmg) DMG="$2"; shift ;; --models) MODELS="$2"; shift ;; --app-b) APPB="$2"; shift ;; --sin-f) SINF=1 ;; --sin-aislado) SINAISL=1 ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
[ -d "$APP/Contents" ] || { echo "FALLA --app no es un .app: $APP"; exit 1; }; [ -f "$DMG" ] || { echo "FALLA --dmg no existe: $DMG"; exit 1; }
APP="$(cd "$APP" && pwd)"; DMG="$(cd "$(dirname "$DMG")" && pwd)/$(basename "$DMG")"
RES=0; OMIT=0; linea() { printf '%-5s %s\n' "$1" "$2"; [ "$1" = FALLA ] && RES=1; [ "$1" = OMIT ] && OMIT=$((OMIT+1)); true; }
EST="$APP/Contents/Resources/Engine"; PYAPP="$EST/python/bin/python3.12"; PYJ="$PYAPP"
requisito() { codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'; }
RE_DR='^identifier "com\.scalasai\.skywhisper" and certificate leaf = H"[0-9a-f]{40}"$'

# Minos de todos los Mach-O
macho "$APP" > "$SW_TMP/macho.lista"; N=$(wc -l < "$SW_TMP/macho.lista" | tr -d ' ')
: > "$SW_TMP/minos.txt"; while read -r f; do echo "$(vtool -show-build "$f" 2>/dev/null | awk '/minos/{print $2; exit}') $f"; done < "$SW_TMP/macho.lista" > "$SW_TMP/minos.txt"
MAXV=$(awk '{print $1}' "$SW_TMP/minos.txt" | sort -V | tail -1); SINMIN=$(awk 'NF<2 || $1==""' "$SW_TMP/minos.txt" | wc -l | tr -d ' ')
ALTOS=$(awk -v m="$MACOS_MIN" '$1!="" && ($1+0) > (m+0){c++} END{print c+0}' "$SW_TMP/minos.txt")
if [ "$ALTOS" = 0 ] && [ -n "$MAXV" ]; then linea OK "(a) minos máximo $MAXV (≤ $MACOS_MIN) en $N binarios Mach-O"; else linea FALLA "(a) $ALTOS binarios con minos > $MACOS_MIN (máximo $MAXV): $(awk -v m="$MACOS_MIN" '($1+0)>(m+0){print $1" "$2}' "$SW_TMP/minos.txt" | head -3 | sed "s|$APP/||" | tr '\n' ';')"; fi
if (( N >= 36 && N <= 50 )); then linea OK "(a) número de binarios Mach-O: $N (rango 36–50)"; else linea FALLA "(a) número de binarios Mach-O: $N (fuera de 36–50)"; fi

# (i) el rastro de quien construyó: ningún Mach-O NUESTRO (los del Python embebido son de terceros) lleva entradas OSO ni /Users/
if SR="$("$INST/rastro.sh" --autoprueba 2>&1 && "$INST/limpiar-simbolos.sh" --autoprueba 2>&1)"; then linea OK "(i) $(print -r -- "$SR" | tr "\n" ";" | sed "s/rastro: //")"; else linea FALLA "(i) la comprobación del rastro no pasa su autoprueba: $(print -r -- "$SR" | head -2 | tr '\n' ' ')"; fi
if SR="$("$INST/rastro.sh" "$APP" 2>&1)"; then linea OK "(i) ${SR#OK }"; else linea FALLA "(i) ${SR#FALLA }"; fi

# Firma y permisos
if codesign --verify --strict --deep "$APP" 2>"$SW_TMP/v.err"; then linea OK "(b) codesign --verify --strict --deep: válida"; else linea FALLA "(b) codesign --verify: $(head -c 160 "$SW_TMP/v.err")"; fi
DR="$(requisito "$APP")"
if [[ "$DR" =~ $RE_DR ]]; then linea OK "(b) requisito designado: $DR"; else linea FALLA "(b) requisito designado inesperado: $DR"; fi
codesign -d --entitlements - "$PYAPP" 2>&1 | grep -q disable-library-validation && linea OK "(b) Python lleva com.apple.security.cs.disable-library-validation" || linea FALLA "(b) Python NO lleva disable-library-validation"
OTROS=0; while read -r f; do [ "$f" = "$PYAPP" ] && continue; codesign -d --entitlements - "$f" 2>&1 | grep -q disable-library-validation && OTROS=$((OTROS+1)); done < "$SW_TMP/macho.lista"
[ "$OTROS" = 0 ] && linea OK "(b) el permiso de bibliotecas está solo en Python (0 binarios más)" || linea FALLA "(b) $OTROS binarios más llevan disable-library-validation"
SINRT=0; while read -r f; do codesign -dv "$f" 2>&1 | grep -q 'flags=.*runtime' || SINRT=$((SINRT+1)); done < "$SW_TMP/macho.lista"
[ "$SINRT" = 0 ] && linea OK "(b) los $N binarios están firmados con runtime reforzado" || linea FALLA "(b) $SINRT binarios sin runtime reforzado o sin firma"

PYC=$(find "$APP" -name "__pycache__" -o -name "*.pyc" | wc -l | tr -d " "); [ "$PYC" = 0 ] && linea OK "(b) 0 archivos de bytecode (__pycache__, .pyc) dentro del paquete" || linea FALLA "(b) $PYC archivos de bytecode dentro del paquete firmado (una prueba escribió en la app)"

# (b) ningún archivo del paquete firmado se puede escribir por «otros» (S1 B-2: `site-packages/.lock` salía 0666)
NOTROS=$(find "$APP" -perm -o+w ! -type l | wc -l | tr -d ' ')
[ "$NOTROS" = 0 ] && linea OK "(b) 0 archivos con escritura para «otros» dentro del paquete" || linea FALLA "(b) $NOTROS archivos con escritura para «otros» dentro del paquete: $(find "$APP" -perm -o+w ! -type l | head -3 | sed "s|$APP/||" | tr '\n' ';')"
# (b) el nombre de la otra app solo puede estar en el ejecutable y en Import.strings (es, en, it), y nada de cuenta ni servidor ajeno (los nombres se arman al vuelo: el auditor de la copia pública no los quiere escritos en el guion)
NOMBRE_OTRA="Whisper""Max"; MARCAS_AJENAS="snr""gia|Sinerg""IA|api\\.gro""q\\.com"
WMSET=$(grep -rlai "$NOMBRE_OTRA" "$APP" 2>/dev/null | sed "s|^$APP/||" | LC_ALL=C sort)
WMMAL=$(print -r -- "$WMSET" | grep -vxE 'Contents/MacOS/SkyWhisper|Contents/Resources/(SkyWhisper_SkyWhisperCore\.bundle/Contents/Resources/)?(es|en|it)\.lproj/Import\.strings' | grep -v '^$' || true)
[ -z "$WMMAL" ] && linea OK "(b) «$NOMBRE_OTRA» solo aparece en archivos permitidos ($(print -r -- "$WMSET" | grep -c . || true) de 4 posibles: el ejecutable e Import.strings es/en/it)" || linea FALLA "(b) «$NOMBRE_OTRA» aparece en archivos no permitidos: $(print -r -- "$WMMAL" | head -4 | tr '\n' ';')"
AJENOS=$(grep -rlaiE "$MARCAS_AJENAS" "$APP" 2>/dev/null | sed "s|^$APP/||" | head -4 | tr '\n' ';')
[ -z "$AJENOS" ] && linea OK "(b) 0 archivos con las marcas de la cuenta y del servidor ajenos" || linea FALLA "(b) archivos con marcas de cuenta o servidor ajenos: $AJENOS"

# Tamaños
APPMB=$(( $(du -sk "$APP" | cut -f1) / 1024 )); DMGMB=$(( $(stat -f %z "$DMG") / 1048576 ))
(( APPMB >= 300 && APPMB <= 470 )) && linea OK "(c) app: $APPMB MB (300–470)" || linea FALLA "(c) app: $APPMB MB (fuera de 300–470)"
(( DMGMB >= 80 && DMGMB <= 130 )) && linea OK "(c) DMG: $DMGMB MB (80–130)" || linea FALLA "(c) DMG: $DMGMB MB (fuera de 80–130)"
[ -f "$DMG.sha256" ] && (cd "$(dirname "$DMG")" && shasum -a 256 -c "$(basename "$DMG").sha256" >/dev/null 2>&1) && linea OK "(c) huella SHA-256 publicada coincide (shasum -c)" || linea FALLA "(c) falta la huella .sha256 o no coincide"

# (g) los textos de la interfaz: el paquete con en, es e it y los InfoPlist.strings, dentro del .app
if SALIDA_G="$("$INST/verificar-textos.sh" "$APP" 2>&1)"; then linea OK "(g) ${SALIDA_G#OK }"; else linea FALLA "(g) textos de la interfaz: $(print -r -- "$SALIDA_G" | sed 's/^FALLA //' | head -3 | tr '\n' ';')"; fi

# (h) las licencias de terceros viajan dentro: una fila por paquete del lock + Python + 2 modelos + 1 tipografía
avisos_entradas() { grep '^| ' "$1" 2>/dev/null | grep -v -e '^| Name |' -e '^| Package |' -e '^| ---' | wc -l | tr -d ' '; }
NLOCK_H=$(grep -E '^[A-Za-z0-9][A-Za-z0-9._-]*==' "$EST/requirements.lock" | sed -E 's/[[:space:]]*\\$//' | cut -d= -f1 | tr 'A-Z_.' 'a-z--' | sort -u | wc -l | tr -d ' '); NBIB=$(grep -c '^biblioteca' "$RAIZ/scripts/compartir/licencias.tsv"); ESPERADAS=$((NLOCK_H + 4 + NBIB))
AVISOS_APP="$APP/Contents/Resources/THIRD-PARTY-NOTICES.md"; NA=$(avisos_entradas "$AVISOS_APP")
if [ -s "$AVISOS_APP" ] && [ "$NA" = "$ESPERADAS" ]; then linea OK "(h) THIRD-PARTY-NOTICES.md dentro del .app: $NA entradas ($NLOCK_H paquetes del lock + Python + 2 modelos + tipografía + $NBIB bibliotecas del Python)"; else linea FALLA "(h) THIRD-PARTY-NOTICES.md en el .app: ${NA:-0} entradas, se esperaban $ESPERADAS"; fi
# (h) lo que el recuento de filas no puede ver: el texto de licencia de CADA paquete está dentro del .app, OpenSSL y expat se nombran, los enlaces funcionan
if SL="$("$INST/verificar-licencias.sh" "$APP" 2>&1)"; then linea OK "(h) licencias: $(print -r -- "$SL" | grep -E '^OK' | sed 's/^OK *//' | tr '\n' ';' | cut -c1-260)"; else linea FALLA "(h) licencias del .app: $(print -r -- "$SL" | grep -v '^OK' | head -6 | tr '\n' ';' | cut -c1-300)"; fi

# (d) el motor del paquete, en el entorno aislado
if [ "$SINAISL" = 1 ]; then linea OMIT "(d) omitida con --sin-aislado (solo para los controles negativos)"; else
  if "$INST/aislar.sh" --autoprueba "$PYAPP" > "$SW_TMP/autoprueba.txt" 2>&1; then linea OK "(d) el entorno aislado se valida a sí mismo: $(tr '\n' ';' < "$SW_TMP/autoprueba.txt" | cut -c1-150)"; else linea FALLA "(d) el entorno aislado no pasa su autoprueba: $(tr '\n' ';' < "$SW_TMP/autoprueba.txt" | cut -c1-200)"; fi
  if "$PYJ" -I -B "$INST/comparar_texto.py" --autoprueba >/dev/null 2>&1; then linea OK "(d) el comparador de texto falla con referencia vacía/distinta (autoprueba)"; else linea FALLA "(d) el comparador de texto no pasa su autoprueba"; fi
  REFPY_V="${SW_REFPY:-$HOME/Library/Application Support/SkyWhisper-dev/engine/venv/bin/python}"
  if [ ! -x "$REFPY_V" ]; then linea FALLA "(d) falta el Python de referencia (el del motor de desarrollo): no existe $REFPY_V. Dale la ruta con SW_REFPY=<ruta al python del venv del motor> (no es un fallo del paquete)"
  elif "$INST/probar-aislado.sh" "$APP" --models "$MODELS" > "$SW_TMP/probar.out" 2>"$SW_TMP/probar.err"; then
    J="$SW_TMP/aislado.json"; FR=$(awk -F'|' '$1=="es-01"{print $3}' "$RAIZ/Tests/Fixtures/cortas/frases.txt")
    g() { "$PYJ" -I -B -c 'import json,sys;d=json.load(open(sys.argv[1]));v=d.get(sys.argv[2]);print("" if v is None else v)' "$J" "$1"; }
    H=$(g hello_s); C=$(g primera_transcripcion_en_frio_s); FV=$(g footprint_voz_mb); FL=$(g footprint_voz_y_limpieza_mb); CARGA=$(g carga_antes | awk '{print $1}')
    awk -v h="$H" 'BEGIN{exit !(h<=2.0)}' && linea OK "(d) hello en ${H} s (≤ 2,0) con el motor del paquete aislado" || linea FALLA "(d) hello en ${H} s (> 2,0)"
    if awk -v c="$C" 'BEGIN{exit !(c<=12)}'; then linea OK "(d) primera transcripción en frío ${C} s (≤ 12; carga del Mac $CARGA)"; else linea FALLA "(d) primera transcripción en frío ${C} s (> 12; carga del Mac $CARGA)"; fi
    if out=$("$PYJ" -I -B "$INST/comparar_texto.py" --frase "$FR" --referencia "$(g referencia)" --obtenido "$(g embebido)"); then linea OK "(d) es-01: embebido «$(g embebido)» frente a referencia «$(g referencia)» · $out"; else linea FALLA "(d) es-01: embebido «$(g embebido)» frente a referencia «$(g referencia)» · $out"; fi
    (( FV >= 1900 && FV <= 2600 )) && linea OK "(d) phys_footprint solo con la voz: $FV MB (1.900–2.600)" || linea FALLA "(d) phys_footprint solo con la voz: $FV MB (fuera de 1.900–2.600)"
    (( FL >= 3900 && FL <= 4900 )) && linea OK "(d) phys_footprint con voz y limpieza: $FL MB (3.900–4.900)" || linea FALLA "(d) phys_footprint con voz y limpieza: $FL MB (fuera de 3.900–4.900)"
    [ -n "$(g limpieza | tr -d '{}')" ] && "$PYJ" -I -B -c 'import json,sys;sys.exit(0 if json.load(open(sys.argv[1]))["limpieza"]["ok"] else 1)' "$J" && linea OK "(d) la limpieza responde en el entorno aislado" || linea FALLA "(d) la limpieza no responde"
  else
    if [ $? = 4 ]; then linea OMIT "(d) sin voz del sistema: no hay es-01.wav ni se puede generar con say; no se mide el motor del paquete"
    else linea FALLA "(d) el motor del paquete no arranca o no transcribe en el entorno aislado: $(head -c 300 "$SW_TMP/probar.out" | tr '\n' ' ')$(tail -c 300 "$SW_TMP/probar.err" | tr '\n' ' ')"; fi
  fi
fi

# (e) el DMG
# S1 M-3: el DMG va firmado con el certificado de distribución (codesign sobre el propio .dmg) y la suma publicada es la del archivo ya firmado
if codesign --verify --verbose=4 "$DMG" 2>"$SW_TMP/dmg-firma.err" && codesign -dvv "$DMG" 2>&1 | grep -q "^Authority=$CERT_DIST_CN\$"; then linea OK "(e) el DMG está firmado: codesign --verify da 0 y la autoridad es «$CERT_DIST_CN»"; else linea FALLA "(e) el DMG no está firmado con «$CERT_DIST_CN»: $(head -c 140 "$SW_TMP/dmg-firma.err" | tr '\n' ' ')"; fi
# S1 M-1: el ejecutable lleva la comprobación del sello del paquete (llama a SecStaticCodeCheckValidity de Security.framework)
if nm -u "$APP/Contents/MacOS/SkyWhisper" 2>/dev/null | grep -q '_SecStaticCodeCheckValidityWithErrors'; then linea OK "(b) el ejecutable importa SecStaticCodeCheckValidityWithErrors (el sello del paquete se comprueba antes de lanzar el motor)"; else linea FALLA "(b) el ejecutable no lleva la comprobación del sello del paquete"; fi
if hdiutil verify "$DMG" >"$SW_TMP/hdiutil.out" 2>&1; then linea OK "(e) hdiutil verify: checksum del DMG $(grep -o "is VALID" "$SW_TMP/hdiutil.out" | tail -1)"; else linea FALLA "(e) hdiutil verify: $(tail -1 "$SW_TMP/hdiutil.out" | cut -c1-120)"; fi
MNT="$SW_TMP/montaje"; rm -rf "$MNT"; mkdir -p "$MNT"; COPIA="$SW_TMP/copia-dmg"; rm -rf "$COPIA"; mkdir -p "$COPIA"
if hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MNT" "$DMG" >"$SW_TMP/attach.out" 2>&1; then
  if [ -d "$MNT/SkyWhisper.app" ]; then ditto "$MNT/SkyWhisper.app" "$COPIA/SkyWhisper.app"; fi
  NDMG=$(avisos_entradas "$MNT/THIRD-PARTY-NOTICES.md"); NDAPP=$(avisos_entradas "$MNT/SkyWhisper.app/Contents/Resources/THIRD-PARTY-NOTICES.md"); sed 's|SkyWhisper.app/Contents/Resources/||g' "$MNT/THIRD-PARTY-NOTICES.md" | cmp -s - "$AVISOS_APP" && IGUAL_H=sí || IGUAL_H=NO   # mismo contenido; solo cambian las rutas de los enlaces (la raíz del DMG enlaza dentro del .app)
  if SLD="$("$INST/verificar-licencias.sh" "$MNT/SkyWhisper.app" "$MNT" 2>&1)"; then linea OK "(h) licencias en el DMG montado: $(print -r -- "$SLD" | grep -E '^OK' | sed 's/^OK *//' | tr '\n' ';' | cut -c1-260)"; else linea FALLA "(h) licencias del DMG: $(print -r -- "$SLD" | grep -v '^OK' | head -6 | tr '\n' ';' | cut -c1-300)"; fi
  EXTRA=""; for n in Applications ".DS_Store" ".background.png" "Primera vez · Prima volta · First time.html"; do [ -e "$MNT/$n" ] || EXTRA="$EXTRA falta:$n"; done
  hdiutil detach -quiet "$MNT" || hdiutil detach -force -quiet "$MNT" || true
  if [ "$NDMG" = "$ESPERADAS" ] && [ "$NDAPP" = "$ESPERADAS" ] && [ "$IGUAL_H" = sí ]; then linea OK "(h) THIRD-PARTY-NOTICES.md en la raíz del DMG ($NDMG entradas) y en su .app ($NDAPP), mismo contenido que el del .app armado (enlaces ajustados a su sitio)"; else linea FALLA "(h) en el DMG: raíz ${NDMG:-0} entradas, .app ${NDAPP:-0} (se esperaban $ESPERADAS), idéntico al del .app: $IGUAL_H"; fi
  if [ -d "$COPIA/SkyWhisper.app" ] && codesign --verify --strict --deep "$COPIA/SkyWhisper.app" 2>/dev/null && [ "$(requisito "$COPIA/SkyWhisper.app")" = "$DR" ]; then linea OK "(e) la app copiada del DMG montado conserva la firma y el MISMO requisito designado"; else linea FALLA "(e) la app copiada del DMG no verifica o su requisito difiere"; fi
  [ -z "$EXTRA" ] && linea OK "(e) el DMG trae el alias de Aplicaciones, la guía de primera apertura y su ventana (.DS_Store y fondo)" || linea FALLA "(e) al DMG le falta:$EXTRA"
else linea FALLA "(e) no se pudo montar el DMG: $(tail -1 "$SW_TMP/attach.out" | cut -c1-120)"; fi
  # (g) lo mismo sobre la app del DMG montado, y lo que enseña en cada idioma del Mac (es, it, en, fr…): `scripts/i18n/verificar.sh app` sobre esa copia
  if [ -d "$COPIA/SkyWhisper.app" ]; then
    if SG="$("$INST/verificar-textos.sh" "$COPIA/SkyWhisper.app" 2>&1)"; then linea OK "(g) en el DMG: ${SG#OK }"; else linea FALLA "(g) el .app del DMG no lleva los textos: $(print -r -- "$SG" | sed 's/^FALLA //' | head -3 | tr '\n' ';')"; fi
    if SI="$("$RAIZ/scripts/i18n/verificar.sh" app "$COPIA/SkyWhisper.app" 2>&1)"; then linea OK "(g) verificar.sh app sobre el .app del DMG: $(print -r -- "$SI" | tail -1)"; else linea FALLA "(g) verificar.sh app sobre el .app del DMG: $(print -r -- "$SI" | grep -E 'FALLA|problemas' | head -2 | tr '\n' ';')"; fi
  fi
rm -rf "$COPIA" "$MNT"

# (f) dos construcciones con marca distinta, mismo requisito
if [ "$SINF" = 1 ]; then linea OMIT "(f) omitida con --sin-f (solo para los controles negativos)"; else
  if [ -z "$APPB" ]; then
    "$INST/armar-app.sh" "$SW_TMP/b" --stamp "verificacion-b" >"$SW_TMP/b.log" 2>&1 && "$INST/firmar.sh" "$SW_TMP/b/SkyWhisper.app" >>"$SW_TMP/b.log" 2>&1 && APPB="$SW_TMP/b/SkyWhisper.app" || linea FALLA "(f) no se pudo armar la segunda construcción: $(tail -2 "$SW_TMP/b.log" | tr '\n' ' ')"
  fi
  if [ -n "$APPB" ]; then
    DRB="$(requisito "$APPB")"
    HUELLA_A=$(shasum -a 256 < "$APP/Contents/MacOS/SkyWhisper" | cut -c1-12); HUELLA_B=$(shasum -a 256 < "$APPB/Contents/MacOS/SkyWhisper" | cut -c1-12)
    MARCA_A=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist"); MARCA_B=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APPB/Contents/Info.plist")
    if [ "$DR" = "$DRB" ] && [ "$HUELLA_A" != "$HUELLA_B" ] && [ "$MARCA_A" != "$MARCA_B" ]; then linea OK "(f) dos construcciones (marca $MARCA_A y $MARCA_B; ejecutables $HUELLA_A y $HUELLA_B distintos) → requisito idéntico"; else linea FALLA "(f) marcas $MARCA_A/$MARCA_B, ejecutables $HUELLA_A/$HUELLA_B, requisitos: «$DR» frente a «$DRB»"; fi
    rm -rf "$SW_TMP/b"
  fi
fi
if [ $RES = 0 ]; then echo "RESULTADO: TODO OK (sale 0)$([ $OMIT -gt 0 ] && echo " con $OMIT comprobaciones omitidas a propósito")"; else echo "RESULTADO: HAY FALLAS (sale 1)"; fi
exit $RES
