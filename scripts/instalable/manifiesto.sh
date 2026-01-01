#!/bin/zsh
# manifiesto.sh [--verificar] [--models <carpeta Models>]
# Genera assets/modelos/Models.json: por cada archivo de los dos modelos, su tamaño y su SHA-256 (solo datos públicos), con la revisión
# de Hugging Face fijada. Se calcula sobre la carpeta local de solo lectura (no se baja nada). Las huellas de los 3 archivos grandes se
# comparan con las que dio la API de Hugging Face el 16-dic (lfs.sha256, en el plano). --verificar compara Models.json con los archivos.
set -e
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
MODELS="${SW_MODELOS:-$HOME/Library/Application Support/SkyWhisper-dev/Models}"; VER=0
while [ $# -gt 0 ]; do case "$1" in --verificar) VER=1 ;; --models) MODELS="$2"; shift ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
J="$RAIZ/assets/modelos/Models.json"
declare -A REV REPO ARCH
REV[whisper-large-v3-turbo]="a4aaeec0636e6fef84abdcbe3544cb2bf7e9f6fb"; REPO[whisper-large-v3-turbo]="mlx-community/whisper-large-v3-turbo"
ARCH[whisper-large-v3-turbo]="config.json weights.safetensors"
REV[qwen3-4b-instruct-2507-4bit]="50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b"; REPO[qwen3-4b-instruct-2507-4bit]="mlx-community/Qwen3-4B-Instruct-2507-4bit"
ARCH[qwen3-4b-instruct-2507-4bit]="added_tokens.json chat_template.jinja config.json generation_config.json merges.txt model.safetensors model.safetensors.index.json special_tokens_map.json tokenizer.json tokenizer_config.json vocab.json"
# Huellas publicadas por la API de Hugging Face (prefijos, leídas el 16-dic; ver el plano, Premisa 2)
declare -A LFS; LFS[whisper-large-v3-turbo/weights.safetensors]="951ed3fc1203e6a6"; LFS[qwen3-4b-instruct-2507-4bit/model.safetensors]="2a73c6c24860"; LFS[qwen3-4b-instruct-2507-4bit/tokenizer.json]="aeb13307a71a"
calcular() {   # imprime el JSON
  local primero=1; echo '{"schemaVersion":1,"origen":"huggingface.co","modelos":['
  for m in whisper-large-v3-turbo qwen3-4b-instruct-2507-4bit; do
    [ $primero = 1 ] || echo ","; primero=0
    echo "{\"id\":\"$m\",\"repo\":\"${REPO[$m]}\",\"revision\":\"${REV[$m]}\",\"archivos\":["
    local p=1; for f in ${=ARCH[$m]}; do
      [ -f "$MODELS/$m/$f" ] || { echo "falta $MODELS/$m/$f" >&2; return 1; }
      local h=$(shasum -a 256 "$MODELS/$m/$f" | cut -d' ' -f1) t=$(stat -f %z "$MODELS/$m/$f")
      [ -n "${LFS[$m/$f]}" ] && [[ "$h" != ${LFS[$m/$f]}* ]] && { echo "la huella de $m/$f ($h) no coincide con la de Hugging Face (${LFS[$m/$f]}…)" >&2; return 1; }
      [ $p = 1 ] || echo ","; p=0; echo "{\"ruta\":\"$f\",\"bytes\":$t,\"sha256\":\"$h\"}"
    done; echo ']}'
  done; echo ']}'
}
if [ "$VER" = 1 ]; then
  [ -f "$J" ] || fallar "no existe $J"; calcular > "$SW_TMP/models-recalculado.json" || fallar "no se pudo recalcular"
  if diff -q <(tr -d ' \n' < "$J") <(tr -d ' \n' < "$SW_TMP/models-recalculado.json") >/dev/null; then echo "OK: los $(grep -c sha256 "$J") archivos del manifiesto coinciden con los de $MODELS (bytes y SHA-256)"; else fallar "el manifiesto no coincide con los archivos locales"; fi
else
  mkdir -p "$(dirname "$J")"; calcular > "$J.tmp"; mv "$J.tmp" "$J"; echo "escrito $J ($(grep -c sha256 "$J") archivos)"
fi
