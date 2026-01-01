#!/bin/zsh
# Crea el entorno recortado del ayudante (CPython 3.12.16 con uv, ruedas fijadas con hash, sin torch/numba/scipy)
# y COPIA el modelo de Whisper desde la caché global de Hugging Face (nada se mueve, nada se descarga).
# Uso: scripts/engine/instalar.sh [--recrear] [--offline] [--datos <carpeta>]
set -e
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
RECREAR=0; OFFLINE=""
while [ $# -gt 0 ]; do case "$1" in
  --recrear) RECREAR=1 ;; --offline) OFFLINE="--offline" ;; --datos) SW_DATOS="$2"; shift ;;
  *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
source "$RAIZ/scripts/lib/comun.sh"

# Contrato §3: con menos de 25 GiB libres no se instala ni se copia nada.
LIBRE_GIB=$(( $(libre_kb) / 1024 / 1024 ))
if (( LIBRE_GIB < DISCO_MIN_LIBRE_GIB )); then echo "DISCO: ${LIBRE_GIB} GiB libres < ${DISCO_MIN_LIBRE_GIB}: no se instala"; exit 3; fi

mkdir -p "$DEV_DIR/engine" "$DEV_DIR/Models" "$DEV_DIR/logs"; chmod 700 "$DEV_DIR"
VENV="$DEV_DIR/engine/venv"
[ "$RECREAR" = 1 ] && rm -rf "$VENV"
if [ ! -x "$VENV/bin/python" ]; then
  uv venv --python 3.12.16 "$VENV" >/dev/null
  uv pip install --python "$VENV/bin/python" $OFFLINE --no-deps --require-hashes -r "$RAIZ/Engine/requirements.lock"
fi

# Sin bytecode compilado: pesa 6,6 MB y el ayudante corre con PYTHONDONTWRITEBYTECODE=1 (peso del entorno).
find "$VENV/lib" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null || true

# Modelo de Whisper: copia (clon APFS si se puede) de la caché global; solo si falta.
DEST="$DEV_DIR/Models/whisper-large-v3-turbo"
if [ ! -f "$DEST/weights.safetensors" ]; then
  SNAP=$(ls -d "$HOME"/.cache/huggingface/hub/models--mlx-community--whisper-large-v3-turbo/snapshots/*(N[1]))
  [ -f "$SNAP/weights.safetensors" ] || { echo "no está el modelo en la caché de Hugging Face: $SNAP"; exit 4; }
  mkdir -p "$DEST"
  cp -c "$SNAP/config.json" "$DEST/config.json"
  cp -c "$SNAP/weights.safetensors" "$DEST/weights.safetensors.parcial" && mv "$DEST/weights.safetensors.parcial" "$DEST/weights.safetensors"
fi
echo "entorno: $(du -sk "$VENV" | cut -f1) KiB · modelo: $(du -sk "$DEST" | cut -f1) KiB"
