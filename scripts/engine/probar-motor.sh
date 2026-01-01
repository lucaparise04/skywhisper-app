#!/bin/zsh
# Pruebas del ayudante en Python (sustituto de mlx_whisper.timing) con el intérprete del entorno recortado.
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
source "$RAIZ/scripts/lib/comun.sh"
PY="${SW_PYTHON:-$DEV_DIR/engine/venv/bin/python}"
export PYTHONDONTWRITEBYTECODE=1
"$PY" -I -B "$RAIZ/Tests/Engine/test_timing_stub.py" "$@" || exit $?
"$PY" -I -B "$RAIZ/Tests/Engine/test_cleaning.py" "$@" || exit $?
"$PY" -I -B "$RAIZ/Tests/Engine/test_idiomas.py" "$@" || exit $?
"$PY" -I -B "$RAIZ/Tests/Engine/test_fast.py" "$@" || exit $?
"$PY" -I -B "$RAIZ/Tests/Engine/test_cola.py" "$@"
