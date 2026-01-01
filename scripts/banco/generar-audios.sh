#!/bin/bash
# Genera los 49 audios de prueba de Tests/Fixtures (20 en silencio/ y 29 en cortas/) con scripts/banco/generar_silencio.py.
# Uso: scripts/banco/generar-audios.sh [carpeta Tests/Fixtures]     (por omisión, la del repositorio)
# Hacen falta `say` y `afconvert` (de macOS) y Python con numpy: usa `python3` si ya lo tiene, o el del motor de desarrollo
# (`SW_PY_AUDIOS=<python>` fuerza otro). Sale 3 diciendo por qué si falta algo: las pruebas que los usan se saltan solas.
set -euo pipefail
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
DEST="${1:-$RAIZ/Tests/Fixtures}"
for c in say afconvert; do command -v "$c" >/dev/null || { echo "sin voz del sistema: falta $c (solo existe en macOS); los audios de prueba no se generan" >&2; exit 3; }; done
PY=""
for c in "${SW_PY_AUDIOS:-}" python3 "$HOME/Library/Application Support/SkyWhisper-dev/engine/venv/bin/python"; do
  [ -n "$c" ] && command -v "$c" >/dev/null 2>&1 && "$c" -c 'import numpy' >/dev/null 2>&1 && { PY="$c"; break; }
done
[ -n "$PY" ] || { echo "sin numpy: instálalo en tu Python (pip install numpy) o indica otro con SW_PY_AUDIOS=<python>; los audios de prueba no se generan" >&2; exit 3; }
"$PY" -I "$RAIZ/scripts/banco/generar_silencio.py" "$DEST" >/dev/null
N=$(find "$DEST/silencio" "$DEST/cortas" -name '*.wav' | wc -l | tr -d ' ')
echo "audios de prueba: $N archivos en $DEST"
