#!/bin/zsh
# probar-aislado.sh <app> [--models <carpeta Models>] [--referencia-py <python de desarrollo>] [--salida <json>]
# Arranca el ayudante DEL PAQUETE en el entorno aislado (sin red, sin leer lo instalado a mano) y mide: hello, primera transcripción en frío
# de es-01.wav, memoria con solo la voz y con voz + limpieza; y transcribe el mismo audio con el motor de desarrollo (referencia).
# Escribe un JSON con todo (lo lee verificar-instalable.sh). Sale 2 si el ayudante del paquete no arranca.
set -e
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
APP="${1:?ruta del .app}"; shift
MODELS="${SW_MODELOS:-$HOME/Library/Application Support/SkyWhisper-dev/Models}"; REFPY="${SW_REFPY:-$HOME/Library/Application Support/SkyWhisper-dev/engine/venv/bin/python}"; SAL="$SW_TMP/aislado.json"
while [ $# -gt 0 ]; do case "$1" in --models) MODELS="$2"; shift ;; --referencia-py) REFPY="$2"; shift ;; --salida) SAL="$2"; shift ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
E="$APP/Contents/Resources/Engine"; PYAPP="$E/python/bin/python3.12"; WAV="$RAIZ/Tests/Fixtures/cortas/es-01.wav"
if [ ! -f "$WAV" ]; then   # los audios de prueba no se reparten (voces del sistema): se hace es-01 con `say`; sin voz del sistema, sale 4 diciéndolo
  WAV="$SW_TMP/es-01.wav"; FRASE_01="$(awk -F'|' '$1=="es-01"{print $3}' "$RAIZ/Tests/Fixtures/cortas/frases.txt")"
  { say -v "Mónica" -o "$SW_TMP/es-01.aiff" "$FRASE_01" && afconvert -f WAVE -d LEI16@16000 -c 1 "$SW_TMP/es-01.aiff" "$WAV"; } >/dev/null 2>&1 || { echo "sin voz del sistema: no se puede generar es-01.wav (falta say, afconvert o la voz Mónica)"; exit 4; }
fi
CLI="$RAIZ/scripts/instalable/cliente_motor.py"; PYCLI="${SW_PY_CLIENTE:-$PYAPP}"
[ -x "$PYAPP" ] || { echo "no hay Python embebido en $E"; exit 2; }
[ -x "$REFPY" ] || { echo "falta el Python de referencia (el del motor de desarrollo): no existe $REFPY. Dale la ruta con SW_REFPY=<ruta al python del venv del motor> (o --referencia-py)."; exit 2; }
[ -x "$PYCLI" ] || PYCLI=/usr/bin/true
# el cliente corre FUERA del entorno aislado con el Python del paquete (nunca /usr/bin/python3)
CARGA_ANTES="$(carga)"; esperar_memoria 6
echo "$(hora) referencia (motor de desarrollo, fuera del aislamiento)…" >&2
"$PYAPP" -I -B "$CLI" --whisper-model "$MODELS/whisper-large-v3-turbo" --warm --wav "$WAV" -- "$REFPY" -I -B "$RAIZ/Engine/skywhisper_engine.py" --no-watch > "$SW_TMP/ref.json" 2>"$SW_TMP/ref.err" || { echo "la referencia no arrancó: $(tail -c 300 "$SW_TMP/ref.err")"; exit 3; }
echo "$(hora) motor embebido, solo la voz, en frío (carga $(carga))…" >&2
set +e
"$PYAPP" -I -B "$CLI" --whisper-model "$MODELS/whisper-large-v3-turbo" --wav "$WAV" --footprint -- \
  "$INST/aislar.sh" "$PYAPP" -I -B "$E/skywhisper_engine.py" --no-watch > "$SW_TMP/voz.json" 2>"$SW_TMP/voz.err"; RC=$?
set -e
if [ $RC -ne 0 ]; then cat "$SW_TMP/voz.json"; exit 2; fi
esperar_memoria 6
echo "$(hora) motor embebido, voz y limpieza…" >&2
"$PYAPP" -I -B "$CLI" --whisper-model "$MODELS/whisper-large-v3-turbo" --clean-model "$MODELS/qwen3-4b-instruct-2507-4bit" --wav "$WAV" \
  --clean-texto "eh bueno nos vemos mañana a las diez" --footprint -- "$INST/aislar.sh" "$PYAPP" -I -B "$E/skywhisper_engine.py" --no-watch > "$SW_TMP/limpieza.json" 2>"$SW_TMP/limpieza.err" || { echo "limpieza no arrancó"; exit 2; }
"$PYAPP" -I -B - "$SW_TMP/ref.json" "$SW_TMP/voz.json" "$SW_TMP/limpieza.json" "$CARGA_ANTES" "$(carga)" > "$SAL" <<'PY'
import json, sys
r, v, c = (json.load(open(p)) for p in sys.argv[1:4])
print(json.dumps({"referencia": r["transcripciones"][0]["texto"], "embebido": v["transcripciones"][0]["texto"], "hello_s": v["hello_s"],
  "primera_transcripcion_en_frio_s": v["transcripciones"][0]["total_s"], "footprint_voz_mb": v.get("footprint_voz_mb"),
  "footprint_voz_y_limpieza_mb": c.get("footprint_voz_y_limpieza_mb"), "limpieza": c.get("clean"), "versions": v.get("versions"),
  "carga_antes": sys.argv[4], "carga_despues": sys.argv[5]}, ensure_ascii=False))
PY
cat "$SAL"
