#!/bin/zsh
# Capa «pantallas» del instrumento i18n. Capturas SIN pantalla (NSHostingView, sin ventana, sin permisos, sin teclas, sin red ni sonido) de los apartados
# a 860 × 560 en es, en, it y pseudo, leídas con OCR (Vision, local): 0 frases cortadas y, en pseudo, 0 textos sin corchetes.
# Uso:  scripts/i18n/pantallas.sh [--apartados] [--idiomas "es en it pseudo"] [--solo <prefijo>] [--modo claro|oscuro] [--guardar]    (la matriz; por omisión --apartados, en claro)
#       scripts/i18n/pantallas.sh png corte|pseudo <imagen.png> --frases FILE [--idioma es]       (una imagen suelta: lo usan las pruebas de control)
# Compila la variante de desarrollo (-DSW_E2E) en .tmp/<carpeta>/pantallas y el lector de OCR. Las capturas se borran al acabar (--guardar las deja en .tmp).
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$RAIZ"
T="$RAIZ/.tmp/${RAIZ:t}/pantallas"; mkdir -p "$T"
PY=(python3 -I scripts/i18n/pantallas.py); PY_REG=(python3 -I scripts/i18n/registros-todos.py)

ocr_listo() { [ -x "$T/ocr" ] && [ "$T/ocr" -nt scripts/i18n/ocr.swift ] || { swiftc -O -o "$T/ocr" scripts/i18n/ocr.swift 2>&1 | grep -v warning || true; }; [ -x "$T/ocr" ] || { echo "pantallas: no se pudo compilar el lector de OCR"; exit 2; }; }

# El inventario de las capturas no puede depender de la hora a la que se corre la matriz: en `seedExtra` el único «ahora» que vale es el de la medianoche de hoy.
guardia_hora() {
  local f="${1:-Sources/SkyWhisper/Capturas.swift}" malas
  malas="$(awk '/func seedExtra/,/^    }$/' "$f" | grep -nE 'Date\(\)|now\b' | grep -v 'startOfDay(for: Date())' || true)"
  [ -z "$malas" ] || { echo "pantallas: el inventario depende de la hora del día (seedExtra usa «ahora»): $malas"; return 1; }
}
if [ "${1:-}" = "guardia-hora" ]; then guardia_hora "${2:-}"; exit $?; fi
guardia_hora || exit 2

if [ "${1:-}" = "png" ]; then
  modo="$2"; png="$3"; shift 3; ocr_listo
  "$T/ocr" "$png" > "$T/una.ocr"
  exec $PY "$modo" --ocr "$T/una.ocr" "$@"
fi

IDIOMAS="es en it pseudo"; SOLO=""; GUARDAR=""; MODO="claro"
while [ $# -gt 0 ]; do case "$1" in
  --apartados) ;; --idiomas) IDIOMAS="$2"; shift ;; --solo) SOLO="$2"; shift ;; --guardar) GUARDAR=1 ;;
  --modo) MODO="$2"; [[ "$MODO" == claro || "$MODO" == oscuro ]] || { echo "pantallas: --modo es claro u oscuro"; exit 64; }; shift ;;
  *) echo "pantallas: opción desconocida $1"; exit 64 ;; esac; shift; done

df -h / | awk 'NR==2{print "pantallas: disco libre " $4}'
echo "pantallas: compilando la variante de desarrollo (-DSW_E2E)…"
swift build -Xswiftc -DSW_E2E --scratch-path "$T/build" > "$T/build.log" 2>&1 || { tail -15 "$T/build.log"; echo "pantallas: no compila"; exit 2; }
BIN="$T/build/debug/SkyWhisper"; ocr_listo
C="$T/capt"; rm -rf "$C"; mkdir -p "$C"
mkdir -p "$T/casa-con/Library/Application Support/WhisperMax" "$T/casa-sin"      # las dos casas de «Traer mis datos…»: con y sin carpeta de WhisperMax (vacía: solo hace falta que exista)

