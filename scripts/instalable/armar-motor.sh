#!/bin/zsh
# armar-motor.sh <carpeta Engine de destino> [--ruedas <macOS>] [--sin-recorte]
# Arma el motor embebido: Python autónomo (huella fijada) + los paquetes de Engine/requirements.lock instalados con las ruedas de macOS 14.0
# (no las del Mac que arma, /Premisa 3) + todos los Engine/*.py y el lock del checkout (sin lista fija de archivos).
# Va en <destino>/python (el intérprete y sus paquetes) y <destino>/*.py. Sin bytecode: el recorte va ANTES de firmar.
# --ruedas 27.0 : solo para la medida y el control negativo (arma con las ruedas del Mac).
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
DEST="${1:?carpeta Engine de destino}"; shift
RUEDAS="$MACOS_MIN"; RECORTE=1
while [ $# -gt 0 ]; do case "$1" in --ruedas) RUEDAS="$2"; shift ;; --sin-recorte) RECORTE=0 ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
LIBRE_GIB=$(( $(libre_kb) / 1024 / 1024 ))
(( LIBRE_GIB >= DISCO_MIN_LIBRE_GIB )) || fallar "disco: ${LIBRE_GIB} GiB libres < ${DISCO_MIN_LIBRE_GIB}: no se arma"
command -v uv >/dev/null || fallar "falta uv (solo para armar; el usuario final no lo necesita)"

# 1) Python autónomo, con su huella
mkdir -p "$CACHE"; TGZ="$CACHE/$PY_ARCHIVO"
if [ ! -f "$TGZ" ] || [ "$(shasum -a 256 < "$TGZ" | cut -d' ' -f1)" != "$PY_SHA256" ]; then
  rm -f "$TGZ"; curl -fsSL --retry 3 -m 600 -o "$TGZ.parcial" "$PY_URL"; mv "$TGZ.parcial" "$TGZ"
fi
[ "$(shasum -a 256 < "$TGZ" | cut -d' ' -f1)" = "$PY_SHA256" ] || { rm -f "$TGZ"; fallar "la huella del Python autónomo no coincide: no se usa"; }
rm -rf "$DEST"; mkdir -p "$DEST"; DEST="$(cd "$DEST" && pwd)"
X="$(mktemp -d "$SW_TMP/py.XXXXXX")"; tar xzf "$TGZ" -C "$X"; mv "$X/python" "$DEST/python"; rmdir "$X"
PY="$DEST/python/bin/python3.12"; SP="$DEST/python/lib/python3.12/site-packages"
[ "$("$PY" -c 'import sys;print("%d.%d.%d"%sys.version_info[:3])')" = "$PY_VERSION" ] || fallar "el Python extraído no es el $PY_VERSION"

# 2) paquetes del lock, con hash, con las ruedas de macOS $RUEDAS
rm -rf "$SP"; mkdir -p "$SP"
MACOSX_DEPLOYMENT_TARGET="$RUEDAS" uv pip install --python "$PY" --target "$SP" --no-deps --require-hashes \
  --python-platform aarch64-apple-darwin -r "$RAIZ/Engine/requirements.lock" >"$SW_TMP/uv-instalar.log" 2>&1 || { tail -5 "$SW_TMP/uv-instalar.log"; fallar "uv no pudo instalar el lock"; }

# 2b) licencias: las ruedas de kernels, mlx_whisper, sentencepiece y tokenizers no traen ningún texto. El de su versión fijada vive en
#     scripts/instalable/licencias/<paquete>-<versión>/ y se pone en su propio *.dist-info/licenses/ (fallo si ese paquete/versión ya no está en el lock).
for d in "$RAIZ"/scripts/instalable/licencias/*-[0-9]*/; do
  n="$(basename "$d")"; [ -d "$SP/$n.dist-info" ] || fallar "licencias/$n no corresponde a ningún paquete instalado (¿cambió la versión en el lock?)"
  mkdir -p "$SP/$n.dist-info/licenses"; cp "$d/LICENSE" "$SP/$n.dist-info/licenses/LICENSE"
done

# 3) el código del ayudante: TODOS los .py del checkout y el lock
cp "$RAIZ"/Engine/*.py "$DEST/"; cp "$RAIZ/Engine/requirements.lock" "$DEST/requirements.lock"

# 4) recorte seguro (medido en el plano): lo que no se importa en ejecución. NO se toca transformers/models ni mlx.metallib.
if [ "$RECORTE" = 1 ]; then
  cd "$DEST/python"
  rm -rf include share lib/tcl* lib/tk* lib/itcl* lib/thread* lib/Tix* lib/libtcl* lib/libtk* lib/pkgconfig lib/python3.12/{idlelib,ensurepip,test,tkinter,turtledemo,lib2to3,config-3.12-darwin} \
         lib/python3.12/lib-dynload/_tkinter* bin/{2to3*,idle*,pip*,pydoc*,*-config}
  rm -rf "$SP/bin" "$SP/build" "$SP/mlx/include" "$SP/mlx/share" "$SP"/{pip*,setuptools*,pkg_resources*,_distutils_hack*}
  find "$SP/numpy" -type d -name tests -prune -exec rm -rf {} +
fi
find "$DEST" -name '__pycache__' -type d -prune -exec rm -rf {} +
find "$DEST" -name '.DS_Store' -delete
# uv deja `site-packages/.lock` vacío y con escritura para todos; dentro del paquete firmado no debe haber nada que otro usuario pueda escribir
rm -f "$SP/.lock"; chmod -R o-w "$DEST"
echo "motor: $DEST ($(du -sm "$DEST" | cut -f1) MB, ruedas macOS $RUEDAS, Python $PY_VERSION)"
