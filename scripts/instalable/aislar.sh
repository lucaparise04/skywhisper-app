#!/bin/zsh
# aislar.sh <comando…> — entorno de «Mac virgen»: variables vacías, HOME falso, sin red y SIN LECTURA de lo instalado a mano.
# aislar.sh --autoprueba <python embebido> — el entorno se valida a sí mismo: (+) el Python embebido corre y (−) leer ~/.local da
#   «Operation not permitted» y abrir un socket falla. Sale 0 solo si pasan los dos controles.
# No llama a /usr/bin/python3, git ni atajos de Xcode (abrirían «Instalar herramientas de línea de comandos»): solo el Python embebido.
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"; U="$HOME"
FAKE="$SW_TMP/home-falso"; mkdir -p "$FAKE"; PERFIL="$SW_TMP/aislar.sb"
# SW_AISLAR_RED_LOCAL=1 (solo la prueba de punta a punta de la descarga): deja hablar con 127.0.0.1 (el espejo local) y con sockets Unix (el canal
# de pruebas de la app), y con nada más: internet sigue denegado.
RED_LOCAL=""; [ "${SW_AISLAR_RED_LOCAL:-0}" = 1 ] && RED_LOCAL='(allow network* (remote ip "localhost:*"))
(allow network* (local unix-socket))
(allow network* (remote unix-socket))'

cat > "$PERFIL" <<SB
(version 1)
(allow default)
(deny network*)
$RED_LOCAL
(deny file-read* (subpath "$U/.local") (subpath "$U/.cache") (subpath "$U/.config") (subpath "/opt/homebrew") (subpath "/usr/local")
  (subpath "/Library/Developer") (subpath "/Library/Frameworks/Python.framework")
  (subpath "$U/SkyWhisper-dev/py312") (subpath "$U/Library/Application Support/SkyWhisper-dev")
  (subpath "/Applications/Xcode.app") (subpath "/Applications/Xcode-beta.app"))
SB
correr() { /usr/bin/env -i HOME="$FAKE" PATH=/usr/bin:/bin TMPDIR="$FAKE" PYTHONDONTWRITEBYTECODE=1 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 /usr/bin/sandbox-exec -f "$PERFIL" "$@"; }
if [ "$1" = "--autoprueba" ]; then
  PY="${2:?python embebido}"; rc=0
  out=$(correr "$PY" -I -B -c 'print("python embebido vivo", 1+1)' 2>&1) && echo "control +: $out" || { echo "control +: FALLA el Python embebido en el entorno aislado: $out"; rc=1; }
  out=$(correr /bin/ls "$U/.local" 2>&1); [[ "$out" == *"Operation not permitted"* ]] && echo "control −: leer ~/.local → Operation not permitted" || { echo "control −: FALLA, ~/.local se pudo leer: $out"; rc=1; }
  out=$(correr "$PY" -I -B -c 'import socket;socket.create_connection(("127.0.0.1",9),1)' 2>&1); [[ "$out" == *"Operation not permitted"* ]] && echo "control −: red → denegada" || { echo "control −: la red no está denegada: ${out: -120}"; rc=1; }
  exit $rc
fi
exec /usr/bin/env -i HOME="$FAKE" PATH=/usr/bin:/bin TMPDIR="$FAKE" PYTHONDONTWRITEBYTECODE=1 HF_HUB_OFFLINE=1 TRANSFORMERS_OFFLINE=1 /usr/bin/sandbox-exec -f "$PERFIL" "$@"