# nombre | argumentos de `capturar` (sin --datos, --salida, --idioma, --claves, --ancho, --alto, --escala: los pone esta función).
# P5F3a: «@b …» = `capturar-bienvenida` (la ventana de la bienvenida, a su tamaño real de 640 × 540, sin --datos);
#        «@i …» = `capturar-importar` (Ajustes a 860 × 560 con la caja «Datos de WhisperMax»);
#        «@m …» = el menú de la barra volcado como texto (`capturar --menu`) y comprobado con `pantallas.py menu` (un menú no se corta: se mira que cada título esté en el idioma).
PANTALLAS=(
  "inicio|--seccion home --inventar"
  "inicio-vacio|--seccion home"
  "inicio-permiso|--seccion home --inventar --faltan-permisos"
  "inicio-preparando|--seccion home --motor preparando"
  "inicio-motor|--seccion home --motor cerrado"
  "inicio-alterado|--seccion home --motor alterado"
  "inicio-cinta|--seccion home --inventar --cinta 42"
  # Inicio con un día de uso (98 dictados: el resumen ocupa tres líneas en inglés) y con una jornada larga (400 dictados, 229 min). Sin frases cortadas a 860 × 560.
  "inicio-uso|--seccion home --inventar --uso normal"
  "inicio-jornada|--seccion home --inventar --uso larga"
  "bienvenida-1|@b --paso 1"
  "bienvenida-1-ligero|@b --paso 1 --memoria 8"
  "bienvenida-1-disco|@b --paso 1 --disco-libre-gb 1"
  "bienvenida-2-voz|@b --paso 2 --descarga voz"
  "bienvenida-2-ligero|@b --paso 2 --memoria 8 --descarga limpieza"
  "bienvenida-2-pausa|@b --paso 2 --descarga pausa"
  "bienvenida-2-sin-red|@b --paso 2 --descarga sin-red"
  "bienvenida-2-error|@b --paso 2 --descarga error"
  "bienvenida-2-lista|@b --paso 2 --descarga lista"
  "bienvenida-3|@b --paso 3"
  "bienvenida-3-ninguno|@b --paso 3 --permisos ninguno"
  "bienvenida-4|@b --paso 4"
  "bienvenida-4-escuchando|@b --paso 4 --tecla escuchando"
  "bienvenida-5-espera|@b --paso 5"
  "bienvenida-5-limpieza|@b --paso 5 --descarga limpieza"
  "bienvenida-5-lista|@b --paso 5 --descarga lista"
  "bienvenida-6-listo|@b --paso 6 --permisos todos --descarga lista"
  "bienvenida-6-casi|@b --paso 6 --permisos mixto"
  "bienvenida-6-importar-inicio|@b --paso 6 --permisos todos --descarga lista --importar inicio"
  "bienvenida-6-importar-vista-previa|@b --paso 6 --permisos todos --descarga lista --importar vista-previa"
  "bienvenida-6-importar-trayendo|@b --paso 6 --permisos todos --descarga lista --importar trayendo"
  "bienvenida-6-importar-hecho|@b --paso 6 --permisos todos --descarga lista --importar hecho"
  "bienvenida-6-importar-rechazado|@b --paso 6 --permisos todos --descarga lista --importar rechazado"
  # «Traer mis datos de WhisperMax»: el final (hecho) con WhisperMax abierta o cerrada y la tecla de SkyWhisper igual o distinta (las 4 combinaciones; la 1.ª es la de arriba), y la bienvenida sin carpeta de WhisperMax (sin tarjeta)
  "bienvenida-6-importar-hecho-cerrada|@b --paso 6 --permisos todos --descarga lista --importar hecho --wm-abierta no"
  "bienvenida-6-importar-hecho-otra|@b --paso 6 --permisos todos --descarga lista --importar hecho --misma-tecla no"
  "bienvenida-6-importar-hecho-cerrada-otra|@b --paso 6 --permisos todos --descarga lista --importar hecho --wm-abierta no --misma-tecla no"
  "bienvenida-6-importar-ausente|@b --paso 6 --permisos todos --descarga lista --importar inicio --sin-carpeta"
  "menu|@m"
  "menu-permiso|@m --faltan-permisos"
  "menu-preparando|@m --motor preparando"
  "salir|--salir"
  "traslocado|--traslocado"
  "dic-palabras|--seccion dictionary --aprendidas"
  "dic-reemplazos|--pestana reemplazos --aprendidas"
  "dic-voz|--pestana voz --aprendidas"
  "dic-vacio|--seccion dictionary"
  "ajustes|--seccion settings"
  "ajustes-escuchando|--seccion settings --ajustes-estado escuchando"
  "ajustes-rechazada|--seccion settings --ajustes-estado rechazada"
  "ajustes-f5|--seccion settings --ajustes-estado f5"
  "ajustes-aprobacion|--seccion settings --ajustes-estado aprobacion"
  "ajustes-importar-inicio|@i --fase inicio"
  "ajustes-importar-vista-previa|@i --fase vista-previa"
  "ajustes-importar-trayendo|@i --fase trayendo"
  "ajustes-importar-hecho|@i --fase hecho"
  "ajustes-importar-rechazado|@i --fase rechazado"
  "ajustes-importar-ausente|@i --fase inicio --sin-carpeta"
  "registros|--seccion logs"
  # Registros con UNA línea por cada código del catálogo, en tres capturas de 860 de ancho y 1300 de alto (una sola, muy alta, estropea la letra para el OCR): ninguna frase puede salir cortada.
  "registros-todos-1|--seccion logs"
  "registros-todos-2|--seccion logs"
  "registros-todos-3|--seccion logs"
  # Estilo y la ficha de la Biblioteca se desplazan: se captura la página entera (alto 1500, ancho 860) para que el borde de la ventana no parta una frase a medias.
  "estilo|--seccion style --inventar --alto 1500"
  "estilo-anterior|--seccion style --estilo whisper --alto 1500"
  "estilo-propia|--seccion style --estilo usuario --alto 1500"
  "estilo-lenta|--seccion style --estilo lenta --alto 1500"
  "estilo-sin-modelo|--seccion style --estilo sin-modelo --alto 1500"
  "biblioteca|--seccion library --inventar"
  "biblioteca-vacia|--seccion library"
  "biblioteca-sin-resultados|--seccion library --inventar --buscar zzqxk"
  "biblioteca-fechas|--seccion library --inventar --fechas ayer"
  "biblioteca-editar|--seccion library --inventar --editar"
  "biblioteca-corregida|--seccion library --inventar --corregida"
  "biblioteca-pendiente|--seccion library --inventar --fila pendiente"
  "biblioteca-silencio|--seccion library --inventar --fila silencio"
  "biblioteca-campo|--seccion library --inventar --fila campo"
  "biblioteca-portapapeles|--seccion library --inventar --fila portapapeles"
  "biblioteca-recuperada|--seccion library --inventar --fila recuperada"
  "biblioteca-nombres|--seccion library --inventar --fila nombres"
  "biblioteca-mezclada|--seccion library --inventar --fila mezclada"
  "biblioteca-antigua|--seccion library --inventar --fila antigua"
  "avisos|--seccion settings --aviso"
  "motor-modelo|--seccion settings --motor modelo --faltan-permisos"
  "motor-reiniciando|--seccion settings --motor reiniciando"
  "motor-cerrado|--seccion settings --motor cerrado"
  "pildora-aprendi|--pildora aprendi"
  "pildora-escuchando|--pildora escuchando"
  "pildora-manos-libres|--pildora manos-libres"
  "pildora-procesando|--pildora procesando"
  "pildora-pegado|--pildora pegado"
  "pildora-portapapeles|--pildora portapapeles"
  "pildora-sin-voz|--pildora sin-voz"
  "pildora-campo-seguro|--pildora campo-seguro"
  "pildora-error|--pildora error"
)
total=0; malas=0; frases_vistas=0; cortadas=0; sincorchetes=0; fallos=0
printf "%-24s" "pantalla"; for l in ${=IDIOMAS}; do printf "%-12s" "$l"; done; echo
for p in $PANTALLAS; do
  nombre="${p%%|*}"; args="${p#*|}"
  [ -n "$SOLO" ] && [[ "$nombre" != ${SOLO}* ]] && continue
  printf "%-24s" "$nombre"
  for l in ${=IDIOMAS}; do
    base="$C/$nombre-$l"; rm -rf "$base.datos"
    medidas=(--ancho 860 --alto 560)
    if [[ "$nombre" == registros-todos-* ]]; then      # el archivo de registro de prueba (un tercio de los códigos por captura) y una ventana de 860 × 1300 con espacio para todas sus filas
      $PY_REG "$base.datos" "${nombre##*-}" 3 > "$base.reg" || { printf "%-12s" "NO-DATOS"; fallos=$((fallos+1)); continue; }
      medidas=(--ancho 860 --alto 1300)
    fi
    [[ "$nombre" == pildora-* || "$nombre" == salir || "$nombre" == traslocado ]] && medidas=()
    if [[ "$args" == @m* ]]; then
      # el menú: texto, no imagen. `capturar --menu` lo vuelca; `pantallas.py menu` mira que cada título esté en el idioma (y, en pseudo, entre corchetes)
      if ! "$BIN" capturar --datos "$base.datos" --salida "$base.png" --idioma "$l" --claves "$base.claves" ${=args#@m} --menu > "$base.menu" 2> "$base.log"; then
        printf "%-12s" "NO-CAPTURA"; fallos=$((fallos+1)); continue; fi
      total=$((total+1))
      salida="$($PY menu --volcado "$base.menu" --idioma "$l" 2>&1)" && rc=0 || rc=$?
      v=$(print -r -- "$salida" | sed -n 's/.*· \([0-9]*\) títulos.*/\1/p'); frases_vistas=$((frases_vistas+${v:-0}))
      n=$(print -r -- "$salida" | grep -c '^pantallas: menú' || true)
      if [ "$l" = "pseudo" ]; then sincorchetes=$((sincorchetes+n)); else cortadas=$((cortadas+n)); fi
      [ $rc -eq 0 ] && printf "%-12s" "ok(${v:-0})" || { printf "%-12s" "$n mal"; malas=$((malas+1)); print -r -- "$salida" | grep '^pantallas: menú' | sed "s/^/   [$nombre $l] /" >> "$T/hallazgos.txt"; }
      continue
    fi
    # «Traer mis datos…»: la casa de la orden (CFFIXED_USER_HOME) decide si hay carpeta de WhisperMax; `--sin-carpeta` usa una casa vacía.
    # Las demás pantallas van SIEMPRE con la casa vacía: que la Mac donde corre tenga o no esa carpeta no cambia ninguna captura (el inventario no depende de la máquina).
    casa=(env CFFIXED_USER_HOME="$T/casa-sin"); [[ "$args" == *--importar* || "$args" == @i* ]] && casa=(env CFFIXED_USER_HOME="$([[ "$args" == *--sin-carpeta* ]] && echo "$T/casa-sin" || echo "$T/casa-con")")
    if [[ "$args" == @i* ]]; then
      if ! $casa "$BIN" capturar-importar --salida "$base.png" --idioma "$l" --claves "$base.claves" --escala 2 --modo "$MODO" ${=args#@i} > "$base.log" 2>&1; then
        printf "%-12s" "NO-CAPTURA"; fallos=$((fallos+1)); continue; fi
    elif [[ "$args" == @b* ]]; then
      if ! $casa "$BIN" capturar-bienvenida --salida "$base.png" --idioma "$l" --claves "$base.claves" --escala 2 --modo "$MODO" ${=args#@b} > "$base.log" 2>&1; then
        printf "%-12s" "NO-CAPTURA"; fallos=$((fallos+1)); continue; fi
    elif ! $casa "$BIN" capturar --datos "$base.datos" --salida "$base.png" --idioma "$l" --claves "$base.claves" --instruccion "$base.instr" --escala 2 --modo "$MODO" $medidas ${=args} > "$base.log" 2>&1; then
      printf "%-12s" "NO-CAPTURA"; fallos=$((fallos+1)); continue; fi
    "$T/ocr" "$base.png" > "$base.ocr"
    total=$((total+1))
    if [ "$l" = "pseudo" ]; then
      awk -F'|' -v n="$nombre" '$1==n {print $2}' scripts/i18n/pantallas-fase3.txt > "$base.f3"      # lo de otros dueños que vale SOLO en esta pantalla
      salida="$($PY pseudo --ocr "$base.ocr" --claves "$base.claves" --texto-ok "$base.instr" --datos "scripts/i18n/pantallas-datos.txt,$base.f3" 2>&1)" && rc=0 || rc=$?
      n=$(print -r -- "$salida" | grep -c '^pantallas: sin corchetes' || true); sincorchetes=$((sincorchetes+n))
      [ $rc -eq 0 ] && printf "%-12s" "ok" || { printf "%-12s" "$n sin []"; malas=$((malas+1)); print -r -- "$salida" | grep '^pantallas: sin' | sed "s/^/   [$nombre pseudo] /" >> "$T/hallazgos.txt"; }
    else
      salida="$($PY corte --ocr "$base.ocr" --idioma "$l" --claves "$base.claves" 2>&1)" && rc=0 || rc=$?
      v=$(print -r -- "$salida" | sed -n 's/.*· \([0-9]*\) frases pintadas.*/\1/p'); frases_vistas=$((frases_vistas+${v:-0}))
      n=$(print -r -- "$salida" | grep -c '^pantallas: cortada' || true); cortadas=$((cortadas+n))
      [ $rc -eq 0 ] && printf "%-12s" "ok(${v:-0})" || { printf "%-12s" "$n cortadas"; malas=$((malas+1)); print -r -- "$salida" | grep '^pantallas: cortada' | sed "s/^/   [$nombre $l] /" >> "$T/hallazgos.txt"; }
    fi
  done; echo
done
[ -f "$T/hallazgos.txt" ] && { echo "--- hallazgos"; cat "$T/hallazgos.txt"; rm -f "$T/hallazgos.txt"; }
echo "pantallas: $total capturas leídas ($frases_vistas frases pintadas comprobadas) · $cortadas frases cortadas · $sincorchetes textos sin corchetes en pseudo · $fallos capturas que no se hicieron"
[ -n "$GUARDAR" ] || rm -rf "$C"
(( malas == 0 && fallos == 0 )) || exit 1
